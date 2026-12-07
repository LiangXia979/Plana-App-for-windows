import '../../core/ui/theme_swatches.dart';
import '../../core/ui/settings_scaffold.dart';
import '../../l10n/l10n.dart';
import '../../core/auth/extended_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/store/storage_settings.dart';
import '../gallery/desktop_image_save.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/platform/desktop.dart';
import '../../core/theme/theme_settings.dart';
import 'widgets/settings_ui.dart';
import '../inspiration/inspiration_page.dart';
import '../inspiration/external/oc_sources.dart';
import '../gallery/temporary_gallery_state.dart';

class AppearancePage extends ConsumerWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ts = ref.watch(themeSettingsProvider);
    final desktop = ref.watch(desktopModeProvider);
    final extended = ref.watch(extendedAccessProvider);
    final hasExternalLibraries =
        desktop && ref.watch(ocSourcesProvider).value?.isNotEmpty == true;
    final notifier = ref.read(themeSettingsProvider.notifier);
    final galleryOptions = ref.watch(temporaryOptionsProvider);
    final gallerySettings = ref.read(temporaryOptionsProvider.notifier);
    return SettingsScaffold(
      appBar: AppBar(
        title: Text(
          desktop
              ? context.l10n.desktopAppearanceAndExperience
              : context.l10n.appearanceHaptics,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
          const SettingsPageHeader(),
          SettingsCard(
            children: [
              _LanguageRow(
                value: ts.language,
                onChanged: (value) =>
                    notifier.patch((x) => x.copyWith(language: value)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsLabel(context.l10n.themeMode),
          SettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ThemeMode>(
                    segments: [
                      ButtonSegment(
                        value: ThemeMode.system,
                        label: Text(context.l10n.followSystem),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text(context.l10n.themeLight),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        label: Text(context.l10n.themeDark),
                      ),
                    ],
                    selected: {ts.mode},
                    onSelectionChanged: (s) =>
                        notifier.patch((x) => x.copyWith(mode: s.first)),
                    showSelectedIcon: false,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsLabel(context.l10n.themeColor),
          const SettingsCard(
            children: [
              Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: ThemeSwatches()),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (desktop) ...[
            SettingsLabel(context.l10n.globalTextSize),
            SettingsCard(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${(ts.textScale * 100).round()}%',
                            key: const ValueKey('appearance-text-scale-value'),
                            style: context.texts.titleLarge,
                          ),
                          TextButton(
                            key: const ValueKey('appearance-text-scale-reset'),
                            onPressed: ts.textScale == 1
                                ? null
                                : () => notifier.patch(
                                    (x) => x.copyWith(textScale: 1),
                                  ),
                            child: Text(context.l10n.resetSettings),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        context
                            .l10n
                            .desktopAdjustTextSizeThroughoutTheAppTheDefault,
                        style: context.texts.bodySmall!.copyWith(
                          color: context.scheme.onSurfaceVariant,
                        ),
                      ),
                      Slider(
                        key: const ValueKey('appearance-text-scale'),
                        value: ts.textScale,
                        min: kMinAppTextScale,
                        max: kMaxAppTextScale,
                        divisions: 12,
                        label: '${(ts.textScale * 100).round()}%',
                        semanticFormatterCallback: (value) =>
                            '${(value * 100).round()}%',
                        onChanged: (value) =>
                            notifier.patch((x) => x.copyWith(textScale: value)),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('80%', style: context.texts.bodySmall),
                          Text('140%', style: context.texts.bodySmall),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SettingsLabel(context.l10n.pageAlignUi),
            SettingsCard(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        context
                            .l10n
                            .desktopSetTheHorizontalAlignmentOfTheProfileContent,
                        style: context.texts.bodySmall!.copyWith(
                          color: context.scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SegmentedButton<PageAlignment>(
                        segments: [
                          ButtonSegment(
                            value: PageAlignment.center,
                            label: Text(context.l10n.desktopCenter),
                            icon: Icon(Icons.align_horizontal_center),
                          ),
                          ButtonSegment(
                            value: PageAlignment.left,
                            label: Text(context.l10n.desktopLeft),
                            icon: Icon(Icons.align_horizontal_left),
                          ),
                        ],
                        selected: {ts.pageAlignment},
                        onSelectionChanged: (s) => notifier.patch(
                          (x) => x.copyWith(pageAlignment: s.first),
                        ),
                        showSelectedIcon: false,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          SettingsLabel(
            desktop ? context.l10n.navBarUi : context.l10n.bottomNav,
          ),
          SettingsCard(
            children: [
              _SwitchRow(
                icon: Icons.auto_awesome,
                title: context.l10n.showAssistant,
                subtitle: desktop
                    ? context.l10n.hideAiTopHint
                    : context.l10n.showAssistantSub,
                value: ts.showAssistant,
                onChanged: (v) =>
                    notifier.patch((x) => x.copyWith(showAssistant: v)),
              ),
              if (desktop)
                _SwitchRow(
                  icon: Icons.handyman_outlined,
                  title: context.l10n.desktopShowToolbox,
                  subtitle:
                      context.l10n.desktopShowToolboxInTheTopNavigationOrAccess,
                  value: ts.showTools,
                  onChanged: (v) =>
                      notifier.patch((x) => x.copyWith(showTools: v)),
                ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsLabel(context.l10n.createPage),
          SettingsCard(
            children: [
              _SwitchRow(
                key: const ValueKey('appearance-collapse-prompts'),
                icon: Icons.view_agenda_outlined,
                title: desktop
                    ? context.l10n.collapsePromptOption
                    : context.l10n.compactCharCards,
                subtitle: desktop
                    ? context.l10n.collapsePromptOptionHint
                    : context.l10n.compactRolesHint,
                value: desktop
                    ? ts.collapsiblePromptCards
                    : ts.compactCharCards,
                onChanged: (v) => notifier.patch(
                  (x) => desktop
                      ? x.copyWith(collapsiblePromptCards: v)
                      : x.copyWith(compactCharCards: v),
                ),
              ),
              if (desktop)
                _SwitchRow(
                  key: const ValueKey('appearance-compact-size-presets'),
                  icon: Icons.view_column_outlined,
                  title: context.l10n.compactSizePresets,
                  subtitle: context.l10n.compactSizePresetsHint,
                  value: ts.compactSizePresets,
                  onChanged: (v) => notifier.patch(
                    (settings) => settings.copyWith(compactSizePresets: v),
                  ),
                ),
              if (desktop)
                _SwitchRow(
                  key: const ValueKey('appearance-quick-inspiration'),
                  icon: Icons.grid_view,
                  title: context.l10n.quickInspirationButton,
                  subtitle: context.l10n.quickInspirationButtonHint,
                  value: ts.showQuickInspiration,
                  onChanged: (enabled) => notifier.patch(
                    (settings) =>
                        settings.copyWith(showQuickInspiration: enabled),
                  ),
                ),
              _SwitchRow(
                key: const ValueKey('appearance-fold-library-imports'),
                icon: Icons.library_add_outlined,
                title: context.l10n.foldLibraryImports,
                subtitle: context.l10n.foldLibraryImportsHint,
                value: ts.foldLibraryImports,
                onChanged: (enabled) => notifier.patch(
                  (settings) => settings.copyWith(foldLibraryImports: enabled),
                ),
              ),
              if (desktop)
                _SwitchRow(
                  key: const ValueKey('appearance-fold-after-inspiration-save'),
                  icon: Icons.view_module_outlined,
                  title: context.l10n.foldAfterInspirationSave,
                  subtitle: context.l10n.foldAfterInspirationSaveHint,
                  value: ts.foldAfterInspirationSave,
                  onChanged: (enabled) => notifier.patch(
                    (settings) =>
                        settings.copyWith(foldAfterInspirationSave: enabled),
                  ),
                ),
              if (desktop)
                for (final (key, title, hint, value, setValue) in [
                  (
                    'appearance-block-editor-placement',
                    context.l10n.blockEditorPlacement,
                    context.l10n.blockEditorPlacementHint,
                    ts.blockEditorFixedToSide,
                    (bool v) => notifier.patch(
                      (s) => s.copyWith(blockEditorFixedToSide: v),
                    ),
                  ),
                  (
                    'appearance-completion-placement',
                    context.l10n.completionPlacement,
                    context.l10n.completionPlacementHint,
                    ts.completionFixedToSide,
                    (bool v) => notifier.patch(
                      (s) => s.copyWith(completionFixedToSide: v),
                    ),
                  ),
                  (
                    'appearance-studio-completion-placement',
                    context.l10n.studioCompletionPlacement,
                    context.l10n.studioCompletionPlacementHint,
                    ts.studioCompletionFixedToSide,
                    (bool v) => notifier.patch(
                      (s) => s.copyWith(studioCompletionFixedToSide: v),
                    ),
                  ),
                ])
                  LayoutBuilder(
                    builder: (context, bounds) => _AppearanceRow(
                      icon: Icons.view_sidebar_outlined,
                      title: title,
                      subtitle: hint,
                      controlBelow:
                          bounds.maxWidth <
                          440 * MediaQuery.textScalerOf(context).scale(14) / 14,
                      control: SegmentedButton<bool>(
                        key: ValueKey(key),
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: false,
                            label: Text(context.l10n.completionFollow),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text(context.l10n.completionSide),
                          ),
                        ],
                        selected: {value},
                        onSelectionChanged: (v) => setValue(v.single),
                      ),
                    ),
                  ),
            ],
          ),
          if (desktop) ...[
            const SizedBox(height: 16),
            SettingsLabel(context.l10n.gallery),
            SettingsCard(
              children: [
                _SwitchRow(
                  key: const ValueKey('gallery-auto-save'),
                  icon: Icons.add_photo_alternate_outlined,
                  title: context.l10n.autoSaveToWorksFolder,
                  subtitle: context.l10n.autoSaveToWorksFolderHint,
                  value: ref.watch(desktopAutoSaveProvider),
                  onChanged: ref
                      .read(desktopAutoSaveProvider.notifier)
                      .setEnabled,
                ),
                const _HistoryLimitRow(),
                _SwitchRow(
                  key: const ValueKey('appearance-saved-gallery'),
                  icon: Icons.collections_bookmark_outlined,
                  title: context.l10n.temporaryCollectSaved,
                  subtitle: context.l10n.temporaryCollectHint,
                  value: galleryOptions.collectSaved,
                  onChanged: (v) => gallerySettings.update(collectSaved: v),
                ),
                _SwitchRow(
                  key: const ValueKey('appearance-new-canvas-temporary'),
                  icon: Icons.tab_outlined,
                  title: context.l10n.temporaryNewCanvas,
                  subtitle: context.l10n.temporaryNewCanvasHint,
                  value: galleryOptions.temporaryForNewCanvases,
                  onChanged: (v) =>
                      gallerySettings.update(temporaryForNewCanvases: v),
                ),
                _GalleryOptionRow<bool>(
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
                _GalleryOptionRow<TemporaryExitAction>(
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
                _GalleryOptionRow<bool>(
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
                LayoutBuilder(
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
                    return _AppearanceRow(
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
              ],
            ),
            const SizedBox(height: 16),
            SettingsLabel(context.l10n.tabInspiration),
            SettingsCard(
              children: [
                _SwitchRow(
                  key: const ValueKey('appearance-codex-hover-preview'),
                  icon: Icons.photo_outlined,
                  title: context.l10n.desktopCodexHoverPreview,
                  subtitle: context.l10n.desktopCodexImageHoverHint,
                  value: ts.codexHoverPreview,
                  onChanged: (value) => notifier.patch(
                    (settings) => settings.copyWith(codexHoverPreview: value),
                  ),
                ),
                LayoutBuilder(
                  builder: (context, bounds) => _AppearanceRow(
                    icon: Icons.view_stream_outlined,
                    title: context.l10n.inspirationCategoryBar,
                    subtitle: context.l10n.inspirationCategoryBarHint,
                    controlBelow:
                        bounds.maxWidth <
                        560 * MediaQuery.textScalerOf(context).scale(14) / 14,
                    control: SegmentedButton<InspirationCategoryBarMode>(
                      key: const ValueKey(
                        'appearance-inspiration-category-bar',
                      ),
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: InspirationCategoryBarMode.more,
                          label: Text(context.l10n.categoryMoreMenu),
                        ),
                        ButtonSegment(
                          value: InspirationCategoryBarMode.scroll,
                          label: Text(context.l10n.categoryHorizontalScroll),
                        ),
                      ],
                      selected: {ts.inspirationCategoryBar},
                      onSelectionChanged: (v) => notifier.patch(
                        (s) => s.copyWith(inspirationCategoryBar: v.single),
                      ),
                    ),
                  ),
                ),
                LayoutBuilder(
                  builder: (context, bounds) => _AppearanceRow(
                    icon: Icons.sell_outlined,
                    title: context.l10n.inspirationTagMatch,
                    subtitle: context.l10n.inspirationTagMatchHint,
                    controlBelow:
                        bounds.maxWidth <
                        440 * MediaQuery.textScalerOf(context).scale(14) / 14,
                    control: SegmentedButton<bool>(
                      key: const ValueKey('appearance-tag-match'),
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: false,
                          label: Text(context.l10n.tagIntersection),
                        ),
                        ButtonSegment(
                          value: true,
                          label: Text(context.l10n.tagUnion),
                        ),
                      ],
                      selected: {ts.inspirationMatchAnyTag},
                      onSelectionChanged: (v) => notifier.patch(
                        (s) => s.copyWith(inspirationMatchAnyTag: v.single),
                      ),
                    ),
                  ),
                ),
                if (extended || hasExternalLibraries)
                  SettingsRowTextTheme(
                    child: ListTile(
                      key: const ValueKey('appearance-public-blocklist'),
                      leading: const Icon(Icons.block_outlined),
                      title: Text(
                        hasExternalLibraries
                            ? context.l10n.inspirationLibraryBlocklist
                            : context.l10n.publicLibraryBlocklist,
                      ),
                      subtitle: extended
                          ? Text(
                              hasExternalLibraries
                                  ? context.l10n.inspirationLibraryBlocklistHint
                                  : context.l10n.publicLibraryBlocklistHint,
                            )
                          : null,
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          Navigator.of(context, rootNavigator: true).push<void>(
                            MaterialPageRoute(
                              builder: (_) => const InspirationPage.blocklist(),
                            ),
                          ),
                    ),
                  ),
              ],
            ),
          ],
          if (!desktop) ...[
            const SizedBox(height: 16),
            SettingsLabel(context.l10n.haptics),
            SettingsCard(
              children: [
                _SwitchRow(
                  icon: Icons.vibration,
                  title: context.l10n.hapticFeedback,
                  value: ts.haptics,
                  onChanged: (v) =>
                      notifier.patch((x) => x.copyWith(haptics: v)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 卡片里的一行开关。整行可点。
class _LanguageRow extends StatelessWidget {
  const _LanguageRow({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final options = {
      'zh': '中文',
      'en': 'English',
      'ja': '日本語',
      '': context.l10n.followSystem,
    };
    return SettingsRow(
      key: const ValueKey('appearance-language'),
      icon: Icons.translate,
      title: context.l10n.creationLanguage,
      value: options[value],
      dropdown: true,
      onTap: () async {
        final row = context.findRenderObject()! as RenderBox;
        final overlay =
            Navigator.of(context).overlay!.context.findRenderObject()!
                as RenderBox;
        final picked = await showMenu<String>(
          context: context,
          positionBuilder: (_, _) {
            final edge = row.localToGlobal(
              row.size.bottomRight(Offset.zero),
              ancestor: overlay,
            );
            return RelativeRect.fromRect(
              Rect.fromLTWH(edge.dx - 1, edge.dy, 1, 0),
              Offset.zero & overlay.size,
            );
          },
          items: [
            for (final item in options.entries)
              CheckedPopupMenuItem<String>(
                value: item.key,
                checked: item.key == value,
                child: Text(item.value),
              ),
          ],
        );
        if (context.mounted && picked != null) onChanged(picked);
      },
    );
  }
}

class _HistoryLimitRow extends ConsumerWidget {
  const _HistoryLimitRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final limit =
        ref.watch(storageSettingsProvider).value?.historyCap ??
        StorageSettings.defaultHistoryCap;
    return SettingsRow(
      key: const ValueKey('gallery-history-limit'),
      icon: Icons.history_rounded,
      title: context.l10n.generationHistoryLimit,
      value: '$limit ${context.l10n.unitImages}',
      onTap: () async {
        var draft = limit.toString();
        final chosen = await showDialog<int>(
          context: context,
          builder: (dialog) => StatefulBuilder(
            builder: (context, update) {
              int? current() => int.tryParse(draft);
              final valid = (current() ?? 0) > 0;
              void submit() {
                final count = current();
                if (count != null && count > 0) Navigator.pop(dialog, count);
              }

              return AlertDialog(
                title: Text(context.l10n.generationHistoryLimit),
                content: TextFormField(
                  initialValue: limit.toString(),
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  decoration: InputDecoration(
                    suffixText: context.l10n.unitImages,
                    helperText: context.l10n.generationHistoryLimitHint,
                    helperMaxLines: 3,
                  ),
                  onChanged: (value) => update(() => draft = value),
                  onFieldSubmitted: (_) => submit(),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: Text(context.l10n.cancel),
                  ),
                  FilledButton(
                    onPressed: valid ? submit : null,
                    child: Text(context.l10n.ok),
                  ),
                ],
              );
            },
          ),
        );
        if (chosen != null && context.mounted) {
          await ref
              .read(storageSettingsProvider.notifier)
              .patch((s) => s.copyWith(historyCap: chosen));
        }
      },
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => onChanged(!value),
    child: _AppearanceRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      control: Switch(value: value, onChanged: onChanged),
    ),
  );
}

class _AppearanceRow extends StatelessWidget {
  const _AppearanceRow({
    required this.icon,
    required this.title,
    required this.control,
    this.subtitle,
    this.controlBelow = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget control;
  final bool controlBelow;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final row = Row(
      children: [
        Icon(icon, size: 20, color: scheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: SettingsRowTextTheme.titleStyle(context)),
              if (subtitle case final sub?) ...[
                const SizedBox(height: 2),
                Text(sub, style: SettingsRowTextTheme.subtitleStyle(context)),
              ],
            ],
          ),
        ),
        if (!controlBelow) ...[const SizedBox(width: 8), control],
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: controlBelow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                row,
                Padding(
                  padding: const EdgeInsets.only(left: 32, top: 8),
                  child: control,
                ),
              ],
            )
          : row,
    );
  }
}

class _GalleryOptionRow<T extends Object> extends StatelessWidget {
  const _GalleryOptionRow({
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
  final ValueChanged<T> onSelect;
  final Widget? detail;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scheme = context.scheme;
      final below =
          bounds.maxWidth < 620 * MediaQuery.textScalerOf(context).scale(1);
      final segments = SegmentedButton<T>(
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: Color.alphaBlend(
            scheme.primary.withValues(alpha: .12),
            scheme.surfaceContainerLow,
          ),
          selectedForegroundColor: scheme.primary,
        ),
        segments: [
          for (final option in options.entries)
            ButtonSegment(value: option.key, label: Text(option.value)),
        ],
        selected: {selected},
        onSelectionChanged: (v) => onSelect(v.single),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AppearanceRow(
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
