import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../store/app_stores.dart';
import '../store/prefs_store.dart';
import 'theme_palette.dart';

export 'theme_palette.dart' show ThemeSeed, themeSeeds;

/// 默认主题色(未选过时的档位)。
const kDefaultSeedKey = 'sky';

const kFloatThemeKey = 'float';

String floatThemeKey(FloatAccent accent) =>
    accent == kFloatBlue ? kFloatThemeKey : '$kFloatThemeKey:${accent.key}';

FloatAccent? _floatAccentOf(String key) {
  for (final accent in floatAccents) {
    if (floatThemeKey(accent) == key) return accent;
  }
  return null;
}

String _seedKeyOf(Object? value) =>
    value is String &&
        (_floatAccentOf(value) != null || themeSeeds.any((s) => s.key == value))
    ? value
    : kDefaultSeedKey;

String _languageOf(Object? value) =>
    value is String && const ['', 'zh', 'en', 'ja'].contains(value)
    ? value
    : 'zh';

const kMinAppTextScale = .8;
const kMaxAppTextScale = 1.4;

double _textScale(Object? value) => value is num && value.isFinite
    ? value.clamp(kMinAppTextScale, kMaxAppTextScale).toDouble()
    : 1.0;

/// 桌面「我的」页面右侧内容区的水平对齐方式。
enum GalleryDragFeel {
  crisp(170, 150, Cubic(.2, .8, .2, 1), 1.03, 0),
  smooth(240, 195, Cubic(.22, 1, .36, 1), 1.045, 2.2),
  bouncy(300, 230, Cubic(.22, 1.16, .36, 1), 1.055, 2.8);

  const GalleryDragFeel(
    this.moveMs,
    this.settleMs,
    this.curve,
    this.scale,
    this.maxTilt,
  );
  final int moveMs, settleMs;
  final Curve curve;
  final double scale, maxTilt;
}

enum PageAlignment { center, left }

enum InspirationCategoryBarMode { more, scroll }

/// 外观与体验设置(持久化):主题、导航、触感与桌面字号、内容对齐。
class ThemeSettings {
  const ThemeSettings({
    this.mode = ThemeMode.light,
    this.seedKey = kDefaultSeedKey,
    this.haptics = true,
    this.showAssistant = true,
    this.showTools = true,
    this.pageAlignment = PageAlignment.center,
    this.textScale = 1.0,
    this.compactCharCards = false,
    this.collapsiblePromptCards = true,
    this.textCategories = false,
    this.compactSizePresets = false,
    this.foldAfterInspirationSave = true,
    this.showQuickInspiration = true,
    this.foldLibraryImports = true,
    this.foldImageImports = true,
    this.workshopDrawAnimation = true,
    this.blockEditorFixedToSide = false,
    this.completionFixedToSide = false,
    this.studioCompletionFixedToSide = true,
    this.studioSeparateWindow = false,
    this.studioPageReturn = true,
    this.studioWindowReturn = false,
    this.codexHoverPreview = true,
    this.galleryDragFeel = GalleryDragFeel.smooth,
    this.galleryGroupSidebar = false,
    this.inspirationCategoryBar = InspirationCategoryBarMode.more,
    this.inspirationMatchAnyTag = false,
    this.language = 'zh',
  });

  final ThemeMode mode;
  final String seedKey;

  /// Keep existing desktop installations in Chinese until explicitly changed.
  /// An empty value follows the system language.
  final String language;
  Locale? get locale => language.isEmpty ? null : Locale(language);
  FloatAccent? get floatAccent => _floatAccentOf(seedKey);
  bool get float => floatAccent != null;

  /// 关掉后 app 内所有振动静默(实际拦在 [Haptics])。
  final bool haptics;

  /// 底栏显不显示「AI」那一格。关掉只是**藏起入口**,助手本身照旧 ——
  /// 已经导入过的改动、归档的会话都不受影响,开回来还在。
  ///
  /// 放在主题设置里是因为它和深浅模式一样要在 ProviderScope 建立之前就读到
  /// (底栏首帧就得知道画几格),而这份是全 app 唯一一个同步加载的偏好。
  final bool showAssistant;

