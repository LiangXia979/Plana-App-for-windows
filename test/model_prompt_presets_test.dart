import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/generate/bot_request.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/nai_request.dart';
import 'package:plana_app/features/generate/preset_file.dart';
import 'package:plana_app/features/generate/prompt_presets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final model in presetModelLabels.keys) {
    test(
      '$model official pairs round-trip text and direct/Bot indices independently',
      () {
        final pairs = <String>{};
        for (final pos in officialPositiveTiers(model).keys) {
          for (final neg in officialNegativeTiers(model).keys) {
            final choice = OfficialPromptChoice(model, pos, neg);
            expect(pairs.add(choice.id), isTrue);
            final p = resolvePromptPreset(
              choice.id,
              kDefaultPromptPresets,
              model,
            )!;
            expect(p.positive, officialPositiveTiers(model)[pos]);
            expect(p.negative, officialNegativeTiers(model)[neg]);
            const raw = 'cat, text: HELLO';
            final composed = applyPromptPreset(p, raw, 'rain');
            final state = GenerateState.initial().copyWith(
              prompt: composed.positive,
              negativePrompt: composed.negative,
              params: GenParams(model: model),
              promptPresetId: choice.id,
            );
            final direct =
                buildNaiPayload(state, presetId: choice.id).body['parameters']
                    as Map;
            final bot = buildBotParams(state, presetId: choice.id, seed: 123);
            final tiers = [
              'heavy',
              'light',
              if (!model.endsWith('4.5 Curated')) 'furryFocus',
              'humanFocus',
              'none',
            ];
            for (final payload in [direct, bot]) {
              expect(
                payload['qualityToggle'],
                pos != 'none',
                reason: choice.id,
              );
              expect(
                payload['ucPreset'],
                tiers.indexOf(neg),
                reason: choice.id,
              );
            }
            final hit = detectPromptPreset(
              kDefaultPromptPresets,
              composed.positive,
              composed.negative,
              displayModel: model,
              hintQt: direct['tag_hint_qt'],
              hintUcPreset: direct['tag_hint_uc_preset'],
            );
            if (choice.id == 'none') {
              expect(hit, isNull);
            } else {
              expect(hit?.preset.id, choice.id, reason: '$model $pos/$neg');
              expect(hit?.positive, raw);
              expect(hit?.negative, 'rain');
            }
          }
        }
      },
    );
  }

  test(
    'old canvas seeds memory once; shared edits, temporary imports, deletion and restart',
    () async {
      final root = Directory.systemTemp.createTempSync('plana_model_presets_');
      var stores = await AppStores.open(rootOverride: root);
      final legacy = GenerateState.initial().copyWith(promptPresetId: 'light');
      stores.workspace.schedule(legacy, idSeq: 100);
      await stores.flushForExit();
      // This folder now has the same on-disk shape as a pre-model-memory installation.
      await stores.prefs.delete(key: 'model_prompt_presets');
      stores = await AppStores.open(rootOverride: root);
      ProviderContainer open() => ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(stores)],
      );
      var container = open();
      try {
        var gen = container.read(generateProvider.notifier);
        var presets = container.read(promptPresetsProvider.notifier);
        const full = 'NAI 5.0 Full',
            curated = 'NAI 5.0 Curated',
            older = 'NAI 4.5 Full',
            olderCurated = 'NAI 4.5 Curated';
        final combo = const OfficialPromptChoice(
          curated,
          'light',
          'humanFocus',
        ).id;
        final temp = const OfficialPromptChoice(full, 'none', 'furryFocus').id;
        const custom = PromptPreset(
          id: 'shared',
          name: 'Clouds',
          positive: 'clouds',
          negative: '',
          scope: 'legacy',
        );
        expect(container.read(generateProvider).promptPresetId, 'light');
        await presets.importPresets([custom], requirePersistence: true);
        gen.setModel(full);
        await presets.setActive('shared');
        gen.setModel(curated);
        await presets.setActive(combo);
        gen.setModel(olderCurated);
        await presets.setActive('shared');
        gen.setModel(older);
        expect(container.read(generateProvider).promptPresetId, 'light');
        await presets.updatePreset('shared', positive: 'soft clouds');
        for (final model in [olderCurated, full]) {
          gen.setModel(model);
          expect(
            container.read(activePromptPresetProvider)?.positive,
            'soft clouds',
          );
        }
        final canvases = container.read(canvasWorkspaceProvider.notifier);
        final first = container.read(canvasWorkspaceProvider).activeId;
        gen.setPromptPreset(temp);
        final second = canvases.create();
        expect(container.read(generateProvider).promptPresetId, 'shared');
        canvases.select(first);
        await stores.flushForExit();
        container.dispose();
        stores = await AppStores.open(rootOverride: root);
        container = open();
        gen = container.read(generateProvider.notifier);
        presets = container.read(promptPresetsProvider.notifier);
        await container.read(promptPresetsProvider.future);
        expect(container.read(activePromptPresetIdProvider), temp);
        expect(
          container.read(modelPresetMemoryProvider)[full]?.activeId,
          'shared',
        );
        gen.setModel(curated);
        expect(container.read(activePromptPresetIdProvider), combo);
        gen.setModel(full);
        expect(container.read(activePromptPresetIdProvider), 'shared');
        await presets.remove('shared');
        for (final model in [full, olderCurated]) {
          expect(
            container.read(modelPresetMemoryProvider)[model]?.activeId,
            'none',
          );
        }
        expect(
          container
              .read(canvasWorkspaceProvider)
              .find(second)!
              .prompts
              .promptPresetId,
          'none',
        );
        await presets.importPresets([custom]);
        expect(container.read(activePromptPresetIdProvider), 'none');
        gen.setModel(curated);
        expect(container.read(activePromptPresetIdProvider), combo);
        await presets.setActive('none');
        gen.setModel(older);
        expect(container.read(activePromptPresetIdProvider), 'light');
      } finally {
        await stores.flushForExit();
        container.dispose();
        root.deleteSync(recursive: true);
      }
    },
  );

  test('JSON imports cannot shadow an official combination', () {
    final id = const OfficialPromptChoice('NAI 5.0 Full', 'none', 'light').id;
    expect(parsePresetFile('[{"id":"$id","positive":"user text"}]'), isEmpty);
    expect(
      OfficialPromptChoice.parse('official:NAI 4.5 Curated:none:furryFocus'),
      isNull,
    );
  });
}
