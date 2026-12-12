part of 'prompt_presets.dart';

/// The four prompt profiles exposed by the Windows model switcher.
const presetModelLabels = {
  'NAI 5.0 Full': 'NAI 5F',
  'NAI 5.0 Curated': 'NAI 5C',
  'NAI 4.5 Full': 'NAI 4.5F',
  'NAI 4.5 Curated': 'NAI 4.5C',
};

const _curated45 = 'NAI 4.5 Curated';
const _officialPrefix = 'official:';
const _furryNegative =
    '{worst quality}, distracting watermark, unfinished, bad quality, {widescreen}, upscale, {sequence}, {{grandfathered content}}, blurred foreground, chromatic aberration, sketch, everyone, [sketch background], simple, [flat colors], ych (character), outline, multiple scenes, [[horror (theme)]], comic';
const _curatedNegatives = {
  'heavy':
      'blurry, lowres, upscaled, artistic error, film grain, scan artifacts, worst quality, bad quality, jpeg artifacts, very displeasing, chromatic aberration, halftone, multiple views, logo, too many watermarks, negative space, blank page',
  'light':
      'blurry, lowres, upscaled, artistic error, scan artifacts, jpeg artifacts, logo, too many watermarks, negative space, blank page',
  'humanFocus':
      'blurry, lowres, upscaled, artistic error, film grain, scan artifacts, bad anatomy, bad hands, worst quality, bad quality, jpeg artifacts, very displeasing, chromatic aberration, halftone, multiple views, logo, too many watermarks, @_@, mismatched pupils, glowing eyes, negative space, blank page',
  'none': '',
};

final _legacyPresets = {for (final p in kDefaultPromptPresets) p.id: p};

Map<String, String> officialPositiveTiers(String model) {
  if (model == _curated45) {
    return const {
      'standard': 'very aesthetic, masterpiece, no text, rating:general',
      'none': '',
    };
  }
  final v5 = isNai5Model(model);
  return {
    if (v5)
      'standard': _legacyPresets['v5-standard']!.positive
    else
      'heavy': _legacyPresets['heavy']!.positive,
    'light': _legacyPresets[v5 ? 'v5-light' : 'light']!.positive,
    'none': '',
  };
}

Map<String, String> officialNegativeTiers(String model) {
  if (model == _curated45) return _curatedNegatives;
  final heavy = _legacyPresets['heavy']!.negative;
  return {
    'heavy': heavy,
    'light':
        _legacyPresets[isNai5Model(model) ? 'v5-light' : 'light']!.negative,
    'humanFocus': '$heavy, @_@, mismatched pupils, glowing eyes, bad anatomy',
    'furryFocus': _furryNegative,
    'none': '',
  };
}

String officialTierLabel(
  AppLocalizations l,
  String tier, {
  bool curated = false,
}) => switch (tier) {
  'standard' => curated ? l.modelPresetQualityTier : l.presetStandard,
  'heavy' => l.presetHeavy,
  'light' => l.presetLight,
  'humanFocus' => l.modelPresetHuman,
  'furryFocus' => l.modelPresetFurry,
  _ => l.modelPresetOff,
};

bool reservedPromptPresetId(String id) =>
    _legacyPresets.containsKey(id) ||
    id.startsWith(_officialPrefix) ||
    OfficialPromptPair.parse(id) != null;

/// A compact, self-contained canvas/history ID also works for a one-sided preset.
class OfficialPromptChoice {
  const OfficialPromptChoice(this.model, this.positive, this.negative);
  final String model;
  final String positive;
  final String negative;

  String get id {
    if (positive == 'none' && negative == 'none') return 'none';
    if (model != _curated45) {
      final v5 = isNai5Model(model);
      if (positive == (v5 ? 'standard' : 'heavy') && negative == 'heavy') {
        return v5 ? 'v5-standard' : 'heavy';
      }
      if (positive == 'light' && negative == 'light') {
        return v5 ? 'v5-light' : 'light';
      }
    }
    return '$_officialPrefix$model:$positive:$negative';
  }

  PromptPreset get preset =>
      _legacyPresets[id] ??
      PromptPreset(
        id: id,
        name: '$positive + $negative',
        positive: officialPositiveTiers(model)[positive]!,
        negative: officialNegativeTiers(model)[negative]!,
        isDefault: true,
        suffixPositive: true,
      );

  static OfficialPromptChoice? parse(String id) {
    if (!id.startsWith(_officialPrefix)) return null;
    final parts = id.substring(_officialPrefix.length).split(':');
    if (parts.length != 3 ||
        !presetModelLabels.containsKey(parts[0]) ||
        !officialPositiveTiers(parts[0]).containsKey(parts[1]) ||
        !officialNegativeTiers(parts[0]).containsKey(parts[2])) {
      return null;
    }
    return OfficialPromptChoice(parts[0], parts[1], parts[2]);
  }