  /// 桌面工具箱入口在顶部导航和「我的」之间切换，默认放在顶部导航。
  final bool showTools;

  final PageAlignment pageAlignment;

  /// 相对于桌面默认字号的用户倍率，叠加在系统文字缩放上。
  final double textScale;

  final bool compactCharCards;

  /// 桌面主体、分区和角色提示词卡允许手动折叠，默认开启。
  final bool collapsiblePromptCards;
  final bool textCategories;
  final bool compactSizePresets;
  final bool foldAfterInspirationSave;
  final bool showQuickInspiration;
  final bool foldLibraryImports;
  final bool foldImageImports;
  final bool workshopDrawAnimation;
  final bool blockEditorFixedToSide;
  final bool completionFixedToSide;
  final bool studioCompletionFixedToSide;
  final bool studioSeparateWindow;
  final bool studioPageReturn;
  final bool studioWindowReturn;

  bool studioReturns(bool window) =>
      window ? studioWindowReturn : studioPageReturn;

  ThemeSettings withStudioReturn(bool window, bool value) => window
      ? copyWith(studioWindowReturn: value)
      : copyWith(studioPageReturn: value);
  final bool codexHoverPreview;
  final GalleryDragFeel galleryDragFeel;
  final bool galleryGroupSidebar;
  final InspirationCategoryBarMode inspirationCategoryBar;
  final bool inspirationMatchAnyTag;

  ThemeSeed get seed => themeSeeds.firstWhere(
    (s) => s.key == seedKey,
    orElse: () => themeSeeds.firstWhere((s) => s.key == kDefaultSeedKey),
  );

  ThemeSettings copyWith({
    ThemeMode? mode,
    String? seedKey,
    bool? haptics,
    bool? showAssistant,
    bool? showTools,
    PageAlignment? pageAlignment,
    double? textScale,
    bool? compactCharCards,
    bool? collapsiblePromptCards,
    bool? textCategories,
    bool? compactSizePresets,
    bool? foldAfterInspirationSave,
    bool? showQuickInspiration,
    bool? foldLibraryImports,
    bool? foldImageImports,
    bool? workshopDrawAnimation,
    bool? blockEditorFixedToSide,
    bool? completionFixedToSide,
    bool? studioCompletionFixedToSide,
    bool? studioSeparateWindow,
    bool? studioPageReturn,
    bool? studioWindowReturn,
    bool? codexHoverPreview,
    GalleryDragFeel? galleryDragFeel,
    bool? galleryGroupSidebar,
    InspirationCategoryBarMode? inspirationCategoryBar,
    bool? inspirationMatchAnyTag,
    String? language,
  }) => ThemeSettings(
    mode: mode ?? this.mode,
    seedKey: seedKey ?? this.seedKey,
    language: language == null ? this.language : _languageOf(language),
    haptics: haptics ?? this.haptics,
    showAssistant: showAssistant ?? this.showAssistant,
    showTools: showTools ?? this.showTools,
    pageAlignment: pageAlignment ?? this.pageAlignment,
    textScale: textScale == null ? this.textScale : _textScale(textScale),
    compactCharCards: compactCharCards ?? this.compactCharCards,
    collapsiblePromptCards:
        collapsiblePromptCards ?? this.collapsiblePromptCards,
    textCategories: textCategories ?? this.textCategories,
    compactSizePresets: compactSizePresets ?? this.compactSizePresets,
    foldAfterInspirationSave:
        foldAfterInspirationSave ?? this.foldAfterInspirationSave,
    showQuickInspiration: showQuickInspiration ?? this.showQuickInspiration,
    foldLibraryImports: foldLibraryImports ?? this.foldLibraryImports,
    foldImageImports: foldImageImports ?? this.foldImageImports,
    workshopDrawAnimation: workshopDrawAnimation ?? this.workshopDrawAnimation,
    blockEditorFixedToSide:
        blockEditorFixedToSide ?? this.blockEditorFixedToSide,
    completionFixedToSide: completionFixedToSide ?? this.completionFixedToSide,
    studioCompletionFixedToSide:
        studioCompletionFixedToSide ?? this.studioCompletionFixedToSide,
    studioSeparateWindow: studioSeparateWindow ?? this.studioSeparateWindow,
    studioPageReturn: studioPageReturn ?? this.studioPageReturn,
    studioWindowReturn: studioWindowReturn ?? this.studioWindowReturn,
    codexHoverPreview: codexHoverPreview ?? this.codexHoverPreview,
    galleryDragFeel: galleryDragFeel ?? this.galleryDragFeel,
    galleryGroupSidebar: galleryGroupSidebar ?? this.galleryGroupSidebar,
    inspirationCategoryBar:
        inspirationCategoryBar ?? this.inspirationCategoryBar,
    inspirationMatchAnyTag:
        inspirationMatchAnyTag ?? this.inspirationMatchAnyTag,
  );

