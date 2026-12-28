import '../../l10n/l10n.dart';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/platform/desktop.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/image_drop.dart';
import '../profile/widgets/settings_ui.dart';
import 'generate_state.dart';
import 'preset_file.dart';
import 'prompt_presets.dart';
import 'widgets/common.dart';
import '../../core/util/haptics.dart';

part 'model_preset_panel.dart';

final _openPresetManagers = Expando<Future<void>>('preset-managers');

/// The desktop shortcut shares the full manager's state and actions.
Future<void> showPromptPresetManager(BuildContext context) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final existing = _openPresetManagers[navigator];
  if (existing != null) return existing;
  final opened = showDialog<void>(
    context: context,
    useRootNavigator: true,
    requestFocus: true,
    builder: (_) => const Dialog(
      key: ValueKey('prompt-preset-manager-dialog'),
      constraints: BoxConstraints(maxWidth: 760, maxHeight: 676),
      insetPadding: EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 760,
        height: 676,
        child: PromptPresetManagePage(compact: true),
      ),
    ),
  );
  final result = opened.whenComplete(
    () => _openPresetManagers[navigator] = null,
  );
  _openPresetManagers[navigator] = result;
  return result;
}

typedef _PresetDraft = ({
  String name,
  String positive,
  String negative,
  bool suffix,
});

/// 提示词预设管理页:激活切换 + 自定义增删改/导入 + 拖动排序。
/// 入口:高级设置「管理预设」/ 我的页卡片。
class PromptPresetManagePage extends ConsumerStatefulWidget {
  const PromptPresetManagePage({super.key, this.compact = false});

  final bool compact;

  @override
  ConsumerState<PromptPresetManagePage> createState() =>
      _PromptPresetManagePageState();
}

