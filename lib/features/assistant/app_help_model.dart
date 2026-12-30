import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/auth/bot_session_store.dart';
import '../../core/net/backend_config.dart';
import '../../core/net/gen_abort.dart';
import '../../l10n/l10n.dart';
import '../generate/generate_state.dart';
import 'agent_model.dart';
import 'assistant_settings.dart';
import 'custom_endpoint.dart';
import 'domain/agent_event.dart';
import 'domain/image_model.dart';
import 'llm/http_provider.dart';
import 'llm/llm_provider.dart';
import 'llm/plana_channel_provider.dart';
import 'subscription/agy_account.dart';
import 'subscription/plan_accounts.dart';
import 'subscription/plan_oauth.dart';
import 'subscription/plan_runtime.dart';

/// A read-only tool request or source selection on the text channel.
/// Never start the drawing agent, load its rules, or switch to a different
/// provider if the selected one cannot be used.
typedef HelpModel =
    Future<String?> Function(
      LlmRequest request,
      GenAbort abort,
      bool Function() allowed,
    );

const helpMatchTimeout = Duration(seconds: 18);

/// Per-question limits for AI-first application help only. A request belongs
/// to the selected channel, even when its configuration is unavailable.
enum HelpChannel {
  plana('Plana 后端', 2),
  custom('自定义 API', 4),
  subscription('ChatGPT 订阅', 4),
  antigravity('Antigravity 订阅', 2),
  unsupported('当前模型', 0);

  const HelpChannel(this.label, this.requestLimit);
  final String label;
  final int requestLimit;

  static HelpChannel forModel(String key) {
    if (agyChoiceOf(key) != null) return antigravity;
    if (imageChoiceKeyOf(key) != null) {
      return unsupported;
    }
    if (planChoiceOf(key) != null) return subscription;
    if (customEndpointIdOf(key) != null) return custom;
    return plana;
  }
}

/// Only these fixed strings can reach a help bubble or the optional trace.
/// Provider errors may contain user data, URLs, tokens or a request body.
enum HelpFailure {
  limited429('请求被限流（429），请稍后再试。'),
  limited('请求被限流，请稍后再试。'),
  timeout('查询超时，请稍后重试。'),
  network('网络连接异常，请检查网络或代理后重试。'),
  channel402('当前通道返回 402，暂时无法完成查询。请检查服务状态或切换对话模型。'),
  auth('认证或权限校验失败，请检查登录状态或接口权限。'),
  busy('服务暂时不可用，请稍后重试。'),
  incomplete('没有返回完整回答，请重试。'),
  format('回复格式异常，无法核实答案。请重试或切换到「本机优先」。'),
  unavailable('当前无法用于应用帮助，请检查对话模型或切换到「本机优先」。'),
  other('查询失败，我不知道确切答案。请稍后重试。');

  const HelpFailure(this.description);
  final String description;

  static HelpFailure classify(Object error) {
    if (error is HelpFailure) return error;
    if (error is TimeoutException) return timeout;
    if (error is SocketException ||
        error is TlsException ||
        error is HttpException ||
        error is http.ClientException) {
      return network;
    }
    if (error is PlanAuthException) return auth;
    if (error is AgentFailure) {
      final status = error.status;
      if (status == 429) return limited429;
      if (status == 402) return channel402;
      if (error.kind == AgentFailureKind.rateLimit) return limited;
      if (status == 408 ||
          status == 504 ||
          error.kind == AgentFailureKind.timeout) {
        return timeout;
      }
      if (status == 401 || status == 403) return auth;
      if (error.kind == AgentFailureKind.network) return network;
      if (status != null && status >= 500 && status < 600) return busy;
      if (error.message == l10nNow.channelEndedEarly ||
          error.message == l10nNow.replyUnreadable ||
          error.message == 'finish_reason: length' ||
          error.message == 'stop_reason: max_tokens') {
        return incomplete;
      }
    }
    return other;
  }
}

// A broken stream may already have incurred usage. It is safe to offer a
// manual retry, but never automatically replay it or display a fragment.
bool canRetryHelp(Object error) {
  if (error is AgentFailure &&
      (!error.retryable ||
          error.status != null && !const {502, 503}.contains(error.status))) {
    return false;
  }
  if (error is TlsException) return false;
  return switch (HelpFailure.classify(error)) {
    HelpFailure.network || HelpFailure.busy => true,
    _ => false,
  };
}

