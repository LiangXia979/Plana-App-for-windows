import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/extended_access.dart';
import '../../core/store/gen_settings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_settings.dart';
import '../../l10n/l10n.dart';
import '../gallery/save_settings.dart';
import '../generate/preset_manage_page.dart';
import '../inspiration/external/oc_sources.dart';
import '../profile/about_page.dart';
import '../profile/account_page.dart';
import '../profile/appearance_page.dart';
import '../profile/backup_page.dart';
import '../profile/gallery_save_page.dart';
import '../profile/gen_settings_page.dart';
import '../profile/network_settings_page.dart';
import '../profile/storage_page.dart';
import '../profile/widgets/settings_anchor.dart';
import '../shell/shell_state.dart';
import '../stats/stats_page.dart';
import 'desktop_tools_page.dart';
import 'desktop_shortcuts.dart';
import 'shortcut_settings_page.dart';
import 'settings_catalog.dart';

part 'desktop_settings_search.dart';

// Page and row links use the same sidebar destinations as settings search.
_Section _profileSection(SettingsArea area) =>
    _Section.values.byName(area.name);
typedef _Destination = ({SettingsArea area, SettingId? id});

final _revealProvider = NotifierProvider<_RevealRequest, _Destination?>(
  _RevealRequest.new,
);

class _RevealRequest extends Notifier<_Destination?> {
  @override
  _Destination? build() => null;
  void set(_Destination? request) => state = request;
}

void revealDesktopSettingsPage(
  WidgetRef ref,
  SettingsArea area, {
  SettingId? id,
}) {
  ref.read(_revealProvider.notifier).set((area: area, id: id));
  ref.read(shellIndexProvider.notifier).select(kTabProfile);
}

void revealDesktopSetting(WidgetRef ref, SettingInfo destination) =>
    revealDesktopSettingsPage(ref, destination.area, id: destination.id);

enum _Section {
  account(Icons.manage_accounts_outlined, AccountPage()),
  network(Icons.settings_ethernet, NetworkSettingsPage()),
  dataImport(Icons.import_export, BackupPage()),
  generation(Icons.tune, GenSettingsPage()),
  gallerySave(Icons.photo_library_outlined, GallerySavePage()),
  presets(Icons.bookmark_outline, PromptPresetManagePage()),
  appearance(Icons.color_lens_outlined, AppearancePage()),
  shortcuts(Icons.keyboard_alt_outlined, ShortcutSettingsPage()),
  storage(Icons.storage_outlined, StoragePage()),
  tools(Icons.handyman_outlined, null),
  stats(Icons.query_stats, StatsPage()),
  about(Icons.info_outline, AboutPage());