class _PromptPresetManagePageState
    extends ConsumerState<PromptPresetManagePage> {
  bool _importing = false;
  bool _editing = false;
  final _messages = GlobalKey<ScaffoldMessengerState>();

  Future<List<PromptPreset>> _readPresets(
    PlatformFile file,
    AppLocalizations l10n,
  ) async {
    const maxBytes = 5 * 1024 * 1024;
    if (p.extension(file.name).toLowerCase() != '.json') {
      throw FormatException(l10n.promptPresetSelectJson);
    }
    var bytes = file.bytes;
    if (file.size > maxBytes) {
      throw FormatException(l10n.promptPresetFileTooLarge);
    }
    if (bytes == null) {
      final path = file.path;
      if (path == null) throw FormatException(l10n.fileReadFailed);
      final source = File(path);
      if (await source.length() > maxBytes) {
        throw FormatException(l10n.promptPresetFileTooLarge);
      }
      bytes = await source.readAsBytes();
    }
    if (bytes.length > maxBytes) {
      throw FormatException(l10n.promptPresetFileTooLarge);
    }
    return parsePresetFile(utf8.decode(bytes));
  }

  Future<void> _importFiles([List<String>? dropped]) async {
    if (_importing) return;
    setState(() => _importing = true);
    final l10n = context.l10n;
    try {
      final files = dropped == null
          ? (await FilePicker.platform.pickFiles(
              dialogTitle: l10n.desktopImportPresetsJSON,
              type: FileType.custom,
              allowedExtensions: const ['json'],
              allowMultiple: true,
              withData: kIsWeb,
              lockParentWindow: true,
            ))?.files
          : [
              for (final path in dropped)
                PlatformFile(name: p.basename(path), path: path, size: 0),
            ];
      if (!mounted || files == null || files.isEmpty) return;
      final byId = <String, PromptPreset>{};
      final failures = <String>[];
      for (final file in files) {
        if (!mounted) return;
        try {
          for (final preset in await _readPresets(file, l10n)) {
            byId[preset.id] = preset;
          }
        } on FormatException catch (error) {
          failures.add('${file.name} · ${error.message}');
        } on FileSystemException {
          failures.add('${file.name} · ${l10n.fileReadFailed}');
        }
      }
      if (!mounted) return;
      var count = 0;
      if (byId.isNotEmpty) {
        try {
          count = await ref
              .read(promptPresetsProvider.notifier)
              .importPresets(byId.values.toList(), requirePersistence: true);
        } catch (_) {
          if (mounted) _message(l10n.promptPresetSaveFailed);
          return;
        }
      }
      if (!mounted) return;
      final summary = [
        if (count > 0) l10n.promptPresetsImported(count),
        if (failures.length == 1) l10n.importFailed(failures.single),
        if (failures.length > 1) l10n.filesImportFailed(failures.length),
      ];
      _message(
        summary.isEmpty ? l10n.nothingToImport : summary.join('\n'),
        failures: failures,
      );
    } catch (_) {
      if (mounted) _message(l10n.importFailed(l10n.fileReadFailed));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _message(String text, {List<String> failures = const []}) {
    (_messages.currentState ?? ScaffoldMessenger.of(context)).showSnackBar(
      SnackBar(
        content: Text(text),
        action: failures.length > 1
            ? SnackBarAction(
                label: context.l10n.desktopViewDetails,
                onPressed: () {
                  if (!mounted) return;
                  showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: Text(ctx.l10n.filesImportFailed(failures.length)),
                      scrollable: true,
                      content: SelectableText(failures.join('\n')),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text(ctx.l10n.close),
                        ),
                      ],
                    ),
                  );
                },
              )
            : null,
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref, {
    PromptPreset? preset,
    PromptPreset? createFrom,
  }) async {
    if (_editing) return;
    _editing = true;
    try {
      final seed = preset ?? createFrom;
      final r = widget.compact || ref.read(desktopModeProvider)
          ? await showDialog<_PresetDraft>(
              context: context,
              requestFocus: true,
              builder: (_) => Dialog(
                key: const ValueKey('prompt-preset-editor-dialog'),
                constraints: const BoxConstraints(
                  maxWidth: 640,
                  maxHeight: 620,
                ),
                insetPadding: const EdgeInsets.all(16),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  width: 640,
                  child: _PresetEditSheet(preset: seed, compact: true),
                ),
              ),
            )
          : await showModalBottomSheet<_PresetDraft>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => _PresetEditSheet(preset: seed),
            );
      if (r == null || !mounted) return; // 取消 / 只读查看
      final n = ref.read(promptPresetsProvider.notifier);
      if (preset == null) {
        await n.add(
          name: r.name,
          positive: r.positive,
          negative: r.negative,
          suffixPositive: r.suffix,
        );
      } else {
        await n.updatePreset(
          preset.id,
          name: r.name,
          positive: r.positive,
          negative: r.negative,
          suffixPositive: r.suffix,
        );
      }
    } finally {
      _editing = false;
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    PromptPreset p,
  ) async {
    final ok = await confirmDialog(
      context,
      title: context.l10n.deletePreset,
      message: context.l10n.deletePresetBody(
        presetDisplayName(context.l10n, p),
      ),
      confirmLabel: context.l10n.delete,
    );
    if (!ok || !mounted) return;
    await ref.read(promptPresetsProvider.notifier).remove(p.id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final l = context.l10n;
    final library = ref.watch(promptPresetsProvider);
    final presets = library.value?.presets ?? const <PromptPreset>[];
    final custom = presets.where((p) => !p.isDefault).toList();
    final model = ref.watch(generateProvider.select((s) => s.params.model));
    final medium = ref.watch(
      generateProvider.select((s) => s.params.isNaiMedium),
    );
    final active = ref.watch(activePromptPresetProvider);
    final activeId = active?.id ?? 'none';
    final memory = ref.watch(modelPresetMemoryProvider);
    final slot = memory[model] ?? emptyModelPresetSlot;
    final customActive = active != null && !active.isDefault;
    final choice = OfficialPromptChoice.forModel(
      model,
      customActive ? slot.officialId : activeId,
    );
    final saved = _presetSummary(l, model, slot.activeId, presets);
    final temporary = _presetSummary(l, model, activeId, presets);
    final desktop = ref.watch(desktopModeProvider);
    final settings = desktop && !widget.compact;
    final shortModel = presetModelLabels[model] ?? model;
    final canClose = widget.compact || Navigator.canPop(context);

    void select(String id) {
      Haptics.selection();
      ref.read(promptPresetsProvider.notifier).setActive(id);
    }

    final page = ScaffoldMessenger(
      key: _messages,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide =
                  constraints.maxWidth >= 580 &&
                  MediaQuery.textScalerOf(context).scale(14) < 19;
              final margin = settings ? 14.0 : (wide ? 20.0 : 10.0);
              final heading = Row(
                children: [
                  if (!widget.compact && canClose) const BackButton(),
                  Flexible(
                    child: Text(
                      l.promptPresets,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: settings
                          ? context.texts.headlineSmall
                          : context.texts.titleMedium!.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                    ),
                  ),
                  if (wide && !settings) ...[
                    const SizedBox(width: 9),
                    _PresetBadge(l.modelPresetMemory, highlight: true),
                  ],
                ],
              );
              final header = ColoredBox(
                color: settings ? scheme.surface : scheme.surfaceContainerLow,
                child: Padding(
                  padding: settings
                      ? const EdgeInsets.only(bottom: 18)
                      : EdgeInsets.symmetric(horizontal: margin, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(child: heading),
                      IconButton(
                        tooltip: l.desktopImportPresetsJSON,
                        onPressed: library.value == null || _importing
                            ? null
                            : () => _importFiles(),
                        icon: _importing
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.file_upload_outlined),
                      ),
                      if (wide)
                        Tooltip(
                          message: l.newPreset,
                          child: OutlinedButton.icon(
                            onPressed: () => _edit(context, ref),
                            icon: const Icon(Icons.add, size: 16),
                            label: Text(l.modelPresetNew),
                          ),
                        )
                      else
                        IconButton(
                          tooltip: l.newPreset,
                          onPressed: () => _edit(context, ref),
                          icon: const Icon(Icons.add),
                        ),
                      if (widget.compact)
                        IconButton(
                          key: const ValueKey('prompt-preset-manager-close'),
                          tooltip: l.desktopClosePresets,
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
                        ),
                    ],
                  ),
                ),
              );
              final tabs = _ModelPresetTabs(
                model: model,
                memory: memory,
                library: presets,
                embedded: settings,
                onModel: (next) {
                  final gen = ref.read(generateProvider.notifier);
                  if (next != model) {
                    gen.setModel(next);
                  } else if (slot.activeId != activeId) {
                    gen.setPromptPreset(slot.activeId);
                  }
                },
              );
              final controls = choice != null
                  ? _OfficialPresetControls(
                      key: ValueKey('official-$model'),
                      choice: choice,
                      displayPreset: !customActive && active != null
                          ? active
                          : choice.preset,
                      customActive: customActive,
                      showStatus: !settings,
                      medium: medium,
                      onSelect: select,
                      onCopy: () {
                        final p = !customActive && active != null
                            ? active
                            : choice.preset;
                        _edit(
                          context,
                          ref,
                          createFrom: PromptPreset(
                            id: '',
                            name:
                                '$shortModel · ${_shortTier(l, choice.positive, model)} + ${_shortTier(l, choice.negative, model)}',
                            positive: p.positive,
                            negative: p.negative,
                            suffixPositive: true,
                          ),
                        );
                      },
                    )
                  : Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final p in promptPresetsForModel(
                          presets,
                          model,
                        ).where((p) => p.isDefault))
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ChoiceChip(
                                label: Text(presetDisplayName(l, p)),
                                selected: activeId == p.id,
                                onSelected: (_) => select(p.id),
                              ),
                              IconButton(
                                tooltip: l.viewPreset,
                                onPressed: () => _edit(context, ref, preset: p),
                                icon: const Icon(
                                  Icons.visibility_outlined,
                                  size: 17,
                                ),
                              ),
                            ],
                          ),
                      ],
                    );
              final list = ReorderableListView(
                padding: EdgeInsets.fromLTRB(margin, 14, margin, 12),
                buildDefaultDragHandles: false,
                proxyDecorator: dragProxy,
                onReorderStart: dragStartHaptic,
                onReorderEnd: dragEndHaptic,
                onReorderItem: (from, to) => ref
                    .read(promptPresetsProvider.notifier)
                    .reorder(
                      presets.indexOf(custom[from]),
                      presets.indexOf(custom[to]),
                    ),
                header: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (settings) header,
                    if (settings || choice != null)
                      _PresetPanel(
                        tabs: settings ? tabs : null,
                        customActive: customActive,
                        child: controls,
                      )
                    else
                      controls,
                    const SizedBox(height: 16),
                    if (settings)
                      SettingsLabel('${l.modelPresetShared} · ${custom.length}')
                    else
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            '${l.modelPresetShared} · ${custom.length}',
                            style: context.texts.titleSmall!.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            desktop
                                ? l.modelPresetImportSort
                                : l.promptPresetTouchImportHint,
                            style: context.texts.labelSmall!.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    if (!settings) const SizedBox(height: 9),
                    if (custom.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Center(child: Text(l.modelPresetEmpty)),
                      ),
                  ],
                ),
                children: [
                  for (var i = 0; i < custom.length; i++)
                    _PresetReorderListener(
                      key: ValueKey(custom[i].id),
                      index: i,
                      desktop: desktop,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _PresetTile(
                          key: ValueKey('prompt-preset-card-${custom[i].id}'),
                          preset: custom[i],
                          active: activeId == custom[i].id,
                          bindings: [
                            for (final m in memory.entries)
                              if (m.value.activeId == custom[i].id)
                                settings
                                    ? presetModelLabels[m.key] ?? m.key
                                    : '${presetModelLabels[m.key] ?? m.key} ${m.key == model && activeId == custom[i].id ? l.modelPresetEnabled : l.modelPresetBound}',
                          ],
                          onTap: () => select(custom[i].id),
                          onEdit: () => _edit(context, ref, preset: custom[i]),
                          onDelete: () => _delete(context, ref, custom[i]),
                        ),
                      ),
                    ),
                ],
              );
              final footer = ColoredBox(
                color: settings ? scheme.surface : scheme.surfaceContainerLow,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: margin,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Tooltip(
                          message: '$shortModel · $saved',
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$shortModel · ${l.savedLabel} · $saved',
                                maxLines: wide ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.texts.labelMedium,
                              ),
                              if (slot.activeId != activeId)
                                Text(
                                  '${l.modelPresetTemporary} · $temporary',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.texts.labelSmall,
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (wide)
                        OutlinedButton(
                          key: const ValueKey('preset-reset'),
                          onPressed:
                              slot.activeId == 'none' && activeId == 'none'
                              ? null
                              : () => select('none'),
                          child: Text(l.modelPresetReset(shortModel)),
                        )
                      else
                        IconButton(
                          key: const ValueKey('preset-reset'),
                          tooltip: l.modelPresetReset(shortModel),
                          onPressed:
                              slot.activeId == 'none' && activeId == 'none'
                              ? null
                              : () => select('none'),
                          icon: const Icon(Icons.block),
                        ),
                      if (canClose) ...[
                        const SizedBox(width: 6),
                        FilledButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(l.done),
                        ),
                      ],
                    ],
                  ),
                ),
              );
              return Column(
                children: [
                  if (!settings) ...[
                    header,
                    const Divider(height: 1),
                    tabs,
                    const Divider(height: 1),
                  ],
                  Expanded(
                    child: library.value == null
                        ? const Center(child: CircularProgressIndicator())
                        : list,
                  ),
                  const Divider(height: 1),
                  footer,
                ],
              );
            },
          ),
        ),
      ),
    );
    return desktop
        ? ImageDropRegion.files(
            label: l.desktopImportPresetsJSON,
            enabled: library.value != null && !_importing,
            onFiles: _importFiles,
            child: page,
          )
        : page;
  }
}

