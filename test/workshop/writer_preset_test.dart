import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/assistant/assistant_mode.dart';
import 'package:plana_app/features/assistant/assistant_state.dart'
    show assistantProvider;
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/preset_rules.dart';
import 'package:plana_app/features/assistant/domain/image_model.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/workshop/idea_workspace_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'following the assistant uses the current writer and canvas model family',
    () async {
      final key = customModelKey('local', 'followed');
      final c = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(AppStores.ephemeral()),
          effectiveAssistantModelKeyProvider.overrideWithValue(key),
        ],
      );
      addTearDown(c.dispose);
      final read = c.read(ideaWorkspaceProvider).readWriterPreset!;
      final library = c.read(rulesLibraryProvider.notifier);
      final presets = (await c.read(rulesLibraryProvider.future)).bundled;
      for (final model in ['NAI 4.5 Full', 'NAI 5.0 Full']) {
        c.read(generateProvider.notifier).setModel(model);
        final family = rulesFamilyOf(agentImageModel(model));
        final preset = presets.firstWhere((p) => p.models.contains(family));
        await library.use(family, preset.id);
        final result = await read('');
        expect(result['family'], family.name);
        expect(result['writer'], key);
        expect(result['name'], preset.name);
        expect(result['semanticBlocks'], true);
      }
    },
  );
  test(
    'each draw follows the active rules, including switching and disabling',
    () async {
      final c = ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(AppStores.ephemeral())],
      );
      addTearDown(c.dispose);
      final family = rulesFamilyOf(
        agentImageModel(c.read(generateProvider).params.model),
      );
      final read = c.read(ideaWorkspaceProvider).readWriterPreset!;
      final builtin = await c.read(defaultRulesProvider(family).future);
      final initial = await read('');
      expect(initial['name'], builtin.displayName);
      expect(initial['text'], contains(builtin.rules.first.content));
      final library = c.read(rulesLibraryProvider.notifier);
      final presets = (await c.read(
        rulesLibraryProvider.future,
      )).bundled.where((p) => p.models.contains(family));
      expect(presets, isNotEmpty);
      for (final p in presets) {
        await library.use(family, p.id);
        final semantic = await read('');
        expect(semantic['semanticBlocks'], isTrue, reason: p.name);
      }
      await library.replace(
        'test',
        name: '切换测试',
        author: '',
        models: {family},
        rules: const [
          PresetRule(name: 'main', content: '原样保留   正文'),
          PresetRule(name: 'off', content: 'disabled', enabled: false),
          PresetRule(name: 'comic', content: 'comic only', when: 'mode:comic'),
          PresetRule(
            name: 'semantic_blocks',
            content: 'line labels',
            when: 'mode:comic',
          ),
        ],
        insertIfMissing: true,
        enableFor: family,
      );
      final normal = await read('');
      expect(normal['name'], '切换测试');
      expect(normal['text'], '原样保留   正文');
      expect(normal.containsKey('semanticBlocks'), isFalse);
      await library.replace(
        'api',
        name: '补充',
        author: '',
        models: {family},
        rules: const [
          PresetRule(name: 'extra', content: 'api only', when: 'mode:comic'),
          PresetRule(name: 'skip', content: 'skip', when: '!mode:comic'),
        ],
        localOnly: true,
        insertIfMissing: true,
        enableFor: family,
      );
      c.read(assistantProvider.notifier).setMode(AssistantMode.comic);
      final key = customModelKey('custom1', 'writer');
      final custom = await read(key);
      expect(custom['text'], '原样保留   正文\n\ncomic only\n\nline labels');
      expect(custom['semanticBlocks'], true);
      expect(custom['writer'], key);
      expect(custom['apiSupplement'], 'api only');
      expect((await read('plana')).containsKey('apiSupplement'), isFalse);
      await library.use(family, null);
      final disabled = await read(key);
      expect(disabled['name'], '未启用预设');
      expect(disabled['text'], '');
      expect(disabled.containsKey('semanticBlocks'), isFalse);
      expect(disabled['apiSupplement'], 'skip');
    },
  );
}
