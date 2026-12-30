import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../../core/auth/bot_session_store.dart';
import '../../core/net/backend_config.dart';
import '../../core/net/gen_abort.dart';
import '../assistant/credential_guard.dart';
import 'workshop_drawing.dart';
import 'workshop_sources.dart';
import '../inspiration/tag_models.dart';
import '../../core/store/app_stores.dart';
import '../assistant/agent_model.dart';
import '../assistant/assistant_mode.dart';
import '../assistant/assistant_settings.dart';
import '../assistant/assistant_state.dart' show assistantProvider;
import '../assistant/custom_endpoint.dart';
import '../assistant/domain/image_model.dart';
import '../assistant/llm/llm_provider.dart';
import '../assistant/llm/http_provider.dart';
import '../assistant/llm/plana_channel_provider.dart';
import '../assistant/presets/preset_rule.dart';
import '../assistant/presets/rules_library.dart';
import '../assistant/presets/default_rules.dart';
import '../assistant/subscription/agy_account.dart';
import '../assistant/subscription/plan_accounts.dart';
import '../assistant/subscription/plan_runtime.dart';
import '../generate/generate_state.dart';

import 'idea_workspace.dart';

final ideaWorkspaceProvider = Provider<IdeaWorkspace>((ref) {
  final support = ref.read(appStoresProvider).prefs.supportDirectory;
  final api = WorkshopDrawing(ref);
  final pending = <GenAbort>{};
  ref.onDispose(() {
    for (final token in pending) {
      token.abort();
    }
  });
  final workspace = IdeaWorkspace(
    dataDirectory: Directory('${support.path}/idea-workshop'),
    readWriterPreset: (writer) async {
      final family = rulesFamilyOf(
        agentImageModel(ref.read(generateProvider).params.model),
      );
      final picked = ref.read(assistantProvider).mode;
      if (writer.isEmpty) {
        await ref.read(assistantModelPrefProvider.future);
        writer = ref.read(effectiveAssistantModelKeyProvider);
        if (agyChoiceOf(writer) == null &&
            customEndpointIdOf(writer) == null &&
            planChoiceOf(writer) == null &&
            imageChoiceKeyOf(writer) == null) {
          writer = ref.read(assistantModelKeyProvider);
        }
      }
      if (agyChoiceOf(writer) case final choice?) {
        final account = await ref.read(agyAccountProvider.future);
        if (!account.allows(choice)) throw StateError(agyUnavailable);
      }
      final library = await ref.read(rulesLibraryProvider.future);
      final custom = library.customRulesFor(family);
      final bundled = custom == null
          ? await ref.read(defaultRulesProvider(family).future)
          : null;
      final main = custom ?? bundled!.rules;
      final rules = planChoiceOf(writer) == null && agyChoiceOf(writer) == null
          ? main
          : planDrawingRules(main);
      final modes = assistantModeKeys(
        supportedModes(rules).contains(picked) ? picked : AssistantMode.normal,
      );
      // A card can pin a different writer from the current assistant chat.
      final supplement = customEndpointIdOf(writer) == null
          ? ''
          : renderRules(
              library.supplementFor(family)?.rules ?? const [],
              modes,
            );
      return {
        'name':
            bundled?.displayName ?? library.activeFor(family)?.name ?? '未启用预设',
        'text': renderRules(rules, modes),
        'family': family.name,
        'writer': writer,
        if (supplement.isNotEmpty) 'apiSupplement': supplement,
        if (semanticBlocksEnabled(rules, modes)) 'semanticBlocks': true,
      };
    },
    readStyles: () async => [
      for (final s in await api.entries(TagCategory.artist))
        {
          'id': s.id,
          'name': s.name,
          'positive': s.positive,
          'negative': s.negative,
        },
    ],
    readOcEntries: api.roster,
    readLibraries: (scope) => WorkshopRoster.load(ref, scope),
    watchLibraries: (scope) => WorkshopRoster.watch(ref, scope),
    readModels: () async {
      final endpoints = await ref.read(customEndpointsProvider.future);
      final plans = await ref.read(planAccountsProvider.future);
      final agy = await ref.read(agyAccountProvider.future);
      final backend =
          ref.read(agentModelsProvider).value ??
          await ref
              .read(agentModelsProvider.future)
              .then<AgentModelList?>(
                (v) => v,
                onError: (Object _, StackTrace _) => null,
              )
              .timeout(const Duration(seconds: 4), onTimeout: () => null);
      return [
        for (final e in endpoints.where((e) => e.enabled && e.usable))
          for (final m in e.allModels)
            {'id': customModelKey(e.id, m), 'name': '${e.displayName} · $m'},
        if (plans.enabled)
          for (final p in plans.profiles.where((p) => p.connected))
            for (final m in p.selected)
              {'id': planModelKey(p.id, m), 'name': 'ChatGPT · $m'},
        if (agy.enabled && agy.connected)
          for (final entry in agy.selectedModels.entries)
            {
              'id': agy.key(entry.key),
              'name': 'Antigravity · ${entry.value}',
              'writerOnly': true,
            },
        if (backend != null)
          for (final m
              in ref.read(assistantBotAuthorizedProvider)
                  ? backend.choices
                  : backend.free)
            {'id': m.key, 'name': 'Plana · ${m.name}'},
      ];
    },
    completeModel: (frame) => _ask(ref, frame, pending),
    native: api.call,
  );
  ref.onDispose(() => unawaited(workspace.close()));
  return workspace;
});

