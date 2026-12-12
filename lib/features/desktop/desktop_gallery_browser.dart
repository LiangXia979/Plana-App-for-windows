import 'dart:async';
import '../generate/widgets/common.dart' show hintSnack;
import '../../l10n/l10n.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/ui_prefs.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_settings.dart';
import 'desktop_album_reorder_grid.dart';
import '../gallery/albums/album_state.dart';
import '../gallery/albums/album_models.dart';
import '../gallery/widgets/gallery_trash_content.dart';
import '../gallery/albums/album_ui.dart' show AlbumCoverImage, showAlbumName;
import '../gallery/gallery_date_filter.dart';
import '../gallery/gallery_search.dart';
import '../gallery/temporary_gallery_state.dart';
import '../gallery/widgets/gallery_date_sheet.dart';
import '../gallery/widgets/gallery_grid_sheet.dart';
import '../gallery/widgets/gallery_output_folder_button.dart';
import '../gallery/widgets/gallery_toolbar_button.dart';
import '../gallery/gallery_state.dart' show galleryProvider;
import '../generate/generation_controller.dart';
import 'desktop_album_groups.dart';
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
  final _searchFocus = FocusNode();
  final _dateAnchor = GlobalKey();
  var _date = const GalleryDateFilter.all();
  final _albumMenu = DesktopAlbumMenuController();
  @override
  bool get wantKeepAlive => true;
  @override
  void dispose() {
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _open(String? albumId) {
    if (albumId == null) {
      unawaited(ref.read(galleryProvider.notifier).refreshSharedWorks());
    }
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
    final id = await showAlbumName(context);
    if (id == null || !mounted) return;
    // Returning to the overview must also reveal the newly created library,
    // even if its name or creation date does not match the previous filters.
    _clearFilters();
    _open(id);
  }

  void _clearFilters() {
    setState(() {
      _search.clear();
      _date = const GalleryDateFilter.all();
    });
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

    final all = ref.watch(libraryImagesProvider);
    final library = ref.watch(desktopLibraryProvider);
    final temporary = ref.watch(temporaryCanvasProvider) != null;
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
    final collapsed = ref.watch(
      uiPrefsProvider.select((p) => p.collapsedAlbumGroups),
    );
    final entries = [
      (
        id: null,
        name: _galleryName(albums, null),
        createdAt: all.firstOrNull?.createdAt ?? 0,
      ),
      for (final id in albums.overviewOrder)
        (
          id: id,
          name: _galleryName(albums, id),
          createdAt: albums.album(id)?.createdAt ?? 0,
        ),
    ];
    final titles = <String?, String>{};
    var matchCount = 0;
    for (final entry in entries) {
      final groupId = albums.album(entry.id)?.groupId;
      if (terms.isEmpty && collapsed.contains(groupId)) continue;
      final fixed = isFixedGallery(entry.id);
      final timeMatch =
          fixed ||
          !_date.active ||
          dateHits.contains(entry.id) ||
          (summaries[entry.id]!.count == 0 &&
              _date.matches(entry.createdAt, now));
      final searchable = groupId == null
          ? entry.name
          : '${entry.name} ${albums.groupName(groupId)}';
      final matches =
          timeMatch && searchMatch(normalizeSearchText(searchable), terms);
      if (matches) matchCount++;
      // Fixed destinations stay available even when no album name matches.
      if (fixed || matches) titles[entry.id] = entry.name;
    }

    final overview = Padding(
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
                  Text(
                    context.l10n.gallery,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      matchCount == 0
                          ? context.l10n.desktopNoMatchingGalleries
                          : context.l10n.desktopGalleryCount(matchCount),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  if (_date.active)
                    TextButton.icon(
                      onPressed: _clearFilters,
                      icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                      label: Text(context.l10n.desktopClearFilters),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              LayoutBuilder(
                builder: (context, constraints) => Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: math.min(440, constraints.maxWidth),
                      child: TextField(
                        key: const ValueKey('desktop-gallery-search'),
                        controller: _search,
                        focusNode: _searchFocus,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          isDense: true,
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
                          onPressed: () => editAlbumGroup(context),
                          icon: Icons.create_new_folder_outlined,
                          label: context.l10n.newAlbumGroup,
                        ),
                        GalleryToolbarButton(
                          key: const ValueKey('desktop-gallery-create'),
                          onPressed: _createAlbum,
                          icon: Icons.photo_album_outlined,
                          label: context.l10n.desktopNewGallery,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (albums.groups.isNotEmpty)
                DesktopAlbumGroups(data: albums)
              else
                const SizedBox(height: 22),
              Expanded(
                child: DesktopAlbumReorderGrid(
                  ids: titles.keys.toList(),
                  feel: ref.watch(
                    themeSettingsProvider.select((s) => s.galleryDragFeel),
                  ),
                  onReorder: _reorder,
                  tile: (id) => _GalleryTile(
                    key: ValueKey('desktop-library-card-${id ?? 'all'}'),
                    albumId: id,
                    active: !temporary && id == library.albumId,
                    title: titles[id]!,
                    detail: [
                      context.l10n.desktopImageCount(summaries[id]!.count),
                      if (albums.album(id)?.groupId case final group?)
                        albums.groupName(group),
                    ].join(' · '),
                    onTap: () => _open(id),
                    onMenu:
                        id == favoritesId ||
                            id == savedGalleryId ||
                            (id == trashId && summaries[id]!.count == 0)
                        ? null
                        : (point) => _albumMenu.show(context, id, point),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Focus(
      autofocus: true,
      skipTraversal: true,
      onKeyEvent: (_, event) => handleGalleryFind(event, _searchFocus, _search)
          ? KeyEventResult.handled
          : KeyEventResult.ignored,
      child: overview,
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    super.key,
    this.albumId,
    required this.active,
    required this.title,
    required this.detail,
    required this.onTap,
    required this.onMenu,
  });
  final String? albumId;
  final bool active;
  final String title, detail;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;
  @override
  Widget build(BuildContext context) => Material(
    color: context.scheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color: active
            ? context.scheme.primary
            : context.scheme.outlineVariant.withValues(alpha: .6),
        width: active ? 2 : 1,
      ),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      onSecondaryTapDown: onMenu == null
          ? null
          : (details) => onMenu!(details.globalPosition),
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
            const SizedBox(height: 6),
            Row(
              children: [
                if (active) ...[
                  Tooltip(
                    message: context.l10n.guideCurrentGallery,
                    child: Icon(
                      Icons.folder_open,
                      size: 18,
                      color: context.scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(
                        message: title,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onMenu != null)
                  IconButton(
                    key: ValueKey('desktop-library-menu-${albumId ?? 'all'}'),
                    tooltip: context.l10n.more,
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final card = context.findRenderObject() as RenderBox;
                      onMenu!(
                        card.localToGlobal(card.size.bottomRight(Offset.zero)),
                      );
                    },
                    icon: const Icon(Icons.more_horiz, size: 20),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
