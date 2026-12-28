import 'desktop_album_groups.dart';
import '../../core/store/app_stores.dart';
import 'desktop_album_drop.dart';
import '../generate/widgets/common.dart' show hintSnack;
import '../../l10n/l10n.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_settings.dart';
import 'desktop_album_reorder_grid.dart';
import '../gallery/albums/album_state.dart';
import '../gallery/albums/album_models.dart';
import '../gallery/widgets/gallery_trash_content.dart';
import '../gallery/albums/album_ui.dart' show AlbumCoverImage, showAlbumName;
import '../gallery/gallery_date_filter.dart';
import '../gallery/gallery_search.dart';
import '../gallery/gallery_state.dart';
import '../gallery/widgets/gallery_date_sheet.dart';
import '../gallery/widgets/gallery_grid_sheet.dart';
import '../gallery/widgets/gallery_output_folder_button.dart';
import '../gallery/widgets/gallery_toolbar_button.dart';
import '../generate/generation_controller.dart';
import 'desktop_album_menu.dart';
import 'desktop_library_state.dart';
import 'desktop_image_viewer.dart';

typedef DesktopGalleryLocation = ({bool overview, String? albumId});

final desktopGalleryLocationProvider =
    NotifierProvider<DesktopGalleryLocationNotifier, DesktopGalleryLocation>(
      DesktopGalleryLocationNotifier.new,
    );

class DesktopGalleryLocationNotifier extends Notifier<DesktopGalleryLocation> {
  @override
  DesktopGalleryLocation build() => (overview: true, albumId: null);
  void open(String? albumId, {bool overview = false}) =>
      state = (overview: overview, albumId: albumId);
}

class DesktopGalleryBrowser extends ConsumerStatefulWidget {
  const DesktopGalleryBrowser({super.key});
  @override
  ConsumerState<DesktopGalleryBrowser> createState() =>
      _DesktopGalleryBrowserState();
}

