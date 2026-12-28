import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/auth/bot_session_store.dart';
import '../../core/net/backend_config.dart';
import '../../core/net/gen_abort.dart';
import '../generate/generate_state.dart';
import 'agent_model.dart';
import 'assistant_settings.dart';
import 'custom_endpoint.dart';
import 'domain/image_model.dart';
import 'llm/http_provider.dart';
import 'llm/llm_provider.dart';
import 'llm/plana_channel_provider.dart';
import 'subscription/agy_account.dart';
import 'subscription/plan_accounts.dart';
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
      final reply = await llm
          .chat(
            plan
                ? LlmRequest(system: request.system, messages: request.messages)
                : request,
            client: client,
            stream:
                plan ||
                (endpoint != null &&
                    ref.read(assistantSettingsProvider).value?.stream == true),
            timeout: helpMatchTimeout,
          )
          .last;
      return active() ? reply.text : null;
    } finally {
      if (endpoint is PlanEndpoint) endpoint.store.untrack(endpoint.id, client);
      client.close();
    }
  },
);
