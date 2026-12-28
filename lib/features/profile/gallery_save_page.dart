import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/desktop.dart';
import '../../core/store/ui_prefs.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_settings.dart';
import '../../core/ui/settings_scaffold.dart';
import '../../l10n/l10n.dart';
import '../assistant/widgets/desktop_settings_dropdown.dart';
import '../gallery/save_settings.dart';
import '../gallery/temporary_gallery_state.dart';
import '../tools/metadata_tool_link.dart';
import 'widgets/settings_anchor.dart';
import 'widgets/settings_ui.dart';

class GallerySavePage extends ConsumerWidget {
  const GallerySavePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final ts = ref.watch(themeSettingsProvider);
    final notifier = ref.read(themeSettingsProvider.notifier);
    final galleryOptions = ref.watch(temporaryOptionsProvider);
    final gallerySettings = ref.read(temporaryOptionsProvider.notifier);
    return SettingsScaffold(
      appBar: AppBar(title: Text(l.profileGallerySave)),
      body: SettingsList(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
          const SettingsPageHeader(),
          const GalleryExportSettings(),
          const SizedBox(height: 16),
          SettingsLabel(l.profileGalleryTemporary),
          SettingsCard(
            children: [
              SettingAnchor(
                SettingId.collectSaved,
                child: SettingsSwitchRow(
                  key: const ValueKey('appearance-saved-gallery'),
                  icon: Icons.collections_bookmark_outlined,
                  title: context.l10n.temporaryCollectSaved,
                  subtitle: context.l10n.temporaryCollectHint,
                  value: galleryOptions.collectSaved,
                  onChanged: (v) => gallerySettings.update(collectSaved: v),
                ),
              ),
              SettingAnchor(
                SettingId.tempNewCanvas,
                child: SettingsSwitchRow(
                  key: const ValueKey('appearance-new-canvas-temporary'),
                  icon: Icons.tab_outlined,
                  title: context.l10n.temporaryNewCanvas,
                  subtitle: context.l10n.temporaryNewCanvasHint,
                  value: galleryOptions.temporaryForNewCanvases,
                  onChanged: (v) =>
                      gallerySettings.update(temporaryForNewCanvases: v),
                ),
              ),
              SettingAnchor(
                SettingId.tempExitPolicy,
                child: _GalleryOptionRow<bool>(
                  icon: Icons.hourglass_empty,
                  title: context.l10n.temporaryExitPolicy,
                  subtitle: context.l10n.temporaryPolicyHint,
                  options: {
                    false: context.l10n.temporaryClearAll,
                    true: context.l10n.temporaryKeepLatest,
                  },
                  selected: galleryOptions.keepRecent > 0,
                  onSelect: (keep) => gallerySettings.update(
                    keepRecent: keep ? galleryOptions.lastKeepCount : 0,
                  ),
                  detail: galleryOptions.keepRecent == 0
                      ? null
                      : _GalleryCountEditor(
                          key: const ValueKey('temporary-keep-count'),
                          label: context.l10n.temporaryKeepCount,
                          presets: const [10, 20, 50],
                          value: galleryOptions.keepRecent,
                          step: 5,
                          onChanged: (n) =>
                              gallerySettings.update(keepRecent: n),
                        ),
                ),
              ),
              SettingAnchor(
                SettingId.tempExitAction,
                child: _GalleryOptionRow<TemporaryExitAction>(
                  icon: Icons.exit_to_app,
                  title: context.l10n.temporaryConfirmExit,
                  subtitle: switch (galleryOptions.exitAction) {
                    TemporaryExitAction.ask =>
                      context.l10n.temporaryConfirmHint,
                    TemporaryExitAction.clean =>
                      context.l10n.temporaryDirectHint,
                    TemporaryExitAction.zipThenClean =>
                      context.l10n.temporaryArchiveHint,
                  },
                  options: {
                    TemporaryExitAction.ask: context.l10n.temporaryAsk,
                    TemporaryExitAction.clean:
                        context.l10n.temporaryDirectClean,
                    TemporaryExitAction.zipThenClean:
                        context.l10n.temporaryArchiveThenClean,
                  },
                  selected: galleryOptions.exitAction,
                  onSelect: (v) => gallerySettings.update(exitAction: v),
                ),
              ),
              SettingAnchor(
                SettingId.tempInitHistory,
                child: _GalleryOptionRow<bool>(
                  key: const ValueKey('gallery-initial-history'),
                  icon: Icons.history,
                  title: context.l10n.temporaryHistoryCount,
                  subtitle: galleryOptions.initialHistory == 0
                      ? context.l10n.temporaryHistoryHint
                      : context.l10n.temporaryLimitedHistory(
                          galleryOptions.initialHistory,
                        ),
                  options: {
                    false: context.l10n.all,
                    true: context.l10n.sizeCustom,
                  },
                  selected: galleryOptions.initialHistory > 0,
                  onSelect: (limit) => gallerySettings.update(
                    initialHistory: limit ? galleryOptions.lastHistoryCount : 0,
                  ),
                  detail: galleryOptions.initialHistory == 0
                      ? null
                      : _GalleryCountEditor(
                          key: const ValueKey('temporary-history-count'),
                          label: context.l10n.temporaryInitialCountLabel,
                          presets: const [20, 50, 100],
                          value: galleryOptions.initialHistory,
                          step: 10,
                          onChanged: (n) =>
                              gallerySettings.update(initialHistory: n),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsLabel(l.profileGalleryLayout),
          SettingsCard(
            children: [
              SettingAnchor(
                SettingId.galleryGroupLayout,
                child: _GalleryOptionRow<bool>(
                  key: const ValueKey('appearance-gallery-group-layout'),
                  icon: Icons.view_sidebar_outlined,
                  title: context.l10n.albumGroupLayout,
                  subtitle: context.l10n.albumGroupLayoutHint,
                  options: {
                    false: context.l10n.categoryHorizontalScroll,
                    true: context.l10n.albumGroupSidebar,
                  },
                  selected: ts.galleryGroupSidebar,
                  onSelect: (sidebar) => notifier.patch(
                    (s) => s.copyWith(galleryGroupSidebar: sidebar),
                  ),
                ),
              ),
              SettingAnchor(
                SettingId.galleryDragFeel,
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    final choices = SegmentedButton<GalleryDragFeel>(
                      key: const ValueKey('gallery-drag-feel'),
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: GalleryDragFeel.crisp,
                          label: Text(context.l10n.galleryDragCrisp),
                        ),
                        ButtonSegment(
                          value: GalleryDragFeel.smooth,
                          label: Text(context.l10n.galleryDragSmooth),
                        ),
                        ButtonSegment(
                          value: GalleryDragFeel.bouncy,
                          label: Text(context.l10n.galleryDragBouncy),
                        ),
                      ],
                      selected: {ts.galleryDragFeel},
                      onSelectionChanged: (v) => notifier.patch(
                        (s) => s.copyWith(galleryDragFeel: v.single),
                      ),
                    );
                    return SettingsControlRow(
                      icon: Icons.open_with,
                      title: context.l10n.galleryDragFeel,
                      subtitle: context.l10n.galleryDragFeelHint,
                      control: choices,
                      controlBelow:
                          bounds.maxWidth <
                          440 * MediaQuery.textScalerOf(context).scale(14) / 14,
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 图库的默认保存方式(与长按保存的保存面板共用同一份设置)。
class GalleryExportSettings extends ConsumerWidget {
  const GalleryExportSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(saveSettingsProvider).value ?? const SaveSettings();
    void patch(SaveSettings Function(SaveSettings) change) =>
        ref.read(saveSettingsProvider.notifier).patch(change);

    final desktop = ref.watch(desktopModeProvider);
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(desktop ? l.profileGalleryExport : l.galleryDefaultSave),
        SettingsCard(
          children: [
            if (desktop) ...[
              SettingAnchor(
                SettingId.saveFormat,
                child: _GalleryOptionRow<SaveFormat>(
                  icon: Icons.save_outlined,
                  title: l.profileSaveFormat,
                  subtitle: l.desktopSavingCopyingAndDraggingImagesToOtherApps,
                  options: {
                    SaveFormat.png: l.pngLossless,
                    SaveFormat.jpg: l.jpgLossy,
                    SaveFormat.webp: 'WebP',
                  },
                  selected: s.format,
                  onSelect: (v) => patch((x) => x.copyWith(format: v)),
                ),
              ),
              SettingAnchor(
                SettingId.saveMeta,
                child: _GalleryOptionRow<SaveMeta>(
                  icon: Icons.description_outlined,
                  title: l.profileSaveMetadata,
                  subtitle: s.format == SaveFormat.jpg
                      ? l.guideJpgHint
                      : l.profileSaveMetadataHint,
                  options: {
                    SaveMeta.original: l.rawMetadata,
                    SaveMeta.clean: l.clearMeta,
                    SaveMeta.custom: l.sizeCustom,
                  },
                  selected: s.meta,
                  onSelect: s.format == SaveFormat.jpg
                      ? null
                      : (v) => patch((x) => x.copyWith(meta: v)),
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<SaveFormat>(
                      expandedInsets: EdgeInsets.zero,
                      segments: [
                        ButtonSegment(
                          value: SaveFormat.png,
                          label: Text(context.l10n.pngLossless),
                        ),
                        ButtonSegment(
                          value: SaveFormat.jpg,
                          label: Text(context.l10n.jpgLossy),
                        ),
                        const ButtonSegment(
                          value: SaveFormat.webp,
                          label: Text('WebP'),
                        ),
                      ],
                      selected: {s.format},
                      onSelectionChanged: (v) =>
                          patch((x) => x.copyWith(format: v.first)),
                      showSelectedIcon: false,
                    ),
                    if (s.format != SaveFormat.jpg) ...[
                      const SizedBox(height: 8),
                      SegmentedButton<SaveMeta>(
                        segments: [
                          ButtonSegment(
                            value: SaveMeta.original,
                            label: Text(context.l10n.rawMetadata),
                          ),
                          ButtonSegment(
                            value: SaveMeta.clean,
                            label: Text(context.l10n.clearMeta),
                          ),
                          ButtonSegment(
                            value: SaveMeta.custom,
                            label: Text(context.l10n.sizeCustom),
                          ),
                        ],
                        expandedInsets: EdgeInsets.zero,
                        selected: {s.meta},
                        onSelectionChanged: (v) =>
                            patch((x) => x.copyWith(meta: v.first)),
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      l10nNow.desktopSavingCopyingAndDraggingImagesToOtherApps,
                      style: context.texts.bodySmall,
                    ),
                  ],
                ),
              ),
            if (s.format == SaveFormat.jpg)
              SettingAnchor(
                SettingId.compressQuality,
                child: SettingsValueRow(
                  label: context.l10n.compressQuality,
                  value: '${(s.quality * 100).round()}',
                  dialogTitle: context.l10n.compressQualityDialog,
                  unit: '',
                  current: (s.quality * 100).round(),
                  min: 10,
                  max: 100,
                  onChanged: (v) => patch((x) => x.copyWith(quality: v / 100)),
                ),
              ),
            if (s.format != SaveFormat.jpg && s.meta == SaveMeta.custom)
              if (desktop)
                const SettingsRowTextTheme(child: MetadataToolLink())
              else
                _PromptRow(
                  prompt: s.customPrompt,
                  onChanged: (v) => patch((x) => x.copyWith(customPrompt: v)),
                ),

            if (desktop)
              const SettingAnchor(
                SettingId.trashDays,
                child: _TrashRetention(),
              ),
          ],
        ),
        if (!desktop) ...[
          const SizedBox(height: 16),
          const SettingsCard(children: [_TrashRetention()]),
        ],
      ],
    );
  }
}

/// 自定义提示词行:点按弹多行输入。
class _PromptRow extends StatelessWidget {
  const _PromptRow({required this.prompt, required this.onChanged});

  final String prompt;
  final ValueChanged<String> onChanged;

  Future<void> _edit(BuildContext context) async {
    final ctl = TextEditingController(text: prompt);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.l10n.customPrompt),
        content: TextField(
          controller: ctl,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
          decoration: InputDecoration(hintText: context.l10n.customPromptHint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctl.text),
            child: Text(context.l10n.ok),
          ),
        ],
      ),
    );
    if (result != null) onChanged(result.trim());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final excerpt = prompt.trim().replaceAll('\n', ' ');
    return InkWell(
      onTap: () => _edit(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Text(
              context.l10n.customPrompt,
              style: context.texts.bodyMedium!.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                excerpt.isEmpty ? context.l10n.notSet : excerpt,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.bodySmall!.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 5),
            Icon(Icons.edit_outlined, size: 15, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

class _TrashRetention extends ConsumerWidget {
  const _TrashRetention();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final days = ref.watch(
      uiPrefsProvider.select((p) => p.galleryTrashKeepDays),
    );
    final picker = DesktopSettingsDropdown<int>(
      id: 'gallery-trash-retention',
      preferAbove: true,
      label: l.trashRetention,
      value: days,
      options: const [1, 3, 7, 14, 30, 60, 90, 180, 365, 0],
      labelOf: (n) => n == 0 ? l.neverAutoClean : l.daysN(n),
      onChanged: (n) => ref
          .read(uiPrefsProvider.notifier)
          .patch((p) => p.copyWith(galleryTrashKeepDays: n)),
    );
    final text = Row(
      children: [
        const Icon(Icons.delete_outline_rounded, size: 22),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l.trashRetention,
                style: SettingsRowTextTheme.titleStyle(context),
              ),
              Text(
                l.trashRetentionHint,
                style: SettingsRowTextTheme.subtitleStyle(context),
              ),
            ],
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final button = SizedBox(width: 176, child: picker);
          if (constraints.maxWidth < 380) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [text, const SizedBox(height: 8), button],
            );
          }
          return Row(
            children: [
              Expanded(child: text),
              const SizedBox(width: 12),
              button,
            ],
          );
        },
      ),
    );
  }
}

class _GalleryOptionRow<T extends Object> extends StatelessWidget {
  const _GalleryOptionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.options,
    required this.selected,
    required this.onSelect,
    this.detail,
  });
  final IconData icon;
  final String title, subtitle;
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T>? onSelect;
  final Widget? detail;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final below =
          bounds.maxWidth < 620 * MediaQuery.textScalerOf(context).scale(1);
      final segments = SegmentedButton<T>(
        showSelectedIcon: false,
        segments: [
          for (final option in options.entries)
            ButtonSegment(value: option.key, label: Text(option.value)),
        ],
        selected: {selected},
        onSelectionChanged: onSelect == null
            ? null
            : (v) => onSelect!(v.single),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsControlRow(
            icon: icon,
            title: title,
            subtitle: subtitle,
            controlBelow: below,
            control: below
                ? Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: segments,
                  )
                : segments,
          ),
          if (detail != null)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(48, 0, 8, 10),
              child: detail,
            ),
        ],
      );
    },
  );
}