// Requests belonging to one user question share the Plana channel turn ID.
// The abort handle is unique per question and expires with that turn.
final _helpTurnIds = Expando<String>();

final helpModelProvider = Provider<HelpModel>(
  (ref) => (request, abort, allowed) async {
    bool active() => ref.mounted && !abort.aborted && allowed();
    if (!active()) return null;
    final pinned = await ref.read(assistantModelPrefProvider.future);
    // Antigravity is an interactive ACP session, never an internal LLM proxy.
    if (!active() ||
        imageChoiceKeyOf(pinned) != null ||
        agyChoiceOf(pinned) != null) {
      return null;
    }
    if (planChoiceOf(pinned) != null) {
      await ref.read(planAccountsProvider.future);
    } else if (customEndpointIdOf(pinned) != null) {
      await ref.read(customEndpointsProvider.future);
    }
    if (!active()) return null;
    final key = ref.read(effectiveAssistantModelKeyProvider);
    if (agyChoiceOf(key) != null ||
        imageChoiceKeyOf(key) != null ||
        customEndpointIdOf(pinned) != customEndpointIdOf(key) ||
        planChoiceOf(pinned)?.client != planChoiceOf(key)?.client) {
      return null;
    }
    final endpoint = ref.read(assistantEndpointProvider);
    final client = http.Client();
    abort.whenAbort(client.close);
    try {
      late final LlmProvider llm;
      if (endpoint is PlanEndpoint) {
        final accounts = ref.read(planAccountsProvider).value;
        final profile = accounts?.active;
        if (accounts?.enabled != true ||
            profile == null ||
            !profile.connected ||
            profile.id != endpoint.id ||
            !profile.selectedModels.containsKey(endpoint.model)) {
          return null;
        }
        endpoint.store.track(endpoint.id, client);
        final access = await endpoint.store.access(
          endpoint.id,
          model: endpoint.model,
        );
        if (!active()) return null;
        llm = llmProviderFor(endpoint.copyWith(apiKey: access));
      } else if (endpoint != null && endpoint.usable) {
        llm = llmProviderFor(endpoint);
      } else {
        if (customEndpointIdOf(key) != null || planChoiceOf(key) != null) {
          return null;
        }
        final base = await ref.read(backendBaseProvider.future);
        if (!active() || base.trim().isEmpty) return null;
        final session = await ref.read(botSessionProvider.future);
        if (!active()) return null;
        if (session == null) {
          await ref.read(agentModelsProvider.future);
          if (!active()) return null;
        }
        final model = ref.read(assistantModelKeyProvider);
        if (session == null && model.isEmpty) return null;
        final channel = PlanaChannelProvider(
          turnId: _helpTurnIds[abort],
          baseUrl: base,
          sessionId: session?.sessionId ?? '',
          model: model,
          imageModel: agentImageModel(ref.read(generateProvider).params.model),
        );
        _helpTurnIds[abort] = channel.turnId;
        llm = channel;
      }
      if (!active() || ref.read(effectiveAssistantModelKeyProvider) != key) {
        return null;
      }
      // The subscription's Responses endpoint requires streaming without a
      // max_output_tokens parameter. No retries through the agent on failure.
      final plan = endpoint is PlanEndpoint;
      final output = llm.chat(
        plan
            ? LlmRequest(system: request.system, messages: request.messages)
            : request,
        client: client,
        stream:
            plan ||
            (endpoint != null &&
                ref.read(assistantSettingsProvider).value?.stream == true),
        timeout: helpMatchTimeout,
      );
      String? reply;
      var started = false;
      try {
        await for (final frame in output) {
          started |= frame.text.isNotEmpty || frame.reasoning.isNotEmpty;
          reply = frame.text;
        }
      } catch (_) {
        if (started) throw HelpFailure.incomplete;
        rethrow;
      }
      if (reply == null && active()) throw HelpFailure.incomplete;
      return active() ? reply : null;
    } finally {
      if (endpoint is PlanEndpoint) endpoint.store.untrack(endpoint.id, client);
      client.close();
    }
  },
);