class _DesktopGalleryBrowserState extends ConsumerState<DesktopGalleryBrowser>
    with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  final _dateAnchor = GlobalKey();
  var _date = const GalleryDateFilter.all();
  final _albumMenu = DesktopAlbumMenuController();
  String? _group;
  bool _sidebarCollapsed = false;
  @override
  bool get wantKeepAlive => true;
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(String? albumId) {
    // 切库影响浏览和后续生成；已提交任务继续跟随并保存到原目标。
    if (!isFixedGallery(albumId) &&
        ref.read(desktopLibraryProvider).albumId != albumId) {
      ref.read(desktopLibraryProvider.notifier).choose(albumId);
      if (ref.read(generationProvider).selected == null) {
        ref.read(galleryResultPreviewProvider.notifier).clear();
      }
    }
    ref.read(desktopGalleryLocationProvider.notifier).open(albumId);
  }

  Future<void> _reorder(
    String id,
    List<String> before,
    List<String> after,
  ) async {
    final store = ref.read(albumsProvider.notifier);
    try {
      if (!await store.reorderVisible(before, after) || !mounted) return;
      final albums = ref.read(albumsProvider);
      final index = albums.overviewOrder.indexOf(id);
      if (index < 0) return;
      hintSnack(
        context,
        context.l10n.galleryMovedTo(_galleryName(albums, id), index + 2),
        icon: Icons.open_with,
        atBottom: true,
        actionLabel: context.l10n.undo,
        onAction: () async {
          try {
            await store.reorderVisible(after, before);
          } catch (error) {
            if (mounted) hintSnack(context, '$error');
          }
        },
      );
    } catch (error) {
      if (mounted) hintSnack(context, '$error');
    }
  }

  Future<void> _createAlbum() async {
    final target = ref.read(albumsProvider).group(_group);
    final id = await showAlbumName(context, groupId: target?.id);
    if (id == null || !mounted) return;
    // Returning to the overview must also reveal the newly created library,
    // even if its name or creation date does not match the previous filters.
    setState(() {
      _search.clear();
      _date = const GalleryDateFilter.all();
    });
    _open(id);
  }

  String _galleryName(AlbumsData data, String? id) =>
      data.name(id, context.l10n);

  Future<void> _pickDate() async {
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final button = _dateAnchor.currentContext!.findRenderObject() as RenderBox;
    final origin = button.localToGlobal(Offset.zero, ancestor: overlay);
    final date = await showGalleryDateFilter(
      context,
      _date,
      desktop: true,
      menuPosition: RelativeRect.fromRect(
        Rect.fromLTWH(
          origin.dx,
          origin.dy + button.size.height + 4,
          button.size.width,
          0,
        ),
        Offset.zero & overlay.size,
      ),
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final location = ref.watch(desktopGalleryLocationProvider);
    final albums = ref.watch(albumsProvider);
    final title =
        albums.album(location.albumId)?.name ??
        (isDailyAlbum(location.albumId)
            ? location.albumId!.substring(4)
            : _galleryName(albums, location.albumId));
    if (!location.overview) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Material(
          key: const ValueKey('desktop-gallery-grid'),
          color: context.scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 4),
            child: location.albumId == trashId
                ? GalleryTrashContent(
                    onBack: () => ref
                        .read(desktopGalleryLocationProvider.notifier)
                        .open(null, overview: true),
                  )
                : GalleryGridContent(
                    key: ValueKey(
                      'desktop-gallery-content-${location.albumId ?? 'all'}',
                    ),
                    desktop: true,
                    embedded: true,
                    browser: GalleryGridBrowser(
                      albumId: location.albumId,
                      title: title,
                      onBack: () => ref
                          .read(desktopGalleryLocationProvider.notifier)
                          .open(null, overview: true),
                      onOpenImage: (images, index) => showDesktopImageViewer(
                        context,
                        images: images,
                        index: index,
                        libraryName: title,
                        sourceAlbum: isFixedGallery(location.albumId)
                            ? null
                            : location.albumId,
                      ),
                    ),
                  ),
          ),
        ),
      );
    }

    final all = ref.watch(galleryProvider).results;
    final now = DateTime.now();
    final terms = searchTerms(_search.text);
    final summaries = ref.watch(albumSummariesProvider);
    final dateHits = <String?>{};
    if (_date.active) {
      for (final image in all) {
        if (!_date.matches(image.createdAt, now)) continue;
        dateHits
          ..add(null)
          ..addAll(albums.ofImage(image.id));
      }
    }
    final byAlbumId = {for (final album in albums.albums) album.id: album};
    final entries = [
      (
        id: null,
        name: _galleryName(albums, null),
        createdAt: all.firstOrNull?.createdAt ?? 0,
      ),
      for (final id in albums.overviewOrder)
        (
          id: id,
          name: byAlbumId[id]?.name ?? _galleryName(albums, id),
          createdAt: byAlbumId[id]?.createdAt ?? 0,
        ),
    ];
    final activeGroup = albums.group(_group);
    final active =
        _group == AlbumGroupDrag.ungrouped && albums.groups.isNotEmpty
        ? AlbumGroupDrag.ungrouped
        : activeGroup?.id;
    final sidebarPreference = themeSettingsProvider.select(
      (s) => s.galleryGroupSidebar,
    );
    ref.listen(sidebarPreference, (_, _) => _sidebarCollapsed = false);
    final size = MediaQuery.sizeOf(context);
    final sidebar =
        ref.watch(sidebarPreference) &&
        size.width >= 700 &&
        size.height >=
            340 + 240 * MediaQuery.textScalerOf(context).scale(14) / 14;
    final feel = ref.watch(
      themeSettingsProvider.select((s) => s.galleryDragFeel),
    );
    final readOnly = ref.read(appStoresProvider).albums.readOnly;
    final libraries = entries.where((entry) {
      final album = byAlbumId[entry.id];
      final groupId = album?.groupId;
      if (active != null &&
          (album == null || (groupId ?? AlbumGroupDrag.ungrouped) != active)) {
        return false;
      }
      if (isFixedGallery(entry.id)) return true;
      final timeMatch =
          _date.kind == GalleryDateKind.all ||
          dateHits.contains(entry.id) ||
          (summaries[entry.id]!.count == 0 &&
              _date.matches(entry.createdAt, now));
      return timeMatch &&
          searchMatch(
            normalizeSearchText(
              [
                entry.name,
                if (groupId != null) albums.groupName(groupId),
              ].join(' '),
            ),
            terms,
          );
    }).toList();
    final byId = {for (final entry in libraries) entry.id: entry};
    final l = context.l10n;
    void manageGroup() =>
        manageAlbumGroupMembers(context, activeGroup!, albums);
    Widget grid(AlbumGroupDrag? drag) {
      if (libraries.isEmpty) {
        final emptyGroup =
            activeGroup != null &&
            (albums.groupCounts[activeGroup.id] ?? 0) == 0;
        return Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  emptyGroup ? l.albumGroupEmpty : l.desktopNoMatchingGalleries,
                  style: TextStyle(color: context.scheme.outline),
                ),
                if (emptyGroup && !readOnly) ...[
                  const SizedBox(height: 10),
                  FilledButton.tonalIcon(
                    onPressed: manageGroup,
                    icon: const Icon(Icons.playlist_add),
                    label: Text(l.albumGroupMembers),
                  ),
                ],
              ],
            ),
          ),
        );
      }
      return DesktopAlbumReorderGrid(
        key: ValueKey(active),
        ids: [for (final e in libraries) e.id],
        feel: feel,
        onReorder: _reorder,
        groupDrag: drag,
        tile: (id) {
          final album = byAlbumId[id];
          return _GalleryTile(
            key: ValueKey('desktop-library-card-${id ?? 'all'}'),
            albumId: id,
            title: byId[id]!.name,
            detail: l.desktopImageCount(summaries[id]!.count),
            badge: album == null
                ? null
                : AlbumGroupBadge(
                    album: album,
                    group: albums.group(album.groupId),
                    readOnly: readOnly,
                    onTap: () => chooseAlbumGroup(context, album.id),
                  ),
            onTap: () => _open(id),
            onSecondaryTapDown: (details) =>
                _albumMenu.show(context, id, details.globalPosition),
          );
        },
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Material(
        key: const ValueKey('desktop-gallery-libraries'),
        color: context.scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (sidebar && albums.groups.isNotEmpty)
                    IconButton(
                      key: const ValueKey('album-group-sidebar-toggle'),
                      tooltip: l.albumGroupToggle,
                      onPressed: () => setState(
                        () => _sidebarCollapsed = !_sidebarCollapsed,
                      ),
                      icon: Icon(
                        _sidebarCollapsed
                            ? Icons.view_sidebar_outlined
                            : Icons.view_sidebar,
                        size: 20,
                      ),
                    ),
                  Text(
                    l.gallery,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      [
                        if (active != null)
                          activeGroup?.name ?? l.ungroupedAlbums,
                        l.desktopGalleryCount(libraries.length),
                        if (albums.groups.isNotEmpty)
                          l.albumGroupTotal(albums.groups.length),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  if (activeGroup != null && !readOnly)
                    TextButton.icon(
                      key: const ValueKey('album-group-members'),
                      onPressed: manageGroup,
                      icon: const Icon(Icons.playlist_add, size: 18),
                      label: Text(l.albumGroupMembers),
                    ),
                  if (active != null)
                    IconButton(
                      tooltip: l.all,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() => _group = null),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              LayoutBuilder(
                builder: (context, constraints) => Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: math.min(440, constraints.maxWidth),
                      child: TextField(
                        key: const ValueKey('desktop-gallery-search'),
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        decoration: galleryFieldDecoration(context).copyWith(
                          prefixIcon: const Icon(Icons.search, size: 20),
                          hintText: context.l10n.desktopSearchGalleries,
                          suffixIcon: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: context.l10n.desktopClearSearchLabel,
                                  onPressed: () => setState(_search.clear),
                                  icon: const Icon(Icons.close, size: 18),
                                ),
                        ),
                      ),
                    ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          key: _dateAnchor,
                          child: GalleryToolbarButton(
                            key: const ValueKey('desktop-gallery-date'),
                            onPressed: _pickDate,
                            icon: Icons.calendar_month_outlined,
                            label: _date.active
                                ? _date.label(now)
                                : context.l10n.allTimeUi,
                            active: _date.active,
                            dropdown: true,
                          ),
                        ),
                        const GalleryOutputFolderButton(),
                        GalleryToolbarButton(
                          key: const ValueKey('desktop-gallery-create-group'),
                          onPressed: readOnly
                              ? null
                              : () => editAlbumGroup(context),
                          icon: Icons.create_new_folder_outlined,
                          label: context.l10n.newAlbumGroup,
                        ),
                        GalleryToolbarButton(
                          key: const ValueKey('desktop-gallery-create'),
                          onPressed: _createAlbum,
                          icon: Icons.create_new_folder_outlined,
                          label: context.l10n.desktopNewGallery,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (albums.groups.isEmpty) const SizedBox(height: 22),
              Expanded(
                child: albums.groups.isEmpty
                    ? grid(null)
                    : DesktopAlbumGroups(
                        data: albums,
                        active: active,
                        sidebar: sidebar && !_sidebarCollapsed,
                        select: (id) => setState(() => _group = id),
                        grid: grid,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    super.key,
    this.albumId,
    required this.title,
    required this.detail,
    this.badge,
    required this.onTap,
    required this.onSecondaryTapDown,
  });
  final String? albumId;
  final String title, detail;
  final Widget? badge;
  final VoidCallback onTap;
  final GestureTapDownCallback onSecondaryTapDown;
  @override
  Widget build(BuildContext context) => Material(
    color: context.scheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color: context.scheme.outlineVariant.withValues(alpha: .6),
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      onSecondaryTapDown: onSecondaryTapDown,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: AlbumCoverImage(
                albumId: albumId,
                fallbackFit: BoxFit.contain,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  albumId == favoritesId
                      ? Icons.favorite_border
                      : albumId == savedGalleryId
                      ? Icons.download_done
                      : albumId == trashId
                      ? Icons.delete_outline
                      : Icons.folder_outlined,
                  size: 16,
                  color: context.scheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: math.max(
                24.0,
                MediaQuery.textScalerOf(context).scale(11) * 1.5 + 6,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.scheme.outline,
                      ),
                    ),
                  ),
                  if (badge != null) Flexible(flex: 2, child: badge!),
                ],
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    ),
  );
}