String? starPlannerIssue(String key) {
  if (imageChoiceKeyOf(key) != null) {
    return '当前选中的是出图模型，请在下方另选对话模型作为「抽卡模型」。';
  }
  if (agyChoiceOf(key) != null) {
    return 'Antigravity 接入的模型不支持星座牌多步抽卡，请在下方另选「抽卡模型」。已确认的卡片仍可用 agy 写词。';
  }
  return null;
}

Future<String> _ask(Ref ref, IdeaRow frame, Set<GenAbort> pending) async {
  await ref.read(assistantModelPrefProvider.future);
  final pinned = frame['model'] as String? ?? '';
  final key = pinned.isEmpty
      ? ref.read(effectiveAssistantModelKeyProvider)
      : pinned;
  if (imageChoiceKeyOf(key) != null) {
    throw StateError('当前选择的是出图模型，请在抽牌设置中指定对话模型。');
  }
  if (agyChoiceOf(key) case final choice?) {
    if (frame['stage'] != 'writer') {
      throw StateError(starPlannerIssue(key)!);
    }
    // readWriterPreset resolves "follow" and filters rules before the
    // worker sends its writer frame. Never accept an unbound writer frame.
    if (pinned.isEmpty) {
      throw StateError('未能确认本次写词模型，请在「抽牌设置」中指定「写词模型」。');
    }
    final account = await ref.read(agyAccountProvider.future);
    if (!ref.mounted || !account.allows(choice)) {
      throw StateError(agyUnavailable);
    }
    final brief = workshopUserMessage(frame);
    final instruction = frame['instruction'];
    if (instruction is! String ||
        frame['schema'] is! Map ||
        containsAssistantCredential(brief) ||
        containsAssistantCredential(instruction)) {
      throw StateError('请检查委托及写词规则的格式，并移除疑似密钥。');
    }
    final abort = GenAbort();
    pending.add(abort);
    try {
      final text = await ref
          .read(agyClientProvider)
          .writeCard(
            accountId: account.id,
            model: choice.model,
            tier: account.tier,
            brief: '$brief\n$instruction',
            format: jsonEncode(frame['schema']),
            abort: abort,
          );
      if (!ref.mounted ||
          abort.aborted ||
          ref.read(agyAccountProvider).value?.allows(choice) != true) {
        throw StateError(agyUnavailable);
      }
      return text;
    } finally {
      pending.remove(abort);
    }
  }
  final plan = planChoiceOf(key);
  final httpClient = http.Client();
  PlanStore? store;
  try {
    late final LlmProvider provider;
    if (plan != null) {
      final activeStore = ref.read(planStoreProvider);
      store = activeStore;
      activeStore.track(plan.client, httpClient);
      final access = await activeStore.access(plan.client, model: plan.model);
      provider = llmProviderFor(
        PlanEndpoint(activeStore, plan).copyWith(apiKey: access),
      );
    } else if (customEndpointIdOf(key) != null) {
      final endpoints = await ref.read(customEndpointsProvider.future);
      final chosen = endpoints
          .where((e) => e.enabled)
          .map((e) => resolveCustomChoice(e, key))
          .nonNulls
          .firstOrNull;
      if (chosen == null ||
          !chosen.usable ||
          (customModelOf(key) != null && chosen.model != customModelOf(key))) {
        throw StateError('所选模型渠道已关闭或删除，请重新选择。');
      }
      provider = llmProviderFor(chosen);
    } else {
      provider = PlanaChannelProvider(
        baseUrl: await ref.read(backendBaseProvider.future),
        sessionId: (await ref.read(botSessionProvider.future))?.sessionId ?? '',
        model: pinned.isEmpty ? ref.read(assistantModelKeyProvider) : key,
        imageModel: agentImageModel(ref.read(generateProvider).params.model),
      );
    }
    final settings = await ref.read(assistantSettingsProvider.future);
    final planner = frame['stage'] == 'planner';
    final request = LlmRequest(
      system:
          "${frame['instruction']}\n只返回符合此 JSON Schema 的对象。\n${jsonEncode(frame['schema'])}",
      messages: [
        (role: 'user', content: workshopUserMessage(frame), images: const []),
      ],
      think: settings.thinkLevel,
      maxOutputTokens: planner && plan == null
          ? frame['maxOutputTokens'] as int?
          : null,
      usage: planner ? LlmUsage() : null,
    );
    final reply = await provider
        .chat(
          request,
          client: httpClient,
          stream:
              plan != null ||
              (planner ? frame['stream'] == true : settings.stream),
          timeout: const Duration(seconds: 120),
        )
        .last;
    if (request.usage?.counts case final usage?) frame['usage'] = usage;
    return reply.text;
  } finally {
    if (plan != null) store?.untrack(plan.client, httpClient);
    httpClient.close();
  }
}
