import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import '../../core/ui/desktop_scroll_rail.dart';
import '../../core/ui/ime_name_field.dart';
import '../../l10n/l10n.dart';
import '../gallery/albums/album_models.dart';
import '../gallery/albums/album_state.dart';
import '../gallery/albums/album_ui.dart' show albumError;
import '../generate/widgets/common.dart'
    show confirmDialog, dragProxy, hintSnack;
import 'desktop_album_drop.dart';

part 'desktop_album_group_dialogs.dart';

InputDecoration galleryFieldDecoration(BuildContext context) {
  final c = Theme.of(context).colorScheme;
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: c.outlineVariant),
  );
  return InputDecoration(
    isDense: true,
    filled: true,
    fillColor: c.surface,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: outline,
    enabledBorder: outline,
    focusedBorder: outline.copyWith(
      borderSide: BorderSide(color: c.primary, width: 1.5),
    ),
  );
}

List<AlbumGroup> _matchingGroups(AlbumsData data, String query) {
  final needle = query.trim().toLowerCase();
  return needle.isEmpty
      ? data.displayGroups
      : data.displayGroups
            .where((g) => g.name.toLowerCase().contains(needle))
            .toList();
}

enum _Action { pin, members, rename, ungroup }

class AlbumGroupBadge extends StatelessWidget {
  const AlbumGroupBadge({
    super.key,
    required this.album,
    required this.group,
    required this.onTap,
    required this.readOnly,
  });
  final GalleryAlbum album;
  final AlbumGroup? group;
  final VoidCallback onTap;
  final bool readOnly;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final g = group;
    return Tooltip(
      message: g == null
          ? context.l10n.moveToGroup
          : '${context.l10n.moveToGroup} · ${g.name}',
      child: Material(
        shape: StadiumBorder(side: BorderSide(color: c.outlineVariant)),
        color: c.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('album-badge-${album.id}'),
          onTap: readOnly ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (g == null)
                  Icon(Icons.add, size: 13, color: c.primary)
                else
                  _dot(g),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    g?.name ?? context.l10n.albumGroupBadge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: g == null ? c.primary : c.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// null shows all cards. An empty ID can never be a stored group ID.
class DesktopAlbumGroups extends ConsumerStatefulWidget {
  const DesktopAlbumGroups({
    super.key,
    required this.data,
    required this.sidebar,
    required this.active,
    required this.select,
    required this.grid,
  });
  final AlbumsData data;
  final String? active;
  final bool sidebar;
  final ValueChanged<String?> select;
  final Widget Function(AlbumGroupDrag? drag) grid;

  @override
  ConsumerState<DesktopAlbumGroups> createState() => _DesktopAlbumGroupsState();
}

class _DesktopAlbumGroupsState extends ConsumerState<DesktopAlbumGroups> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _sideScroll = ScrollController(keepScrollOffset: false);
  final _selectedTab = GlobalKey();
  final _search = TextEditingController();
  bool _expanded = false;
  bool get _readOnly => ref.read(appStoresProvider).albums.readOnly;
  late final _drag = AlbumGroupDrag(
    expand: () {
      if (mounted && !_expanded) setState(() => _expanded = true);
    },
    move: (album, id) {
      if (!mounted || _readOnly) return;
      if (_expanded) _closePanel();
      _moveAlbum(context, album, id);
    },
  );

  @override
  void dispose() {
    _drag.dispose();
    _scroll.dispose();
    _sideScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DesktopAlbumGroups old) {
    super.didUpdateWidget(old);
    if (widget.sidebar != old.sidebar) {
      _expanded = false;
      _search.clear();
    }
  }

  void _closePanel() {
    setState(() {
      _expanded = false;
      _search.clear();
    });
  }

  void _select(String? id) {
    if (_expanded) {
      _closePanel();
      if (id != null && id.isNotEmpty) _revealTab(id);
    }
    widget.select(id);
  }

  // The rail builds lazily. First bring a distant item into the cache,
  // then let the viewport align its exact measured width between the arrows.
  void _revealTab(String id, {bool approximate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.active != id || !_scroll.hasClients) return;
      final position = _scroll.position;
      final tab = _selectedTab.currentContext?.findRenderObject();
      if (tab != null && tab.attached) {
        position.ensureVisible(
          tab,
          alignment: .5,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      } else if (approximate && position.maxScrollExtent > 0) {
        final groups = widget.data.displayGroups;
        final index = groups.indexWhere((g) => g.id == id);
        if (index < 0) return;
        final offset =
            (index + .5) *
                (position.maxScrollExtent + position.viewportDimension) /
                groups.length -
            position.viewportDimension / 2;
        position.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
        _revealTab(id, approximate: false);
      }
    });
  }

  Future<void> _pin(AlbumGroup g) async {
    try {
      await ref.read(albumsProvider.notifier).setGroupPinned(g.id, !g.pinned);
    } catch (e) {
      if (mounted) albumError(context, e);
    }
  }

  Future<void> _menu(AlbumGroup group, Offset position) async {
    if (_readOnly) return;
    final l = context.l10n;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final point = overlay.globalToLocal(position);
    final action = await showMenu<_Action>(
      context: context,
      position: RelativeRect.fromRect(
        point & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: _Action.pin,
          child: Text(group.pinned ? l.unpinUi : l.pinUi),
        ),
        PopupMenuItem(value: _Action.members, child: Text(l.albumGroupMembers)),
        PopupMenuItem(value: _Action.rename, child: Text(l.renameAlbumGroup)),
        PopupMenuItem(value: _Action.ungroup, child: Text(l.ungroupAction)),
      ],
    );
    if (!mounted || action == null) return;
    final g = ref.read(albumsProvider).group(group.id);
    if (g == null) return;
    try {
      switch (action) {
        case _Action.pin:
          await _pin(g);
        case _Action.members:
          await manageAlbumGroupMembers(context, g, widget.data);
        case _Action.rename:
          await editAlbumGroup(context, group: g);
        case _Action.ungroup:
          if (await confirmDialog(
                context,
                title: l.ungroupQ(g.name),
                message: l.ungroupBody,
                confirmLabel: l.ungroupAction,
              ) &&
              mounted) {
            await ref.read(albumsProvider.notifier).deleteGroup(g.id);
          }
      }
    } catch (e) {
      if (mounted) albumError(context, e);
    }
  }