/// 和 Flutter 的排序监听器使用同一手势竞技场:移动才拾起,松手不再触发点击。
/// 按输入设备选择识别器,Windows 触屏也不会失去正常的列表滑动。
class _PresetReorderListener extends StatelessWidget {
  const _PresetReorderListener({
    super.key,
    required this.index,
    required this.desktop,
    required this.child,
  });

  final int index;
  final bool desktop;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      if (event.buttons != kPrimaryButton) return;
      final MultiDragGestureRecognizer recognizer =
          desktop && event.kind == PointerDeviceKind.mouse
          ? ImmediateMultiDragGestureRecognizer(debugOwner: this)
          : DelayedMultiDragGestureRecognizer(debugOwner: this);
      recognizer.gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
      SliverReorderableList.of(context).startItemDragReorder(
        index: index,
        event: event,
        recognizer: recognizer,
      );
    },
    child: child,
  );
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    super.key,
    required this.preset,
    required this.active,
    required this.onTap,
    required this.onEdit,
    this.onDelete,
    this.bindings = const [],
  });

  final PromptPreset preset;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback? onDelete;
  final List<String> bindings;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final l = context.l10n;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              presetDisplayName(context.l10n, preset),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodyMedium!.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            _PresetBadge(
              preset.suffixPositive ? l.positiveSuffix : l.positivePrefix,
            ),
            for (final binding in bindings)
              _PresetBadge(binding, highlight: true),
          ],
        ),
        const SizedBox(height: 3),
        if (preset.positive.isEmpty && preset.negative.isEmpty)
          Text(
            l10nNow.noPrefix,
            style: context.texts.labelSmall!.copyWith(color: scheme.outline),
          )
        else ...[
          if (preset.positive.isNotEmpty)
            Text(
              '+ ${preset.positive}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.labelSmall!.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          if (preset.negative.isNotEmpty)
            Text(
              '- ${preset.negative}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.labelSmall!.copyWith(color: scheme.outline),
            ),
        ],
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: ValueKey('prompt-preset-edit-${preset.id}'),
          tooltip: preset.isDefault ? l.view : l.edit,
          visualDensity: VisualDensity.compact,
          onPressed: onEdit,
          icon: Icon(
            preset.isDefault ? Icons.visibility_outlined : Icons.edit_outlined,
            size: 19,
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (onDelete != null)
          IconButton(
            key: ValueKey('prompt-preset-delete-${preset.id}'),
            tooltip: l10nNow.delete,
            visualDensity: VisualDensity.compact,
            onPressed: onDelete,
            icon: Icon(
              Icons.delete_outline,
              size: 19,
              color: scheme.error.withValues(alpha: .85),
            ),
          ),
      ],
    );
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: active
            ? BorderSide(color: scheme.primary, width: 1.4)
            : BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 340;
              final content = Row(
                children: [
                  Icon(
                    active
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    size: 20,
                    color: active ? scheme.primary : scheme.outline,
                  ),
                  const SizedBox(width: 11),
                  Expanded(child: details),
                  if (!narrow) ...[const SizedBox(width: 4), actions],
                ],
              );
              return narrow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        content,
                        Align(alignment: Alignment.centerRight, child: actions),
                      ],
                    )
                  : content;
            },
          ),
        ),
      ),
    );
  }
}