  const _Section(this.icon, this.page);
  String label(AppLocalizations l) => this == _Section.tools
      ? l.toolbox
      : SettingsArea.values.byName(name).label(l);
  String group(AppLocalizations l) => switch (this) {
    _Section.account ||
    _Section.network ||
    _Section.dataImport => l.desktopAccountsAndServices,
    _Section.generation ||
    _Section.gallerySave ||
    _Section.presets => l.desktopCreationPreferences,
    _ => l.desktopApplication,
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

    final initial = ref.read(_revealProvider);
    if (initial != null && ref.read(shellIndexProvider) == kTabProfile) {
      _selected = _profileSection(initial.area);
      _visited
        ..clear()
        ..add(_selected);
    }
    ref.listenManual(_revealProvider, (_, target) {
      if (target == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ref.read(_revealProvider) != target) return;
        ref.read(_revealProvider.notifier).set(null);
        if (ref.read(shellIndexProvider) == kTabProfile) {
          _select(_profileSection(target.area), target: target.id, root: true);
        }
      });
    }, fireImmediately: true);
    _search.addListener(_searchChanged);
    HardwareKeyboard.instance.addHandler(_searchShortcut);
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

  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _activeResult = GlobalKey();
  final _activeSection = GlobalKey();
  String _query = '';
  int _cursor = 0;
  int _revision = 0;
  SettingId? _target;

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_searchShortcut);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool _searchShortcut(KeyEvent event) {
    if (event is! KeyDownEvent ||
        ref.read(shellIndexProvider) != kTabProfile ||
        ModalRoute.of(context)?.isCurrent != true ||
        ref
                .read(desktopShortcutsProvider)[DesktopCommand.search]
                ?.accepts(event, HardwareKeyboard.instance) !=
            true) {
      return false;
    }
    _searchFocus.requestFocus();
    _search.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _search.text.length,
    );
    return true;
  }

  bool get _composing => !_search.value.composing.isCollapsed;

  void _showSelected(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final selected = key.currentContext;
      if (selected != null) Scrollable.ensureVisible(selected, alignment: .5);
    });
  }

  void _searchChanged() {
    if (_composing || _query == _search.text) return;
    setState(() {
      _query = _search.text;
      _cursor = 0;
    });
    if (_query.trim().isEmpty) {
      _showSelected(_activeSection);
    } else {
      _showSelected(_activeResult);
    }
  }

  void _openHit(_SettingHit hit) => _select(hit.section, target: hit.id);

  KeyEventResult _searchKey(
    KeyEvent event,
    List<_SettingHit> hits,
    int cursor,
  ) {
    if (_composing || event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (_search.text.isNotEmpty) {
        _search.clear();
      } else {
        _searchFocus.unfocus();
      }
      return KeyEventResult.handled;
    }
    if (hits.isEmpty) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      setState(() {
        _cursor =
            (cursor + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) %
            hits.length;
      });
      _showSelected(_activeResult);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _openHit(hits[cursor]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _select(_Section section, {SettingId? target, bool root = false}) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (root || target != null) {
      _navigators[section]?.currentState?.popUntil((route) => route.isFirst);
    }
    if (_search.text.isNotEmpty) _search.clear();
    setState(() {
      _target = target;
      _revision++;
      _selected = section;
      _visited.add(section);
    });
  }

  Widget _navigation(Iterable<_Section> sections) {
    final l = context.l10n;
    final scheme = context.scheme;
    return SingleChildScrollView(
      key: const PageStorageKey('profile-navigation'),
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final group in [
            l.desktopAccountsAndServices,
            l.desktopCreationPreferences,
            l.desktopApplication,
          ]) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 18, 12, 8),
              child: Text(
                group,
                style: context.texts.labelSmall!.copyWith(
                  color: scheme.outline,
                ),
              ),
            ),
            for (final section in sections.where((s) => s.group(l) == group))
              Padding(
                key: _selected == section ? _activeSection : null,
                padding: const EdgeInsets.only(bottom: 4),
                child: ListTile(
                  key: ValueKey('profile-section-${section.name}'),
                  dense: true,
                  minTileHeight: 48,
                  visualDensity: VisualDensity.standard,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  minLeadingWidth: 20,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  selected: _selected == section,
                  selectedTileColor: scheme.primaryContainer.withValues(
                    alpha: .65,
                  ),
                  selectedColor: scheme.primary,
                  leading: Icon(section.icon, size: 22),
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
              ),
          ],
        ],
      ),
    );
  }

  Widget _compactMenu(Iterable<_Section> sections) {
    final l = context.l10n;
    return PopupMenuButton<_Section>(
      key: const ValueKey('profile-section-menu'),
      tooltip: l.desktopSettingsCategories,
      initialValue: _selected,
      onSelected: _select,
      itemBuilder: (context) => [
        for (final section in sections)
          CheckedPopupMenuItem(
            value: section,
            checked: section == _selected,
            child: Text(section.label(l)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(_selected.label(l), overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    );
  }

  Widget _sectionPane(
    _Section section, {
    required bool active,
    required bool showTools,
  }) {
    final selected = section == _selected;
    if (section == _Section.tools) {
      if (showTools ||
          (widget.toolsKey == null && !_visited.contains(section))) {
        return const SizedBox.shrink();
      }
      return DesktopToolsPage(key: widget.toolsKey, active: active && selected);
    }
    if (!_visited.contains(section)) return const SizedBox.shrink();
    final navigatorKey = _navigators[section]!;
    return TickerMode(
      enabled: selected,
      child: ExcludeFocus(
        excluding: !selected,
        child: NavigatorPopHandler<Object?>(
          enabled: active && selected,
          onPopWithResult: (result) {
            final navigator = navigatorKey.currentState;
            if (active &&
                _selected == section &&
                navigator != null &&
                navigator.canPop()) {
              navigator.pop(result);
            }
          },
          child: Navigator(
            key: navigatorKey,
            onGenerateRoute: (_) =>
                MaterialPageRoute<void>(builder: (_) => section.page!),
          ),
        ),
      ),
    );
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

    final searching = _query.trim().isNotEmpty;
    final hits = searching
        ? _searchSettings(l, ref, _query, sections)
        : const <_SettingHit>[];
    final cursor = hits.isEmpty ? 0 : _cursor.clamp(0, hits.length - 1);
    final searchField = _SettingsSearchField(
      controller: _search,
      focusNode: _searchFocus,
      onKeyEvent: (_, event) => _searchKey(event, hits, cursor),
      onSubmit: () {
        if (!_composing && _query.isNotEmpty && hits.isNotEmpty) {
          _openHit(hits[cursor]);
        }
      },
    );
    final results = _SettingsResults(
      hits: hits,
      current: cursor,
      activeKey: _activeResult,
      onSelect: _openHit,
    );

    final content = Align(
      alignment: alignment == PageAlignment.center
          ? Alignment.topCenter
          : Alignment.topLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: _selected == _Section.tools ? double.infinity : 1000,
        ),

        child: SettingsReveal(
          target: _target,
          revision: _revision,
          child: IndexedStack(
            key: const ValueKey('profile-content'),
            index: _selected.index,
            sizing: StackFit.expand,
            children: [
              for (final section in _Section.values)
                _sectionPane(section, active: active, showTools: showTools),
            ],
          ),
        ),
      ),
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
                Row(
                  children: [
                    Expanded(child: searchField),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: (constraints.maxWidth - 32) * .48,
                      ),
                      child: _compactMenu(sections),
                    ),
                  ],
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

                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  12,
                                  10,
                                  0,
                                ),
                                child: searchField,
                              ),
                              Expanded(
                                child: searching
                                    ? results
                                    : _navigation(sections),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 20),
                    ],
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          content,
                          if (!sidebar && searching)
                            Material(
                              color: scheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(14),
                              clipBehavior: Clip.antiAlias,
                              child: results,
                            ),
                        ],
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