  /// 脏数据(旧版本/已下架的档位,如早先那档深蓝)回退默认。
  factory ThemeSettings.fromJson(Map<String, dynamic> j) => ThemeSettings(
    mode: ThemeMode.values.asNameMap()[j['mode']] ?? ThemeMode.light,
    seedKey: _seedKeyOf(j['seed']),
    language: _languageOf(j['language']),
    haptics: j['haptics'] != false,
    showAssistant: j['showAssistant'] != false,
    showTools: j['showTools'] != false,
    pageAlignment:
        PageAlignment.values.asNameMap()[j['pageAlignment']] ??
        PageAlignment.center,
    textScale: _textScale(j['textScale']),
    compactCharCards: j['compactCharCards'] == true,
    collapsiblePromptCards: j['collapsiblePromptCards'] != false,
    textCategories: j['textCategories'] == true,
    compactSizePresets: j['compactSizePresets'] == true,
    foldAfterInspirationSave: j['foldAfterInspirationSave'] != false,
    showQuickInspiration: j['showQuickInspiration'] != false,
    foldLibraryImports: j['foldLibraryImports'] != false,
    // 旧设置只迁移一次，之后库词和图片可以分别开关。
    foldImageImports:
        (j['foldImageImports'] ?? j['foldLibraryImports']) != false,
    workshopDrawAnimation: j['workshopDrawAnimation'] != false,
    blockEditorFixedToSide: j['blockEditorFixedToSide'] == true,
    completionFixedToSide: j['completionFixedToSide'] == true,
    studioCompletionFixedToSide: j['studioCompletionFixedToSide'] != false,
    studioSeparateWindow: j['studioSeparateWindow'] == true,
    studioPageReturn: j['studioPageReturn'] != false,
    studioWindowReturn: j['studioWindowReturn'] == true,
    codexHoverPreview: j['codexHoverPreview'] != false,
    galleryDragFeel:
        GalleryDragFeel.values.asNameMap()[j['galleryDragFeel']] ??
        GalleryDragFeel.smooth,
    galleryGroupSidebar: j['galleryGroupSidebar'] == true,
    inspirationCategoryBar:
        InspirationCategoryBarMode.values
            .asNameMap()[j['inspirationCategoryBar']] ??
        (j['inspirationRowSnap'] == true
            ? InspirationCategoryBarMode.scroll
            : InspirationCategoryBarMode.more),
    inspirationMatchAnyTag: j['inspirationMatchAnyTag'] == true,
  );

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'seed': seedKey,
    'language': language,
    'haptics': haptics,
    'showAssistant': showAssistant,
    'showTools': showTools,
    'pageAlignment': pageAlignment.name,
    'textScale': textScale,
    'compactCharCards': compactCharCards,
    'collapsiblePromptCards': collapsiblePromptCards,
    'textCategories': textCategories,
    'compactSizePresets': compactSizePresets,
    'foldAfterInspirationSave': foldAfterInspirationSave,
    'showQuickInspiration': showQuickInspiration,
    'foldLibraryImports': foldLibraryImports,
    'foldImageImports': foldImageImports,
    'workshopDrawAnimation': workshopDrawAnimation,
    'blockEditorFixedToSide': blockEditorFixedToSide,
    'completionFixedToSide': completionFixedToSide,
    'studioCompletionFixedToSide': studioCompletionFixedToSide,
    'studioSeparateWindow': studioSeparateWindow,
    'studioPageReturn': studioPageReturn,
    'studioWindowReturn': studioWindowReturn,
    'codexHoverPreview': codexHoverPreview,
    'galleryDragFeel': galleryDragFeel.name,
    'galleryGroupSidebar': galleryGroupSidebar,
    'inspirationCategoryBar': inspirationCategoryBar.name,
    'inspirationMatchAnyTag': inspirationMatchAnyTag,
  };

  @override
  bool operator ==(Object other) =>
      other is ThemeSettings &&
      other.mode == mode &&
      other.seedKey == seedKey &&
      other.language == language &&
      other.haptics == haptics &&
      other.showAssistant == showAssistant &&
      other.showTools == showTools &&
      other.pageAlignment == pageAlignment &&
      other.textScale == textScale &&
      other.compactCharCards == compactCharCards &&
      other.collapsiblePromptCards == collapsiblePromptCards &&
      other.textCategories == textCategories &&
      other.compactSizePresets == compactSizePresets &&
      other.foldAfterInspirationSave == foldAfterInspirationSave &&
      other.showQuickInspiration == showQuickInspiration &&
      other.foldLibraryImports == foldLibraryImports &&
      other.foldImageImports == foldImageImports &&
      other.workshopDrawAnimation == workshopDrawAnimation &&
      other.blockEditorFixedToSide == blockEditorFixedToSide &&
      other.completionFixedToSide == completionFixedToSide &&
      other.studioCompletionFixedToSide == studioCompletionFixedToSide &&
      other.studioSeparateWindow == studioSeparateWindow &&
      other.studioPageReturn == studioPageReturn &&
      other.studioWindowReturn == studioWindowReturn &&
      other.codexHoverPreview == codexHoverPreview &&
      other.galleryDragFeel == galleryDragFeel &&
      other.galleryGroupSidebar == galleryGroupSidebar &&
      other.inspirationCategoryBar == inspirationCategoryBar &&
      other.inspirationMatchAnyTag == inspirationMatchAnyTag;

  @override
  int get hashCode => Object.hashAll([
    mode,
    seedKey,
    language,
    haptics,
    showAssistant,
    showTools,
    pageAlignment,
    textScale,
    compactCharCards,
    collapsiblePromptCards,
    textCategories,
    compactSizePresets,
    foldAfterInspirationSave,
    showQuickInspiration,
    foldLibraryImports,
    foldImageImports,
    workshopDrawAnimation,
    blockEditorFixedToSide,
    completionFixedToSide,
    studioCompletionFixedToSide,
    studioSeparateWindow,
    studioPageReturn,
    studioWindowReturn,
    codexHoverPreview,
    galleryDragFeel,
    galleryGroupSidebar,
    inspirationCategoryBar,
    inspirationMatchAnyTag,
  ]);
}