  /// Translate tier names only when an old preset or a different model is imported.
  static OfficialPromptChoice? forModel(String model, String id) {
    if (!presetModelLabels.containsKey(model)) return null;
    final old = OfficialPromptPair.parse(id)?.forModel(model);
    if (old != null) {
      final pos = old.quality.name;
      return OfficialPromptChoice(
        model,
        officialPositiveTiers(model).containsKey(pos) ? pos : 'heavy',
        old.negative.name,
      );
    }
    final parsed = parse(id);
    if (parsed?.model == model) return parsed;
    final source = _presetOfficialSource[id];
    if (parsed == null && source == null) return null;
    final pos =
        parsed?.positive ??
        switch (id) {
          'heavy' || 'v5-standard' => 'standard',
          'light' || 'v5-light' => 'light',
          _ => 'none',
        };
    final neg = parsed?.negative ?? source?.uc ?? 'none';
    final options = officialPositiveTiers(model);
    return OfficialPromptChoice(
      model,
      options.containsKey(pos) ? pos : options.keys.first,
      officialNegativeTiers(model).containsKey(neg) ? neg : 'none',
    );
  }
}

PromptPreset? resolvePromptPreset(
  String id,
  List<PromptPreset> library,
  String model,
) {
  final effective = remapPromptPresetId(id, library, model);
  final pair = OfficialPromptPair.parse(effective);
  if (pair != null) {
    return PromptPreset(
      id: pair.id,
      name:
          '${qualityTierName(l10nNow, pair.quality)} / ${negativeTierName(l10nNow, pair.negative)}',
      positive: pair.positiveText(model),
      negative: pair.negativeText(model),
      suffixPositive: true,
      isDefault: true,
    );
  }
  return OfficialPromptChoice.parse(effective)?.preset ??
      library.where((p) => p.id == effective).firstOrNull;
}

typedef ModelPresetSlot = ({String activeId, String officialId});
const emptyModelPresetSlot = (activeId: 'none', officialId: 'none');

final modelPresetMemoryProvider =
    NotifierProvider<ModelPresetMemory, Map<String, ModelPresetSlot>>(
      ModelPresetMemory.new,
    );

/// Explicit picker choices are global per model. Reproducing an image edits only its canvas.
class ModelPresetMemory extends Notifier<Map<String, ModelPresetSlot>> {
  static const _key = 'model_prompt_presets';

  @override
  Map<String, ModelPresetSlot> build() {
    final prefs = ref.read(prefsStoreProvider);
    final raw = prefs.get(_key);
    if (raw != null) {
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        return {
          for (final entry in map.entries)
            if (entry.value case {
              'active': final String active,
              'official': final String official,
            })
              entry.key: (activeId: active, officialId: official),
        };
      } on FormatException {
        return {};
      } on TypeError {
        return {};
      }
    }
    return _fromWorkspace(ref.read(appStoresProvider).workspace);
  }

  // Complete the one-time migration before windows or import routes can edit a canvas.
  static Future<void> initialize(
    PrefsStore prefs,
    WorkspaceStore workspace,
  ) async {
    if (prefs.get(_key) == null) {
      await _write(prefs, _fromWorkspace(workspace));
    }
  }

  static Map<String, ModelPresetSlot> _fromWorkspace(WorkspaceStore workspace) {
    final migrated = <String, ModelPresetSlot>{};
    void remember(String model, String id) {
      final official =
          OfficialPromptPair.parse(id)?.forModel(model).id ??
          OfficialPromptChoice.forModel(model, id)?.id;
      migrated[model] = (
        activeId: official ?? id,
        officialId: official ?? 'none',
      );
    }

    for (final canvas
        in workspace.initialCanvases?.canvases ?? <CanvasDraft>[]) {
      final model = canvas.prompts.sampling?.model;
      if (model != null) remember(model, canvas.prompts.promptPresetId);
    }
    final current = workspace.initial ?? GenerateState.initial();
    remember(current.params.model, current.promptPresetId);
    return migrated;
  }

  static Future<void> _write(
    PrefsStore prefs,
    Map<String, ModelPresetSlot> slots,
  ) => prefs.write(
    key: _key,
    value: jsonEncode({
      for (final e in slots.entries)
        e.key: {'active': e.value.activeId, 'official': e.value.officialId},
    }),
  );

  Future<void> select(String model, String id) async {
    final slot = (
      activeId: id,
      officialId: reservedPromptPresetId(id)
          ? id
          : state[model]?.officialId ?? 'none',
    );
    if (slot == state[model]) return;
    state = {...state, model: slot};
    await _write(ref.read(prefsStoreProvider), state);
  }

  void forget(String id) {
    if (!state.values.any((slot) => slot.activeId == id)) return;
    state = {
      for (final e in state.entries)
        e.key: e.value.activeId == id ? emptyModelPresetSlot : e.value,
    };
    _write(ref.read(prefsStoreProvider), state);
  }
}
