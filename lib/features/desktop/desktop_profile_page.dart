import '../inspiration/external/oc_manager.dart';
import '../../l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_settings.dart';
import '../generate/preset_manage_page.dart';
import '../profile/backup_page.dart';
import '../profile/about_page.dart';
import '../profile/account_page.dart';
import '../profile/appearance_page.dart';
import '../profile/gen_settings_page.dart';
import '../profile/network_settings_page.dart';
import '../profile/storage_page.dart';
import '../stats/stats_page.dart';
import '../shell/shell_state.dart';
import 'desktop_tools_page.dart';

enum _Section {
  account(Icons.manage_accounts_outlined, AccountPage()),
  network(Icons.settings_ethernet, NetworkSettingsPage()),
  stats(Icons.query_stats, StatsPage()),
  generation(Icons.tune, GenSettingsPage()),
  presets(Icons.bookmark_outline, PromptPresetManagePage()),
  ocManagement(Icons.badge_outlined, OcManagerPage()),
  tools(Icons.handyman_outlined, null),
  appearance(Icons.color_lens_outlined, AppearancePage()),
  storage(Icons.storage_outlined, StoragePage()),
  dataImport(Icons.import_export, BackupPage()),
  about(Icons.info_outline, AboutPage());

  const _Section(this.icon, this.page);
  String label(AppLocalizations l) => switch (this) {
    _Section.account => l.accountAccess,
    _Section.network => l.desktopNetworkAndProxy,
    _Section.stats => l.stats,
    _Section.generation => l.generationSettings,
    _Section.presets => l.promptPresets,
    _Section.ocManagement => 'OC 管理',
    _Section.tools => l.toolbox,
    _Section.appearance => l.desktopAppearanceAndExperience,
    _Section.storage => l.storage,
    _Section.dataImport => l.desktopBackupAndImport,
    _Section.about => l.desktopAboutPlana,
  };
  String? heading(AppLocalizations l) => switch (this) {
    _Section.account => l.desktopAccountsAndServices,
    _Section.generation => l.desktopCreationPreferences,
    _Section.appearance => l.desktopApplication,
    _ => null,
  };
  final IconData icon;

  final Widget? page;
}

/// Keep settings navigation inside the content pane. Lazily retain each visited
/// section, including its subpages and drafts, when switching sidebar entries.
class DesktopProfilePage extends ConsumerStatefulWidget {
  const DesktopProfilePage({super.key, this.toolsKey, this.openTools = false});

  final GlobalKey? toolsKey;
  final bool openTools;

  @override
  ConsumerState<DesktopProfilePage> createState() => _DesktopProfilePageState();
}

