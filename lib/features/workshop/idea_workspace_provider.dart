import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../../core/auth/bot_session_store.dart';
import '../../core/net/backend_config.dart';
import '../../core/platform/codex_bridge.dart';
import '../../core/store/app_stores.dart';
import '../assistant/agent_model.dart';
import '../assistant/assistant_settings.dart';
import '../assistant/custom_endpoint.dart';
import '../assistant/domain/image_model.dart';
import '../assistant/llm/llm_provider.dart';
import '../assistant/llm/http_provider.dart';
import '../assistant/llm/plana_channel_provider.dart';
import '../assistant/presets/preset_rule.dart';
import '../assistant/presets/rules_library.dart';
import '../assistant/presets/default_rules.dart';
import '../assistant/subscription/plan_accounts.dart';
import '../assistant/subscription/plan_runtime.dart';
import '../generate/generate_state.dart';
import '../generate/canvas_state.dart';
import 'idea_workspace.dart';

final ideaWorkspaceProvider = Provider<IdeaWorkspace>((ref) {
  final support = ref.read(appStoresProvider).prefs.supportDirectory;
  final api = PlanaCommands(ref, Directory('${support.path}/codex-local'));
  final workspace = IdeaWorkspace(
    dataDirectory: Directory('${support.path}/idea-workshop'),
    readWriterPreset: () async {
      final family = rulesFamilyOf(
        agentImageModel(ref.read(generateProvider).params.model),
      );
      final library = await ref.read(rulesLibraryProvider.future);
      final custom = library.customRulesFor(family);
      final bundled = custom == null
          ? await ref.read(defaultRulesProvider(family).future)
          : null;
      return {
        'name':
            bundled?.displayName ?? library.activeFor(family)?.name ?? '未启用预设',
        'text': renderRules(custom ?? bundled!.rules, const []),
      };
    },
    readStyles: () async => [
      for (final s in await api.styles())
        {
          'id': s.id,
          'name': s.name,
          'positive': s.positive,
          'negative': s.negative,
        },
    ],
    readOcEntries: () async => [
      for (final i in (await api.library()).items)
        {
          'id': i.form['id'],
          'name': i.form['name'],
          'content': i.form['prompt'],
          'tags': [
            'OC',
            i.character['name'],
            ...?i.character['aliases'],
            if ((i.character['owner'] ?? '') != '')
              '归属：${i.character['owner']}',
          ],
        },
    ],
    readModels: () async {
      final endpoints = await ref.read(customEndpointsProvider.future);
      final plans = await ref.read(planAccountsProvider.future);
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
        if (backend != null)
          for (final m
              in ref.read(assistantBotAuthorizedProvider)
                  ? backend.choices
                  : backend.free)
            {'id': m.key, 'name': 'Plana · ${m.name}'},
      ];
    },
    completeModel: (frame) => _ask(ref, frame),
    native: (op) async {
      if (op['op'] == 'prepare') {
        final roles = (op['characters'] as List).cast<IdeaRow>();
        if (roles.any((r) => r['formId'] != null)) {
          final lib = await api.library();
          for (final r in roles.where((r) => r['formId'] != null)) {
            if (lib.items.any((i) => i.form['id'] == r['formId'])) continue;
            final matches = lib.items
                .where(
                  (i) =>
                      i.form['name'] == r['name'] &&
                      (i.character['owner'] ?? '') == (r['owner'] ?? ''),
                )
                .toList();
            if (matches.length != 1) {
              throw StateError('找不到旧牌上的形态 ${r['name']}，请核对 OC 库。');
            }
            r['formId'] = matches.single.form['id'];
          }
        }
        // 写词期间可能切换了画布，不能改写后来打开的那一张。
        if (op['canvasId'] != ref.read(canvasWorkspaceProvider).activeId) {
          throw StateError('写词期间切换了画布，已停止绘制。请切回原画布或重新选择画布后再试。');
        }
        if (op['newCanvas'] == true) {
          ref.read(canvasWorkspaceProvider.notifier).create(keepStyle: true);
        }
        return api.call(op);
      }
      if (op['op'] != 'draw') throw StateError('未知绘制操作');
      final id = op['id'];
      var result = await api.call({'op': 'submit', 'id': id});
      while (result['status'] == 'running') {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        result = await api.call({'op': 'status', 'id': id});
      }
      await api.call({'op': 'discard', 'id': id});
      if (result['status'] != 'done') {
        throw StateError(result['error'] ?? '绘制未完成');
      }
      return result;
    },
  );
  ref.onDispose(() => unawaited(workspace.close()));
  return workspace;
});

Future<String> _ask(Ref ref, IdeaRow frame) async {
  await ref.read(assistantModelPrefProvider.future);
  final pinned = frame['model'] as String? ?? '';
  final key = pinned.isEmpty
      ? ref.read(effectiveAssistantModelKeyProvider)
      : pinned;
  if (imageChoiceKeyOf(key) != null) {
    throw StateError('当前选择的是出图模型，请在抽牌设置中指定对话模型。');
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
        (role: 'user', content: jsonEncode(frame['input']), images: const []),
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