/// 新建 / 编辑 / 只读查看(默认预设)三合一 sheet。
/// controller 归 State 管(pop future 在退场动画时 resolve,外部 dispose 会崩)。
class _PresetEditSheet extends StatefulWidget {
  const _PresetEditSheet({this.preset, this.compact = false});

  final PromptPreset? preset;
  final bool compact;

  @override
  State<_PresetEditSheet> createState() => _PresetEditSheetState();
}

class _PresetEditSheetState extends State<_PresetEditSheet> {
  late final TextEditingController nameCtl = TextEditingController(
    text: switch (widget.preset) {
      final p? => presetDisplayName(context.l10n, p),
      null => '',
    },
  );
  late final TextEditingController posCtl = TextEditingController(
    text: widget.preset?.positive ?? '',
  );
  late final TextEditingController negCtl = TextEditingController(
    text: widget.preset?.negative ?? '',
  );

  /// 正向拼在末尾。存量自定义预设没这个键 → false(前缀),与改动前一致。
  late bool _suffix = widget.preset?.suffixPositive ?? false;

  bool get _readOnly => widget.preset?.isDefault ?? false;

  @override
  void dispose() {
    nameCtl.dispose();
    posCtl.dispose();
    negCtl.dispose();
    super.dispose();
  }

  /// 正向拼在提示词开头还是末尾。
  ///
  /// 官方从 V4 起把质量词放末尾,内置档已照此;自定义档由用户自己定 ——
  /// 有人的档是画风串而不是质量词,那种放开头才对。
  Widget _placementRow(ColorScheme scheme) {
    Widget seg(String label, bool sel, VoidCallback onTap) => Expanded(
      child: InkWell(
        onTap: _readOnly ? null : onTap,
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: Motion.fast,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: sel ? scheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: context.texts.labelMedium!.copyWith(
              fontWeight: FontWeight.w700,
              color: _readOnly
                  ? scheme.onSurfaceVariant.withValues(alpha: .5)
                  : sel
                  ? scheme.onPrimary
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
    return Row(
      children: [
        Expanded(
          child: Text(
            context.l10n.placement,
            style: context.texts.labelMedium!.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        SizedBox(
          width: 152,
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                seg(
                  context.l10n.placementStart,
                  !_suffix,
                  () => setState(() => _suffix = false),
                ),
                seg(
                  context.l10n.placementEnd,
                  _suffix,
                  () => setState(() => _suffix = true),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _field(
    String label,
    TextEditingController ctl, {
    bool multiline = false,
  }) {
    final scheme = context.scheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: context.texts.labelMedium!.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: ctl,
          readOnly: _readOnly,
          minLines: multiline ? 2 : 1,
          maxLines: multiline ? 6 : 1,
          style: multiline ? mono(context, size: 13) : null,
          decoration: InputDecoration(
            isDense: true,
            hintText: multiline
                ? context.l10n.emptyHint
                : context.l10n.presetName,
            border: const OutlineInputBorder(),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final title = _readOnly
        ? context.l10n.viewPreset
        : widget.preset == null || widget.preset!.id.isEmpty
        ? context.l10n.newPreset
        : context.l10n.editPreset;
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: widget.compact ? 20 : 0,
          bottom:
              (widget.compact ? 0 : MediaQuery.viewInsetsOf(context).bottom) +
              20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: context.texts.titleMedium!.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_readOnly) ...[
              const SizedBox(height: 4),
              Text(
                l10nNow.defaultPresetReadOnly,
                style: context.texts.labelSmall!.copyWith(
                  color: scheme.outline,
                ),
              ),
            ],
            const SizedBox(height: 14),
            _field(context.l10n.name, nameCtl),
            const SizedBox(height: 12),
            _field(
              _suffix
                  ? context.l10n.positiveSuffix
                  : context.l10n.positivePrefix,
              posCtl,
              multiline: true,
            ),
            const SizedBox(height: 8),
            _placementRow(scheme),
            const SizedBox(height: 12),
            // 负向没有这个选择:官方一律前缀,我们也从没变过
            _field(context.l10n.negativePrefix, negCtl, multiline: true),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    _readOnly ? context.l10n.close : context.l10n.cancel,
                  ),
                ),
                if (!_readOnly) ...[
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final name = nameCtl.text.trim();
                      Navigator.pop(context, (
                        name: name.isEmpty ? '未命名' : name,
                        positive: posCtl.text.trim(),
                        negative: negCtl.text.trim(),
                        suffix: _suffix,
                      ));
                    },
                    child: Text(l10nNow.save),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