class _DesktopProfilePageState extends ConsumerState<DesktopProfilePage>
    with AutomaticKeepAliveClientMixin {
  _Section _selected = _Section.account;
  final _visited = {_Section.account};
  final _navigators = {
    for (final section in _Section.values) section: GlobalKey<NavigatorState>(),
  };

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (widget.openTools) {
      _selected = _Section.tools;
      _visited.add(_Section.tools);
    }
  }

  @override
  void didUpdateWidget(DesktopProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.openTools && !oldWidget.openTools) {
      _selected = _Section.tools;
      _visited.add(_Section.tools);
    }
  }

  void _select(_Section section) {
    if (_selected == section) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selected = section;
      _visited.add(section);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = context.l10n;
    final active = ref.watch(shellIndexProvider) == kTabProfile;
    final showTools = ref.watch(
      themeSettingsProvider.select((settings) => settings.showTools),
    );
    ref.listen<bool>(
      themeSettingsProvider.select((settings) => settings.showTools),
      (_, show) {
        if (show && _selected == _Section.tools) _select(_Section.appearance);
      },
    );
    final sections = _Section.values.where(
      (section) => section != _Section.tools || !showTools,
    );
    final alignment = ref.watch(
      themeSettingsProvider.select((settings) => settings.pageAlignment),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final sidebar = constraints.maxWidth >= 700;
        final scheme = context.scheme;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            sidebar ? 20 : 12,
            16,
            sidebar ? 20 : 12,
            16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!sidebar) ...[
                PopupMenuButton<_Section>(
                  key: const ValueKey('profile-section-menu'),
                  tooltip: l.desktopSettingsCategories,
                  initialValue: _selected,
                  onSelected: _select,
                  itemBuilder: (context) => [
                    for (final section in sections) ...[
                      if (section != _Section.account &&
                          section.heading(l) != null)
                        const PopupMenuDivider(),
                      CheckedPopupMenuItem(
                        value: section,
                        checked: section == _selected,
                        child: Text(section.label(l)),
                      ),
                    ],
                  ],
                  child: ListTile(
                    dense: true,
                    tileColor: scheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    leading: Icon(_selected.icon, size: 20),
                    title: Text(_selected.label(l)),
                    trailing: const Icon(Icons.expand_more, size: 20),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (sidebar) ...[
                      SizedBox(
                        key: const ValueKey('profile-sidebar'),
                        width: constraints.maxWidth >= 1100 ? 208 : 184,
                        child: Material(
                          color: scheme.surfaceContainerLow,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                            side: BorderSide(
                              color: scheme.outlineVariant.withValues(
                                alpha: .4,
                              ),
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final section in sections) ...[
                                  if (section.heading(l) case final group?)
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        10,
                                        12,
                                        4,
                                      ),
                                      child: Text(
                                        group,
                                        style: context.texts.labelSmall!
                                            .copyWith(
                                              color: scheme.onSurfaceVariant,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  ListTile(
                                    key: ValueKey(
                                      'profile-section-${section.name}',
                                    ),
                                    dense: true,
                                    minTileHeight: constraints.maxHeight < 630
                                        ? 38
                                        : 44,
                                    visualDensity: VisualDensity.standard,
                                    horizontalTitleGap: 12,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    minLeadingWidth: 20,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    selected: _selected == section,
                                    selectedTileColor: scheme.primaryContainer
                                        .withValues(alpha: .65),
                                    selectedColor: scheme.primary,
                                    leading: Icon(section.icon, size: 20),
                                    title: Text(
                                      section.label(l),
                                      style: TextStyle(
                                        fontWeight: _selected == section
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                      ),
                                    ),
                                    onTap: () => _select(section),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 20),
                    ],
                    Expanded(
                      child: Align(
                        alignment: alignment == PageAlignment.center
                            ? Alignment.topCenter
                            : Alignment.topLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: _selected == _Section.tools
                                ? double.infinity
                                : 1000,
                          ),
                          child: IndexedStack(
                            key: const ValueKey('profile-content'),
                            index: _selected.index,
                            sizing: StackFit.expand,
                            children: [
                              for (final section in _Section.values)
                                if (section == _Section.tools)
                                  !showTools &&
                                          (widget.toolsKey != null ||
                                              _visited.contains(section))
                                      ? DesktopToolsPage(
                                          key: widget.toolsKey,
                                          active:
                                              active && _selected == section,
                                        )
                                      : const SizedBox.shrink()
                                else
                                  _visited.contains(section)
                                      ? TickerMode(
                                          enabled: _selected == section,
                                          child: ExcludeFocus(
                                            excluding: _selected != section,
                                            child: NavigatorPopHandler<Object?>(
                                              enabled:
                                                  active &&
                                                  _selected == section,
                                              onPopWithResult: (result) {
                                                final navigator =
                                                    _navigators[section]!
                                                        .currentState!;
                                                if (active &&
                                                    _selected == section &&
                                                    navigator.canPop()) {
                                                  navigator.pop(result);
                                                }
                                              },
                                              child: Navigator(
                                                key: _navigators[section],
                                                onGenerateRoute: (_) =>
                                                    MaterialPageRoute<void>(
                                                      builder: (_) =>
                                                          section.page!,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
