import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/extended_access.dart';
import '../../core/platform/desktop.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_settings.dart';
import '../../core/ui/settings_scaffold.dart';
import '../../core/ui/theme_swatches.dart';
import '../../l10n/l10n.dart';
import '../inspiration/external/oc_sources.dart';
import '../inspiration/inspiration_page.dart';
import 'widgets/prompt_rule_settings.dart';
import 'widgets/settings_anchor.dart';
import 'widgets/settings_ui.dart';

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
    return SettingsScaffold(
      appBar: AppBar(
        title: Text(
          desktop
              ? context.l10n.desktopAppearanceAndExperience
              : context.l10n.appearanceHaptics,
        ),
      ),
      body: SettingsList(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
          const SettingsPageHeader(),
          SettingAnchor(
            SettingId.language,
            child: SettingsCard(
              children: [
                _LanguageRow(
                  value: ts.language,
                  onChanged: (value) =>
                      notifier.patch((x) => x.copyWith(language: value)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SettingsLabel(context.l10n.themeMode),
          SettingAnchor(
            SettingId.themeMode,
            child: SettingsCard(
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
          ),
          const SizedBox(height: 16),
          SettingsLabel(context.l10n.themeColor),
          SettingAnchor(
            SettingId.themeColor,
            child: const SettingsCard(
              children: [
                Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: ThemeSwatches()),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (desktop) ...[
            SettingsLabel(context.l10n.globalTextSize),
            SettingAnchor(
              SettingId.textScale,
              child: SettingsCard(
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
                              key: const ValueKey(
                                'appearance-text-scale-value',
                              ),
                              style: context.texts.titleLarge,
                            ),
                            TextButton(
                              key: const ValueKey(
                                'appearance-text-scale-reset',
                              ),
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
                          onChanged: (value) => notifier.patch(
                            (x) => x.copyWith(textScale: value),
                          ),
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
            ),
            const SizedBox(height: 16),
            SettingsLabel(context.l10n.pageAlignUi),
            SettingAnchor(
              SettingId.pageAlign,
              child: SettingsCard(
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
            ),
            const SizedBox(height: 16),
          ],
          SettingsLabel(
            desktop ? context.l10n.navBarUi : context.l10n.bottomNav,
          ),
          SettingsCard(
            children: [
              SettingAnchor(
                SettingId.showAssistant,
                child: SettingsSwitchRow(
                  icon: Icons.auto_awesome,
                  title: context.l10n.showAssistant,
                  subtitle: desktop
                      ? context.l10n.hideAiTopHint
                      : context.l10n.showAssistantSub,
                  value: ts.showAssistant,
                  onChanged: (v) =>
                      notifier.patch((x) => x.copyWith(showAssistant: v)),
                ),
              ),
              if (desktop)
                SettingAnchor(
                  SettingId.showTools,
                  child: SettingsSwitchRow(
                    icon: Icons.handyman_outlined,
                    title: context.l10n.desktopShowToolbox,
                    subtitle: context
                        .l10n
                        .desktopShowToolboxInTheTopNavigationOrAccess,
                    value: ts.showTools,
                    onChanged: (v) =>
                        notifier.patch((x) => x.copyWith(showTools: v)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsLabel(context.l10n.createPage),
          SettingsCard(
            children: [
              SettingAnchor(
                SettingId.collapsiblePrompts,
                child: SettingsSwitchRow(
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
              ),
              if (desktop)
                SettingAnchor(
                  SettingId.compactSizePresets,
                  child: SettingsSwitchRow(
                    key: const ValueKey('appearance-compact-size-presets'),
                    icon: Icons.view_column_outlined,
                    title: context.l10n.compactSizePresets,
                    subtitle: context.l10n.compactSizePresetsHint,
                    value: ts.compactSizePresets,
                    onChanged: (v) => notifier.patch(
                      (settings) => settings.copyWith(compactSizePresets: v),
                    ),
                  ),
                ),
              if (desktop)
                SettingAnchor(
                  SettingId.showQuickInspiration,
                  child: SettingsSwitchRow(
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
                ),
              if (!desktop) ...promptRuleSettings(context, ref, desktop: false),
            ],
          ),
          if (desktop) ...[
            const SizedBox(height: 16),
            SettingsLabel(context.l10n.profileEditorLayout),
            SettingsCard(
              children: [
                SettingAnchor(
                  SettingId.textCategories,
                  child: SettingsSwitchRow(
                    key: const ValueKey('appearance-text-categories'),
                    icon: Icons.segment,
                    title: context.l10n.textCategories,
                    subtitle: context.l10n.textCategoriesHint,
                    value: ts.textCategories,
                    onChanged: (v) =>
                        notifier.patch((s) => s.copyWith(textCategories: v)),
                  ),
                ),
                for (final (target, key, title, hint, value, setValue) in [
                  (
                    SettingId.blockEditorPlace,
                    'appearance-block-editor-placement',
                    context.l10n.blockEditorPlacement,
                    context.l10n.blockEditorPlacementHint,
                    ts.blockEditorFixedToSide,
                    (bool v) => notifier.patch(
                      (s) => s.copyWith(blockEditorFixedToSide: v),
                    ),
                  ),
                  (
                    SettingId.completionPlace,
                    'appearance-completion-placement',
                    context.l10n.completionPlacement,
                    context.l10n.completionPlacementHint,
                    ts.completionFixedToSide,
                    (bool v) => notifier.patch(
                      (s) => s.copyWith(completionFixedToSide: v),
                    ),
                  ),
                  (
                    SettingId.studioCompletionPlace,
                    'appearance-studio-completion-placement',
                    context.l10n.studioCompletionPlacement,
                    context.l10n.studioCompletionPlacementHint,
                    ts.studioCompletionFixedToSide,
                    (bool v) => notifier.patch(
                      (s) => s.copyWith(studioCompletionFixedToSide: v),
                    ),
                  ),
                ])
                  SettingAnchor(
                    target,
                    child: LayoutBuilder(
                      builder: (context, bounds) => SettingsControlRow(
                        icon: Icons.view_sidebar_outlined,
                        title: title,
                        subtitle: hint,
                        controlBelow:
                            bounds.maxWidth <
                            440 *
                                MediaQuery.textScalerOf(context).scale(14) /
                                14,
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
                  ),
                SettingAnchor(
                  SettingId.studioOpenMode,
                  child: LayoutBuilder(
                    builder: (context, bounds) => SettingsControlRow(
                      icon: Icons.open_in_new_outlined,
                      title: context.l10n.studioOpenMode,
                      subtitle: context.l10n.studioOpenModeHint,
                      controlBelow:
                          bounds.maxWidth <
                          500 * MediaQuery.textScalerOf(context).scale(14) / 14,
                      control: SegmentedButton<bool>(
                        key: const ValueKey('appearance-studio-open-mode'),
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: false,
                            label: Text(context.l10n.studioPage),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text(context.l10n.studioWindow),
                          ),
                        ],
                        selected: {ts.studioSeparateWindow},
                        onSelectionChanged: (values) => notifier.patch(
                          (s) =>
                              s.copyWith(studioSeparateWindow: values.single),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SettingsLabel(context.l10n.profileInspirationWorkshop),
            SettingsCard(
              children: [
                SettingAnchor(
                  SettingId.codexHoverPreview,
                  child: SettingsSwitchRow(
                    key: const ValueKey('appearance-codex-hover-preview'),
                    icon: Icons.photo_outlined,
                    title: context.l10n.desktopCodexHoverPreview,
                    subtitle: context.l10n.desktopCodexImageHoverHint,
                    value: ts.codexHoverPreview,
                    onChanged: (value) => notifier.patch(
                      (settings) => settings.copyWith(codexHoverPreview: value),
                    ),
                  ),
                ),
                SettingAnchor(
                  SettingId.inspirationCatBar,
                  child: LayoutBuilder(
                    builder: (context, bounds) => SettingsControlRow(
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
                ),
                SettingAnchor(
                  SettingId.inspirationTagMatch,
                  child: LayoutBuilder(
                    builder: (context, bounds) => SettingsControlRow(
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
                ),
                if (extended || hasExternalLibraries)
                  SettingAnchor(
                    SettingId.blocklist,
                    child: SettingsRowTextTheme(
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
                                    ? context
                                          .l10n
                                          .inspirationLibraryBlocklistHint
                                    : context.l10n.publicLibraryBlocklistHint,
                              )
                            : null,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context, rootNavigator: true)
                            .push<void>(
                              MaterialPageRoute(
                                builder: (_) =>
                                    const InspirationPage.blocklist(),
                              ),
                            ),
                      ),
                    ),
                  ),
                SettingAnchor(
                  SettingId.workshopAnim,
                  child: SettingsSwitchRow(
                    key: const ValueKey('appearance-workshop-draw-animation'),
                    icon: Icons.auto_awesome_outlined,
                    title: context.l10n.workshopDrawAnimation,
                    subtitle: context.l10n.workshopDrawAnimationHint,
                    value: ts.workshopDrawAnimation,
                    onChanged: (enabled) => notifier.patch(
                      (settings) =>
                          settings.copyWith(workshopDrawAnimation: enabled),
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
                SettingsSwitchRow(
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