const _key = 'theme_settings';

/// 启动时预读的初始值(main 注入,首帧即为用户配色,不闪变)。
final themeInitProvider = Provider<ThemeSettings>((_) => const ThemeSettings());

/// 首帧前的预读。`main()` 在 ProviderScope 之前调用,拿不到 ref,所以直接
/// 收 [PrefsStore] —— 它此时已随 `AppStores.open()` 一次性读进内存,
/// 这里**不再产生任何 I/O**(此前是第二次读 secure storage,要解 Keystore)。
ThemeSettings loadThemeSettings(PrefsStore prefs) {
  try {
    final raw = prefs.get(_key);
    if (raw == null || raw.isEmpty) return const ThemeSettings();
    return ThemeSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  } catch (_) {
    return const ThemeSettings();
  }
}

final themeSettingsProvider =
    NotifierProvider<ThemeSettingsNotifier, ThemeSettings>(
      ThemeSettingsNotifier.new,
    );

class ThemeSettingsNotifier extends Notifier<ThemeSettings> {
  @override
  ThemeSettings build() => ref.watch(themeInitProvider);

  /// 先改状态(全局即时换肤),再尽力持久化。
  void patch(ThemeSettings Function(ThemeSettings) change) {
    state = change(state);
    _persist(state);
  }

  Future<void> _persist(ThemeSettings s) async {
    try {
      await ref
          .read(prefsStoreProvider)
          .write(key: _key, value: jsonEncode(s.toJson()));
    } catch (_) {}
  }
}
