import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import '../../core/store/gen_settings.dart';
import '../../core/theme/theme_settings.dart';
import '../gallery/save_settings.dart';
import '../profile/widgets/settings_anchor.dart';
import 'assistant_settings.dart';

/// Only reversible display choices have setters. Never accept a key, a provider
/// or a value supplied by a service, a saved conversation or a manual page.
class AppPreference {
  const AppPreference(this.values, this.read, this.write);
  final List<String> values;
  final int Function(ThemeSettings) read;
  final ThemeSettings Function(ThemeSettings, int) write;
}

AppPreference _switch(
  bool Function(ThemeSettings) read,
  ThemeSettings Function(ThemeSettings, bool) write, [
  List<String> values = const ['关闭', '开启'],
]) => AppPreference(values, (s) => read(s) ? 1 : 0, (s, i) => write(s, i == 1));

const _position = ['跟随', '固定侧面'];
final appPreferences = Map<SettingId, AppPreference>.unmodifiable({
  SettingId.themeMode: AppPreference(
    const ['跟随系统', '浅色', '深色'],
    (s) => s.mode.index,
    (s, i) => s.copyWith(mode: ThemeMode.values[i]),
  ),
  SettingId.pageAlign: _switch(
    (s) => s.pageAlignment == PageAlignment.left,
    (s, v) => s.copyWith(
      pageAlignment: v ? PageAlignment.left : PageAlignment.center,
    ),
    const ['居中', '居左'],
  ),
  SettingId.showTools: _switch(
    (s) => s.showTools,
    (s, v) => s.copyWith(showTools: v),
  ),
  SettingId.textCategories: _switch(
    (s) => s.textCategories,
    (s, v) => s.copyWith(textCategories: v),
  ),
  SettingId.collapsiblePrompts: _switch(
    (s) => s.collapsiblePromptCards,
    (s, v) => s.copyWith(collapsiblePromptCards: v),
  ),
  SettingId.compactSizePresets: _switch(
    (s) => s.compactSizePresets,
    (s, v) => s.copyWith(compactSizePresets: v),
  ),
  SettingId.showQuickInspiration: _switch(
    (s) => s.showQuickInspiration,
    (s, v) => s.copyWith(showQuickInspiration: v),
  ),
  SettingId.blockEditorPlace: _switch(
    (s) => s.blockEditorFixedToSide,
    (s, v) => s.copyWith(blockEditorFixedToSide: v),
    _position,
  ),
  SettingId.completionPlace: _switch(
    (s) => s.completionFixedToSide,
    (s, v) => s.copyWith(completionFixedToSide: v),
    _position,
  ),
  SettingId.studioCompletionPlace: _switch(
    (s) => s.studioCompletionFixedToSide,
    (s, v) => s.copyWith(studioCompletionFixedToSide: v),
    _position,
  ),
  SettingId.studioOpenMode: _switch(
    (s) => s.studioSeparateWindow,
    (s, v) => s.copyWith(studioSeparateWindow: v),
    const ['页面', '独立窗口'],
  ),
  SettingId.galleryGroupLayout: _switch(
    (s) => s.galleryGroupSidebar,
    (s, v) => s.copyWith(galleryGroupSidebar: v),
    const ['横向滚动', '左侧分组栏'],
  ),
  SettingId.codexHoverPreview: _switch(
    (s) => s.codexHoverPreview,
    (s, v) => s.copyWith(codexHoverPreview: v),
  ),
  SettingId.workshopAnim: _switch(
    (s) => s.workshopDrawAnimation,
    (s, v) => s.copyWith(workshopDrawAnimation: v),
  ),
});

String _toggle(bool v) => v ? '开启' : '关闭';
Future<String?> currentPreference(Ref ref, SettingId id) async {
  final s = ref.read(themeSettingsProvider);
  final choice = appPreferences[id];
  if (choice != null) return choice.values[choice.read(s)];
  switch (id) {
    case SettingId.textScale:
      return '${(s.textScale * 100).round()}%';
    case SettingId.showAssistant:
      return _toggle(s.showAssistant);
    case SettingId.foldImageImports:
      return _toggle(s.foldImageImports);
    case SettingId.foldLibraryImports:
      return _toggle(s.foldLibraryImports);
    case SettingId.foldAfterInspirationSave:
      return _toggle(s.foldAfterInspirationSave);
    case SettingId.promptSections:
    case SettingId.retryOn429:
    case SettingId.streamGen:
    case SettingId.retryCount:
    case SettingId.retryDelay:
      final gen = await ref.read(genSettingsProvider.future);
      return switch (id) {
        SettingId.promptSections => _toggle(gen.promptSections),
        SettingId.streamGen => _toggle(gen.streamGen),
        SettingId.retryCount => '${gen.retryCount} 次',
        SettingId.retryDelay => '${gen.retryDelaySecs} 秒',
        _ => _toggle(gen.retryOn429),
      };
    case SettingId.saveFormat:
    case SettingId.saveMeta:
      final save = await ref.read(saveSettingsProvider.future);
      if (id == SettingId.saveFormat) return save.format.name.toUpperCase();
      if (save.format == SaveFormat.jpg) return 'JPG 导出不保留元数据';
      return switch (save.meta) {
        SaveMeta.clean => '清除元数据',
        SaveMeta.original => '保留原始元数据',
        SaveMeta.custom => '自定义元数据',
      };
    default:
      return null;
  }
}

class PreferenceChange {
  const PreferenceChange(this.id, this.from, this.to, {this.applied = false});
  final SettingId id;
  final int from, to;
  final bool applied;
  String get description {
    final options = appPreferences[id]!.values;
    return '${options[from]} → ${options[to]}';
  }
}

typedef ChangeOutcome = ({String message, PreferenceChange? change});

/// Called only by the assistant notifier, with a live proposal created locally.
/// Check the permission and previous value again after any confirmation delay.
Future<ChangeOutcome> executePreferenceChange(
  Ref ref,
  PreferenceChange c,
) async {
  final access = ref.read(assistantSettingsProvider).value;
  final item = appPreferences[c.id];
  final undo = c.applied;
  final verb = undo ? '撤销' : '修改';
  ChangeOutcome failed(String why) => (message: '$why，未$verb。', change: null);
  if (access == null ||
      !access.helpRead ||
      access.helpEdit == AppEditAccess.deny ||
      item == null) {
    return failed('没有修改权限');
  }
  final expected = undo ? c.to : c.from;
  final target = undo ? c.from : c.to;
  if (target < 0 ||
      target >= item.values.length ||
      item.read(ref.read(themeSettingsProvider)) != expected) {
    return failed('设置已变化，请重新查询');
  }
  final next = undo
      ? null
      : PreferenceChange(c.id, c.from, c.to, applied: true);
  var persisted = true;
  try {
    final store = ref.read(prefsStoreProvider);
    ref
        .read(themeSettingsProvider.notifier)
        .patch((s) => item.write(s, target));
    await store.idle;
  } catch (_) {
    persisted = false;
  }
  if (!ref.mounted || item.read(ref.read(themeSettingsProvider)) != target) {
    return (message: '无法确认$verb结果，请重新查询。', change: null);
  }
  final value = item.values[target];
  return (
    message: persisted
        ? (undo ? '已撤销，恢复为「$value」。' : '已修改为「$value」。')
        : '当前为「$value」，保存失败，重启后可能失效。',
    change: next,
  );
}