class _GalleryCountEditor extends StatefulWidget {
  const _GalleryCountEditor({
    super.key,
    required this.label,
    required this.presets,
    required this.value,
    required this.step,
    required this.onChanged,
  });
  final String label;
  final List<int> presets;
  final int value, step;
  final ValueChanged<int> onChanged;

  @override
  State<_GalleryCountEditor> createState() => _GalleryCountEditorState();
}

class _GalleryCountEditorState extends State<_GalleryCountEditor> {
  late final _number = TextEditingController(text: widget.value.toString());
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_finishEditing);
  }

  void _finishEditing() {
    if (!_focus.hasFocus && _number.text != widget.value.toString()) {
      _number.text = widget.value.toString();
    }
  }

  @override
  void didUpdateWidget(covariant _GalleryCountEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value &&
        int.tryParse(_number.text) != widget.value) {
      _number.text = widget.value.toString();
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_finishEditing);
    _focus.dispose();
    _number.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: scheme.outlineVariant),
    );
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size(34, 30),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      side: BorderSide(color: scheme.outlineVariant),
      backgroundColor: scheme.surfaceContainerLow,
    );
    final choices = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.end,
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final n in widget.presets)
          Semantics(
            selected: widget.value == n,
            child: OutlinedButton(
              style: widget.value == n
                  ? style.copyWith(
                      backgroundColor: WidgetStatePropertyAll(
                        scheme.secondaryContainer,
                      ),
                    )
                  : style,
              onPressed: () => widget.onChanged(n),
              child: Text('$n'),
            ),
          ),
        Material(
          color: scheme.surfaceContainerLow,
          shape: shape,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '−${context.l10n.temporaryCount(widget.step)}',
                icon: const Icon(Icons.remove, size: 16),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 26,
                  height: 30,
                ),
                onPressed: widget.value <= 1
                    ? null
                    : () => widget.onChanged(
                        (widget.value - widget.step).clamp(1, widget.value),
                      ),
              ),
              SizedBox(
                width:
                    (widget.value.toString().length.clamp(3, 10) * 9.0 + 6) *
                    MediaQuery.textScalerOf(context).scale(1),
                child: TextField(
                  controller: _number,
                  focusNode: _focus,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    hintText: widget.label,
                  ),
                  style: context.texts.labelLarge,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (v) {
                    final n = int.tryParse(v);
                    if (n != null && n > 0 && n != widget.value) {
                      widget.onChanged(n);
                    }
                  },
                  onTapOutside: (_) => _focus.unfocus(),
                  onSubmitted: (_) => _focus.unfocus(),
                ),
              ),
              Text(context.l10n.unitImages, style: context.texts.labelSmall),
              IconButton(
                tooltip: '+${context.l10n.temporaryCount(widget.step)}',
                icon: const Icon(Icons.add, size: 16),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 26,
                  height: 30,
                ),
                onPressed: () => widget.onChanged(widget.value + widget.step),
              ),
            ],
          ),
        ),
      ],
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: Color.alphaBlend(
          scheme.primary.withValues(alpha: .035),
          scheme.surfaceContainerLow,
        ),
        shape: shape.copyWith(
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 10,
          overflowSpacing: 6,
          children: [
            Text(widget.label, style: context.texts.bodySmall),
            choices,
          ],
        ),
      ),
    );
  }
}