  // Reorder only visible slots within the same pinned / ordinary section.
  Future<void> _reorder(List<AlbumGroup> shown, int from, int to) async {
    if (from == to || from >= shown.length || to >= shown.length) return;
    final pinned = shown[from].pinned;
    final ids = shown
        .where((g) => g.pinned == pinned)
        .map((g) => g.id)
        .toList();
    final slots = ids.toSet();
    final dest = shown[to].pinned == pinned
        ? ids.indexOf(shown[to].id)
        : pinned
        ? ids.length - 1
        : 0;
    ids.insert(dest, ids.removeAt(ids.indexOf(shown[from].id)));
    var i = 0;
    final order = [
      for (final g in widget.data.groups)
        slots.contains(g.id) ? ids[i++] : g.id,
    ];
    try {
      await ref.read(albumsProvider.notifier).reorderGroups(order);
    } catch (e) {
      if (mounted) albumError(context, e);
    }
  }

  Widget _fixed({
    required bool all,
    required bool sidebar,
    bool compact = false,
  }) {
    final data = widget.data;
    final id = all ? null : AlbumGroupDrag.ungrouped;
    final selected = widget.active == id;
    final c = Theme.of(context).colorScheme;
    final l = context.l10n;
    final title = all ? l.all : l.ungroupedAlbums;
    final count = all
        ? data.overviewOrder.length + 1
        : data.groupCounts[null] ?? 0;
    final button = Tooltip(
      message: '$title · $count',
      child: TextButton(
        key: ValueKey(all ? 'album-filter-all' : 'album-filter-ungrouped'),
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(sidebar ? 9 : 22),
            side: sidebar
                ? BorderSide.none
                : BorderSide(color: selected ? c.primary : c.outlineVariant),
          ),
          backgroundColor: selected
              ? (sidebar ? c.primaryContainer : c.primary)
              : (sidebar ? c.surfaceContainerLow : c.surface),
          foregroundColor: selected
              ? (sidebar ? c.primary : c.onPrimary)
              : c.onSurface,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
          minimumSize: Size(0, sidebar ? 38 : 34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () => _select(id),
        child: Row(
          mainAxisSize: sidebar ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (sidebar || compact)
              Icon(
                all ? Icons.photo_library_outlined : Icons.folder_off_outlined,
                size: 17,
              ),
            if (sidebar) const SizedBox(width: 8),
            if (sidebar)
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              )
            else if (!compact)
              Text(title),
            if (!compact) ...[
              const SizedBox(width: 7),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return all ? button : _drag.target(AlbumGroupDrag.ungrouped, button);
  }

  Widget _option(AlbumGroup g, {required bool sidebar, bool preview = false}) {
    final c = Theme.of(context).colorScheme;
    final selected = widget.active == g.id;
    final count = widget.data.groupCounts[g.id] ?? 0;
    final key = preview
        ? null
        : ValueKey(sidebar ? 'sidebar-group-${g.id}' : 'album-group-${g.id}');
    if (sidebar) {
      return _GroupOption(
        key: key,
        group: g,
        count: count,
        selected: selected,
        onTap: () => _select(g.id),
        compact: true,
        trailing: _readOnly
            ? null
            : Builder(
                builder: (ctx) => IconButton(
                  key: ValueKey('sidebar-menu-${g.id}'),
                  tooltip: context.l10n.more,
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final box = ctx.findRenderObject() as RenderBox;
                    _menu(
                      g,
                      box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                    );
                  },
                  icon: const Icon(Icons.more_horiz, size: 17),
                ),
              ),
      );
    }
    return Tooltip(
      message: g.name,
      child: TextButton(
        key: key,
        onPressed: () => _select(g.id),
        style: TextButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          foregroundColor: selected ? c.onPrimary : c.onSurface,
          backgroundColor: selected ? c.primary : c.surface,
          side: BorderSide(color: selected ? c.primary : c.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (g.pinned)
              Icon(
                Icons.star_rounded,
                size: 16,
                color: selected ? c.onPrimary : Colors.amber.shade800,
              )
            else
              _dot(g),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                '${g.name} · $count',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list(List<AlbumGroup> groups, {required bool side}) {
    final l = context.l10n;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final controller = side ? _sideScroll : _scroll;
    if (groups.isEmpty) return Center(child: Text(l.albumGroupNoMatch));
    final divider = groups.indexWhere((g) => !g.pinned);
    final strip = ReorderableListView.builder(
      key: ValueKey(side ? 'gallery-group-directory' : 'gallery-group-strip'),
      scrollDirection: side ? Axis.vertical : Axis.horizontal,
      scrollController: controller,
      buildDefaultDragHandles: false,
      itemCount: groups.length,
      onReorderItem: (from, to) => _reorder(groups, from, to),
      onReorderStart: (_) => Tooltip.dismissAllToolTips(),
      proxyDecorator: (_, i, anim) => dragProxy(
        IgnorePointer(
          key: const ValueKey('album-group-drag-preview'),
          child: Material(
            type: MaterialType.transparency,
            child: Center(
              child: _option(groups[i], sidebar: side, preview: true),
            ),
          ),
        ),
        i,
        anim,
      ),
      itemBuilder: (context, i) {
        final g = groups[i];
        final option = GestureDetector(
          key: !side && widget.active == g.id ? _selectedTab : null,
          onSecondaryTapUp: (d) => _menu(g, d.globalPosition),
          child: ReorderableDragStartListener(
            index: i,
            enabled: !_readOnly && groups.length > 1,
            child: _drag.target(g.id, _option(g, sidebar: side)),
          ),
        );
        if (side) {
          return Column(
            key: ValueKey(g.id),
            mainAxisSize: MainAxisSize.min,
            children: [
              if (i == 0 || i == divider)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 12, 12, 5),
                  child: DefaultTextStyle(
                    style: Theme.of(context).textTheme.labelMedium!.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            g.pinned ? l.albumGroupPinned : l.albumGroupAll,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          '${g.pinned ? (divider < 0 ? groups.length : divider) : groups.length - divider}',
                        ),
                      ],
                    ),
                  ),
                ),
              option,
            ],
          );
        }
        return Padding(
          key: ValueKey(g.id),
          padding: const EdgeInsets.only(right: 7),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 212 * scale),
              child: option,
            ),
          ),
        );
      },
    );
    return side
        ? strip
        : DesktopScrollRail(
            controller: controller,
            edgeColor: Theme.of(context).colorScheme.surfaceContainerLow,
            keyPrefix: 'album-group',
            backTooltip: l.albumGroupBack,
            forwardTooltip: l.albumGroupForward,
            child: strip,
          );
  }

  Widget _rail(bool compact, double scale) {
    final l = context.l10n;
    final label = l.albumGroupOverview(widget.data.groups.length);
    return SizedBox(
      height: math.max(48, 32 * scale + 14),
      child: Row(
        children: [
          _fixed(all: true, sidebar: false, compact: compact),
          const SizedBox(width: 8),
          Expanded(child: _list(widget.data.displayGroups, side: false)),
          const SizedBox(width: 4),
          _fixed(all: false, sidebar: false, compact: compact),
          const SizedBox(width: 8),
          _drag.target(
            AlbumGroupDrag.overview,
            Tooltip(
              message: label,
              child: FilledButton.tonal(
                key: const ValueKey('album-groups-overview'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(34, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 12),
                ),
                onPressed: _expanded
                    ? _closePanel
                    : () => setState(() => _expanded = true),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.grid_view_rounded, size: 17),
                    if (!compact) ...[const SizedBox(width: 6), Text(label)],
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _groupSearch() => _FilterField(
    key: const ValueKey('gallery-filter-groups'),
    controller: _search,
    hint: context.l10n.albumGroupFilter,
    onChanged: (_) {
      if (_sideScroll.hasClients) _sideScroll.jumpTo(0);
      setState(() {});
    },
    onSubmit: () {
      final groups = _matchingGroups(widget.data, _search.text);
      if (groups.isNotEmpty) _select(groups.first.id);
    },
  );

  Widget _panel(BoxConstraints bounds, double scale) {
    final groups = _matchingGroups(widget.data, _search.text);
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final w = bounds.maxWidth;
    final cols = (w / (190 * scale)).floor().clamp(1, 6);
    final rowHeight = math.max(40.0, 24 * scale + 16);
    // Show whole rows and leave some cards available as drag sources.
    const gap = 6.0;
    final header = 27 + math.max(48, 20 + 20 * scale);
    final available = math.min(360.0, bounds.maxHeight * .76) - header;
    final rows = ((available + gap) / (rowHeight + gap)).floor().clamp(
      1,
      (widget.data.groups.length / cols).ceil(),
    );
    return TapRegion(
      key: _drag.panelKey,
      groupId: _drag,
      onTapUpOutside: (event) {
        // A drag can start on a card before the overview is mounted.
        if (mounted && _expanded && !_drag.overPanel(event.position)) {
          _closePanel();
        }
      },
      child: Material(
        key: const ValueKey('album-overview-panel'),
        color: c.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: c.shadow.withValues(alpha: .36),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: c.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: _groupSearch()),
                  if (w > 680 * scale) ...[
                    const SizedBox(width: 15),
                    Expanded(
                      flex: 2,
                      child: Text(
                        context.l10n.albumGroupDropHint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                  IconButton(
                    tooltip: context.l10n.close,
                    onPressed: _closePanel,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              SizedBox(
                height: rows * (rowHeight + gap) - gap,
                child: groups.isEmpty
                    ? Center(child: Text(context.l10n.albumGroupNoMatch))
                    : GridView.builder(
                        primary: false,
                        key: ValueKey(('group-grid', _search.text)),
                        padding: const EdgeInsets.only(right: 6),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisExtent: rowHeight,
                          mainAxisSpacing: gap,
                          crossAxisSpacing: 8,
                        ),
                        itemCount: groups.length,
                        itemBuilder: (context, i) {
                          final g = groups[i];
                          return _drag.target(
                            g.id,
                            GestureDetector(
                              onSecondaryTapUp: (d) =>
                                  _menu(g, d.globalPosition),
                              child: _GroupOption(
                                key: ValueKey('overview-group-${g.id}'),
                                group: g,
                                count: widget.data.groupCounts[g.id] ?? 0,
                                selected: widget.active == g.id,
                                onTap: () => _select(g.id),
                                trailing: IconButton(
                                  key: ValueKey('overview-pin-${g.id}'),
                                  tooltip: g.pinned
                                      ? context.l10n.unpinUi
                                      : context.l10n.pinUi,
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    g.pinned
                                        ? Icons.star_rounded
                                        : Icons.star_outline_rounded,
                                    color: g.pinned
                                        ? Colors.amber.shade800
                                        : c.outline,
                                    size: 18,
                                  ),
                                  onPressed: _readOnly ? null : () => _pin(g),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sidebar(double scale) {
    final c = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('album-group-sidebar'),
      width: (226 * scale).clamp(218.0, 294.0),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 9),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fixed(all: true, sidebar: true),
          _fixed(all: false, sidebar: true),
          const Divider(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: _groupSearch(),
          ),
          Expanded(
            child: _list(
              _matchingGroups(widget.data, _search.text),
              side: true,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keep the reorderable list outside layout callbacks. Moving its keyed
    // items can reattach tooltips in the navigator overlay.
    final size = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final side = widget.sidebar;
    final body = widget.grid(_readOnly ? null : _drag);
    if (side) {
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sidebar(scale),
            const SizedBox(width: 16),
            Expanded(child: body),
          ],
        ),
      );
    }
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (_expanded &&
            event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape &&
            _search.value.composing.isCollapsed) {
          _closePanel();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          TapRegion(
            groupId: _drag,
            child: _rail(size.width < 80 + 650 * scale, scale),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) => Stack(
                fit: StackFit.expand,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 8), child: body),
                  if (_expanded)
                    Positioned(
                      top: 4,
                      left: 0,
                      right: 0,
                      child: _panel(bounds, scale),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupOption extends StatelessWidget {
  const _GroupOption({
    super.key,
    required this.group,
    required this.count,
    required this.selected,
    required this.onTap,
    this.trailing,
    this.compact = false,
    this.showPin = false,
  });
  final AlbumGroup group;
  final int count;
  final bool selected, compact, showPin;
  final VoidCallback onTap;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final color = selected ? c.primary : c.onSurface;
    return Semantics(
      selected: selected,
      button: true,
      child: Tooltip(
        message: group.name,
        child: Material(
          color: selected
              ? c.primaryContainer
              : (compact ? c.surfaceContainerLow : c.surface),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: compact
                ? BorderSide.none
                : BorderSide(color: selected ? c.primary : c.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 36),
              padding: EdgeInsets.only(
                left: 11,
                right: trailing == null ? 12 : 4,
              ),
              child: Row(
                children: [
                  if (group.pinned && showPin)
                    Icon(
                      Icons.star_rounded,
                      size: 16,
                      color: Colors.amber.shade800,
                    )
                  else
                    _dot(group),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      group.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: color,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: selected ? c.primary : c.onSurfaceVariant,
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 3),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterField extends StatelessWidget {
  const _FilterField({
    super.key,
    required this.hint,
    required this.onChanged,
    this.controller,
    this.autofocus = false,
    this.onSubmit,
  });
  final String hint;
  final TextEditingController? controller;
  final ValueChanged<String> onChanged;
  final VoidCallback? onSubmit;
  final bool autofocus;
  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    onChanged: onChanged,
    onSubmitted: (_) => onSubmit?.call(),
    style: Theme.of(context).textTheme.bodyMedium,
    decoration: galleryFieldDecoration(context).copyWith(
      hintText: hint,
      hintMaxLines: 1,
      prefixIcon: const Icon(Icons.search, size: 18),
      prefixIconConstraints: const BoxConstraints(minWidth: 35),
      suffixIcon: controller != null && controller!.text.isNotEmpty
          ? IconButton(
              onPressed: () {
                controller!.clear();
                onChanged('');
              },
              tooltip: context.l10n.desktopClearSearchLabel,
              icon: const Icon(Icons.close, size: 16),
            )
          : null,
      suffixIconConstraints: const BoxConstraints(maxWidth: 32, maxHeight: 32),
    ),
  );
}
