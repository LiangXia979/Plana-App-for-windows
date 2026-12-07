import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/assistant/assistant_models.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/assistant/fixed_style_proposal.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_sections.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';

const a = TagEntry(
  id: 'art-a',
  name: 'A12',
  category: TagCategory.artist,
  positive: 'artist:alpha, ink',
  negative: 'noise',
  recipe: StyleRecipe(
    model: 'NAI 5.0 Full',
    steps: 28,
    cfg: 5,
    sampler: 's',
    scheduler: 's',
    promptPresetId: 'v5-light',
  ),
);
const b = TagEntry(
  id: 'art-b',
  name: 'B23',
  category: TagCategory.artist,
  positive: 'artist:beta, gouache',
  negative: 'grain',
  recipe: StyleRecipe(
    model: 'NAI 5.0 Full',
    steps: 28,
    cfg: 5,
    sampler: 's',
    scheduler: 's',
    promptPresetId: 'official:NAI 5.0 Full:standard:humanFocus',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'manual switches, repeated applications, and settings opt-out',
    () async {
      final c = ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(AppStores.ephemeral())],
      );
      addTearDown(c.dispose);
      final gen = c.read(generateProvider.notifier);
      final pref = c.read(assistantSettingsProvider.notifier);
      await c.read(assistantSettingsProvider.future);
      await pref.patch((s) => s.copyWith(fixedStyleSubject: true));
      gen.setPrompts(
        positive: '2::artist:alpha, ink::, garden',
        negative: 'user negative',
      );
      gen.addEntrySections([a]);
      expect(c.read(generateProvider).promptPresetId, 'v5-light');
      expect(c.read(generateProvider).prompt, 'garden');
      gen.addEntrySections([b, b]);
      final state = c.read(generateProvider);
      expect(state.sections.map((s) => s.name), ['B23', '主体']);
      expect(state.promptPresetId, b.stylePromptPresetId);
      final send = composeSections(state);
      expect(send.prompt, 'artist:beta, gouache, garden');
      expect(send.negativePrompt, 'grain, user negative');
      gen.addEntrySections([
        const TagEntry(
          id: 'unbound',
          name: 'Ink',
          category: TagCategory.artist,
          positive: 'pen',
        ),
      ]);
      expect(c.read(generateProvider).promptPresetId, b.stylePromptPresetId);
      gen.clearPositive();
      expect(c.read(generateProvider).sections.map((s) => s.name), [
        '画风',
        '主体',
      ]);
      await pref.patch((s) => s.copyWith(fixedStyleSubject: false));
      gen.addEntrySections([a, b]);
      expect(
        c
            .read(generateProvider)
            .sections
            .where((s) => s.artist && s.enabled && s.positive.isNotEmpty)
            .length,
        2,
      );
    },
  );

  test(
    'AI selects a style, routes two roles, and preserves cast on scene revision',
    () {
      var seq = 0;
      String uid() => 't${++seq}';
      GenerateState place(GenerateState s, DrawProposal p) => proposalSendState(
        s,
        p,
        SectionImport.main,
        newId: uid,
        fixedStyleSubject: true,
      );
      final initial = applyFixedStyle(
        GenerateState.initial().copyWith(
          prompt: 'old scene',
          negativePrompt: 'manually excluded',
        ),
        a,
        asBlocks: false,
      );
      const oc = 'white hair, green eyes';
      DrawProposal normalize(
        GenerateState s,
        DrawProposal p, {
        String request = '改背景',
      }) => fixedStyleProposal(
        p,
        artists: [a, b],
        userText: request,
        current: primaryStyle(s.sections),
        usedOcs: {'甲': oc},
      );
      final response = normalize(
        initial,
        const DrawProposal(
          section: '换画风·B23',
          positive: 'artist:beta, gouache, night, white hair, green eyes',
          characters: [
            AgentCharacter(
              name: '甲',
              positive: 'waving, smiling',
              negative: 'hat',
              position: 'A1',
            ),
            AgentCharacter(
              name: '乙',
              positive: 'black hair, 2::artist:beta, gouache::',
              position: 'E5',
            ),
          ],
        ),
        request: '给我换串',
      );
      final paired = place(initial, DrawProposal.fromJson(response.toJson()));
      expect(paired.prompt, 'night');
      expect(paired.negativePrompt, 'manually excluded');
      expect(paired.promptPresetId, b.stylePromptPresetId);
      expect(paired.characters.map((e) => e.positive), [
        'white hair, green eyes, waving, smiling',
        'black hair',
      ]);
      expect(paired.characters.first.negative, 'hat');
      expect(paired.characters.map((e) => e.position), ['A1', 'E5']);
      final scene = place(
        paired,
        normalize(
          paired,
          const DrawProposal(positive: 'courtyard, artist:beta, gouache'),
        ),
      );
      expect(composeSections(scene).prompt, 'artist:beta, gouache, courtyard');
      expect(scene.characters, paired.characters);
      final changed = place(
        scene,
        normalize(
          scene,
          const DrawProposal(section: '换画风·A12', positive: 'artist:alpha, ink'),
          request: '换画风',
        ),
      );
      expect(composeSections(changed).prompt, 'artist:alpha, ink, courtyard');
      expect(changed.promptPresetId, a.stylePromptPresetId);
      expect(changed.characters, orderedEquals(scene.characters));
      final empty = place(
        changed,
        normalize(
          changed,
          const DrawProposal(section: '无角色', positive: 'empty landscape'),
        ),
      );
      expect(empty.characters, isEmpty);
    },
  );

  test('clean complete copies and keep unrelated weighted tags', () {
    expect(
      withoutLibraryCopy(
        '2::artist:x, ink::, fog, artist:x, ink',
        'artist:x, ink',
      ),
      'fog',
    );
    expect(
      withoutLibraryCopy('artist:x_alt, ink', 'artist:x'),
      'artist:x_alt, ink',
    );
    expect(
      withoutLibraryCopy('<#画风: artist:x, ink>, sunset', 'artist:x, ink'),
      'sunset',
    );
  });
}
