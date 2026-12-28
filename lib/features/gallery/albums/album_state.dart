import 'package:flutter/foundation.dart' show listEquals;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../core/store/app_stores.dart';
import '../../../core/platform/desktop.dart';
import '../../desktop/desktop_library_state.dart';
import '../../../core/store/ui_prefs.dart';
import '../../generate/generation_controller.dart';
import '../gallery_state.dart';
import 'album_models.dart';
import 'album_summary.dart';
import '../temporary_gallery_state.dart';
import '../../generate/canvas_state.dart';

final albumsProvider = NotifierProvider<AlbumsNotifier, AlbumsData>(
  AlbumsNotifier.new,
);

final albumSummariesProvider = Provider<Map<String?, AlbumSummary>>((ref) {
  final albums = ref.watch(albumsProvider);
  final images = ref.watch(galleryProvider.select((state) => state.results));
  final trash = ref.watch(galleryProvider.select((state) => state.trash));
  return Map.unmodifiable({
    ...summarizeAlbums(albums, images),
    favoritesId: (
      count: images.where((r) => r.favorite).length,
      first: null,
      cover: null,
    ),
    savedGalleryId: (
      count: images.where((r) => r.saved).length,
      first: null,
      cover: null,
    ),
    trashId: (count: trash.length, first: null, cover: null),
  });
});

final galleryBrowseAlbumProvider = Provider<String?>((ref) {
  if (ref.watch(desktopModeProvider)) {
    final selection = ref.watch(desktopLibraryProvider);
    final id = selection.albumId;
    if (selection.automatic) return id;
    return ref.watch(albumsProvider).exists(id) ? id : null;
  }
  final id = ref.watch(uiPrefsProvider).galleryBrowseAlbum;
  return id.isEmpty || !ref.watch(albumsProvider).exists(id) ? null : id;
});

final gallerySaveTargetProvider = Provider<GallerySaveTarget>((ref) {
  final temp = ref.watch(temporaryCanvasProvider);
  if (temp != null) {
    final name = ref.watch(
      canvasWorkspaceProvider.select((w) => w.active.name),
    );
    return GallerySaveTarget.temporary(temp, name);
  }
  return ref.watch(permanentGallerySaveTargetProvider);
});

/// A pinned editor may submit to a permanent library while the main view
/// is browsing another canvas's temporary gallery.
final permanentGallerySaveTargetProvider = Provider<GallerySaveTarget>((ref) {
  if (ref.watch(desktopModeProvider)) {
    final selection = ref.watch(desktopLibraryProvider);
    final captured = selection.capture(DateTime.now());
    return selection.automatic ||
            ref.watch(albumsProvider).exists(captured.albumId)
        ? captured
        : const GallerySaveTarget.all();
  }
  final id = ref.watch(uiPrefsProvider).gallerySaveAlbum;
  return id.isEmpty || !ref.watch(albumsProvider).exists(id)
      ? const GallerySaveTarget.all()
      : GallerySaveTarget.album(id);
});

/// 全量结果留在 galleryProvider；这里只派生浏览集合。
final galleryViewProvider = Provider<GalleryState>((ref) {
  final all = ref.watch(galleryProvider);
  final scope = ref.watch(galleryBrowseAlbumProvider);
  final albums = ref.watch(albumsProvider);
  final images = albums.imagesIn(scope, all.results);
  final id = images.any((r) => r.id == all.selectedId)
      ? all.selectedId
      : images.firstOrNull?.id;
  return GalleryState(results: images, selectedId: id);
});

final albumCoverProvider = FutureProvider.autoDispose
    .family<Uint8List?, String>(
      (ref, key) => ref.watch(appStoresProvider).albums.readCover(key),
    );

class GalleryResultPreview {
  const GalleryResultPreview(this.imageId, this.target);
  final String imageId;
  final GallerySaveTarget target;
}

final galleryResultPreviewProvider =
    NotifierProvider<GalleryResultPreviewNotifier, GalleryResultPreview?>(
      GalleryResultPreviewNotifier.new,
    );

/// 后台结果的轻提示；点击查看才打开临时预览，不自动切库。
final gallerySavedNoticeProvider =
    NotifierProvider<GalleryResultPreviewNotifier, GalleryResultPreview?>(
      GalleryResultPreviewNotifier.new,
    );

class GalleryResultPreviewNotifier extends Notifier<GalleryResultPreview?> {
  @override
  GalleryResultPreview? build() => null;
  void show(String id, GallerySaveTarget target) =>
      state = GalleryResultPreview(id, target);
  void clear() => state = null;
}

class AlbumsNotifier extends Notifier<AlbumsData> {
  final _lastSelected = <String, String>{};
  @override
  AlbumsData build() => ref.watch(appStoresProvider).albums.data;
  Set<String> get _live => {
    for (final r in ref.read(galleryProvider).results) r.id,
  };

  /// Created only after the first successful image save. The store serializes
  /// updates, so parallel generations share one date album.
  Future<void> ensureDailyAlbum(String id) async {
    if (!isDailyAlbum(id)) throw ArgumentError.value(id, 'id');
    if (state.exists(id)) return;
    await _edit(
      (d) => d.exists(id)
          ? d
          : d.copyWith(
              albums: [
                GalleryAlbum(
                  id: id,
                  name: dailyAlbumName(id, {for (final a in d.albums) a.name}),
                  createdAt: DateTime.now().millisecondsSinceEpoch,
                ),
                ...d.albums,
              ],
            ),
    );
  }

  Future<void> _edit(
    AlbumsData Function(AlbumsData) change, {
    bool reset = false,
  }) async {
    final store = ref.read(appStoresProvider).albums;
    await store.update(change, reset: reset);
    if (ref.mounted) state = store.data;
  }

  void _validateName(String name, {String? except}) {
    if (name.isEmpty || name.characters.length > 40) {
      throw StateError(l10nNow.galleryNameLength);
    }
    if (name == allPhotosName ||
        name == favoritesName ||
        name == '已保存' ||
        name == l10nNow.statusSaved ||
        name == l10nNow.desktopAllImages ||
        name == l10nNow.favorites ||
        name == l10nNow.trashName ||
        name == trashName ||
        state.albums.any((a) => a.id != except && a.name == name)) {
      throw StateError(l10nNow.galleryNameExists);
    }
  }

  void _validateGroupName(String name, {String? except}) {
    if (name.isEmpty || name.characters.length > 40) {
      throw StateError(l10nNow.albumGroupNameInvalid);
    }
    if (name == allPhotosName ||
        name == favoritesName ||
        name == trashName ||
        name == l10nNow.ungroupedAlbums ||
        state.groups.any((g) => g.id != except && g.name == name)) {
      throw StateError(l10nNow.albumGroupNameExists);
    }
  }

  Future<String> create(String name, {String? groupId}) async {
    name = name.trim();
    _validateName(name);
    final id = ref.read(appStoresProvider).albums.newId();
    await _edit((d) {
      if (d.albums.any((a) => a.name == name)) {
        throw StateError(l10nNow.galleryNameExists);
      }
      if (groupId != null && d.group(groupId) == null) {
        throw StateError(l10nNow.albumGroupDeleted);
      }
      return d.copyWith(
        albums: [
          GalleryAlbum(
            id: id,
            name: name,
            createdAt: DateTime.now().millisecondsSinceEpoch,
            groupId: groupId,
          ),
          ...d.albums,
        ],
      );
    });
    return id;
  }

  Future<String> createGroup(
    String name, {
    int? colorIndex,
    String? moveAlbumId,
  }) async {
    name = name.trim();
    _validateGroupName(name);
    final id = 'grp_${ref.read(appStoresProvider).albums.newId()}';
    await _edit((d) {
      if (d.groups.any((g) => g.name == name)) {
        throw StateError(l10nNow.albumGroupNameExists);
      }
      if (moveAlbumId != null && d.album(moveAlbumId) == null) {
        throw StateError(l10nNow.galleryDeleted);
      }
      return d.copyWith(
        albums: moveAlbumId == null
            ? null
            : [
                for (final a in d.albums)
                  a.id == moveAlbumId ? a.copyWith(groupId: id) : a,
              ],
        groups: [
          AlbumGroup(
            id: id,
            name: name,
            colorIndex: colorIndex,
            createdAt: DateTime.now().millisecondsSinceEpoch,
          ),
          ...d.groups,
        ],
      );
    });
    return id;
  }

  Future<void> renameGroup(String id, String name, {int? colorIndex}) async {
    name = name.trim();
    _validateGroupName(name, except: id);
    await _edit((d) {
      if (d.group(id) == null) throw StateError(l10nNow.albumGroupDeleted);
      if (d.groups.any((g) => g.id != id && g.name == name)) {
        throw StateError(l10nNow.albumGroupNameExists);
      }
      return d.copyWith(
        groups: [
          for (final g in d.groups)
            g.id == id ? g.copyWith(name: name, colorIndex: colorIndex) : g,
        ],
      );
    });
  }

  Future<void> setGroupPinned(String id, bool pinned) => _edit((d) {
    final group = d.group(id);
    if (group == null) throw StateError(l10nNow.albumGroupDeleted);
    if (group.pinned == pinned) return d;
    return d.copyWith(
      groups: [
        for (final g in d.groups) g.id == id ? g.copyWith(pinned: pinned) : g,
      ],
    );
  });

  // Apply only the checkboxes the user changed, in a single store update.
  Future<void> editGroupMembers(
    String id, {
    required Set<String> add,
    required Set<String> remove,
  }) => _edit((d) {
    if (d.group(id) == null) throw StateError(l10nNow.albumGroupDeleted);
    if (add.isEmpty && remove.isEmpty) return d;
    return d.copyWith(
      albums: [
        for (final a in d.albums)
          if (add.contains(a.id))
            a.copyWith(groupId: id)
          else if (a.groupId == id && remove.contains(a.id))
            a.copyWith(clearGroup: true)
          else
            a,
      ],
    );
  });

  Future<void> deleteGroup(String id) async {
    await _edit((d) => d.deleteGroup(id));
    if (!ref.mounted) return;
    final collapsed = ref.read(uiPrefsProvider).collapsedAlbumGroups;
    if (collapsed.contains(id)) {
      ref
          .read(uiPrefsProvider.notifier)
          .patch(
            (p) => p.copyWith(
              collapsedAlbumGroups: {...p.collapsedAlbumGroups}..remove(id),
            ),
          );
    }
  }

  Future<int> setAlbumsGroup(Set<String> albumIds, String? groupId) async {
    var changed = 0;
    await _edit((d) {
      if (groupId != null && d.group(groupId) == null) {
        throw StateError(l10nNow.albumGroupDeleted);
      }
      changed = d.albums
          .where((a) => albumIds.contains(a.id) && a.groupId != groupId)
          .length;
      return d.setAlbumsGroup(albumIds, groupId);
    });
    return changed;
  }

  Future<void> reorderGroups(List<String> order) =>
      _edit((d) => d.reorderGroups(order));

  Future<void> moveTo(String albumId, String targetId) => _edit((data) {
    final albums = data.albums.toList();
    final from = albums.indexWhere((album) => album.id == albumId);
    final to = albums.indexWhere((album) => album.id == targetId);
    if (from < 0 || to < 0 || from == to) return data;
    albums.insert(to, albums.removeAt(from));
    return data.copyWith(albums: albums);
  });

  /// Apply a drag only to slots that participated in it. Keep newer albums,
  /// renames, covers and other edits made while saving or before undo.
  Future<bool> reorderVisible(List<String> before, List<String> after) async {
    final participants = before.toSet();
    if (participants.length != before.length ||
        before.length != after.length ||
        !participants.containsAll(after) ||
        after.toSet().length != after.length) {
      throw ArgumentError('Invalid album order');
    }
    var applied = false;
    await _edit((data) {
      final order = data.overviewOrder;
      final present = order.where(participants.contains).toSet();
      final previous = before.where(present.contains).toList();
      final next = after.where(present.contains).toList();
      if (!listEquals(present.toList(), previous) ||
          listEquals(previous, next)) {
        return data;
      }
      var i = 0;
      applied = true;
      return data.withOverviewOrder([
        for (final id in order)
          if (present.contains(id)) next[i++] else id,
      ]);
    });
    return applied;
  }

  Future<void> rename(String id, String name) async {
    if (isFixedGallery(id)) throw StateError(l10nNow.galleryFixedRename);
    name = name.trim();
    _validateName(name, except: id);
    await _edit((d) {
      if (!d.exists(id)) throw StateError(l10nNow.galleryDeleted);
      if (d.albums.any((a) => a.id != id && a.name == name)) {
        throw StateError(l10nNow.galleryNameExists);
      }
      return d.copyWith(
        albums: [
          for (final a in d.albums) a.id == id ? a.copyWith(name: name) : a,
        ],
      );
    });
  }

  Future<bool> delete(
    String id, {
    bool Function(AlbumsData current)? canDelete,
  }) async {
    if (isFixedGallery(id)) throw StateError(l10nNow.galleryFixedDelete);
    var accepted = true;
    await _edit((d) {
      if (canDelete?.call(d) == false) {
        accepted = false;
        return d;
      }
      return d.deleteAlbum(id);
    });
    if (!accepted || !ref.mounted) return accepted;
    final prefs = ref.read(uiPrefsProvider);
    if (prefs.galleryBrowseAlbum == id) browse(null);
    if (prefs.gallerySaveAlbum == id) setSave(null);
    _lastSelected.remove(id);
    return true;
  }

  void browse(String? id, {bool alsoSave = false}) {
    if (!state.exists(id)) throw StateError(l10nNow.galleryDeleted);
    if (ref.read(desktopModeProvider)) {
      ref.read(desktopLibraryProvider.notifier).choose(id);
    }
    final savedScope = ref.read(uiPrefsProvider).galleryBrowseAlbum;
    final old = savedScope.isEmpty || !state.exists(savedScope)
        ? null
        : savedScope;
    final all = ref.read(galleryProvider);
    final oldImages = all.results.where((r) => state.contains(old, r.id));
    final selected = oldImages.any((r) => r.id == all.selectedId)
        ? all.selectedId
        : oldImages.firstOrNull?.id;
    if (selected != null) _lastSelected[old ?? ''] = selected;
    final images = ref
        .read(galleryProvider)
        .results
        .where((r) => state.contains(id, r.id));
    final candidate = selected != null && state.contains(id, selected)
        ? selected
        : _lastSelected[id ?? ''];
    final next = images.any((r) => r.id == candidate)
        ? candidate
        : images.firstOrNull?.id;
    ref.read(generationProvider.notifier).select(null);
    ref.read(galleryResultPreviewProvider.notifier).clear();
    ref
        .read(uiPrefsProvider.notifier)
        .patch(
          (p) => p.copyWith(
            galleryBrowseAlbum: id ?? '',
            gallerySaveAlbum: alsoSave ? id ?? '' : null,
          ),
        );
    ref.read(galleryProvider.notifier).select(next);
  }

  void setSave(String? id) {
    if (!state.exists(id)) throw StateError(l10nNow.galleryDeleted);
    if (ref.read(desktopModeProvider)) {
      browse(id, alsoSave: true);
      return;
    }
    ref
        .read(uiPrefsProvider.notifier)
        .patch((p) => p.copyWith(gallerySaveAlbum: id ?? ''));
  }

  GalleryImportOrigin origin(String imageId) {
    final savedScope = ref.read(uiPrefsProvider).galleryBrowseAlbum;
    final scope = savedScope.isEmpty || !state.exists(savedScope)
        ? null
        : savedScope;
    return GalleryImportOrigin(
      imageId: imageId,
      albumId: state.contains(scope, imageId) ? scope : null,
    );
  }

  List<GalleryAlbum> importCandidates(GalleryImportOrigin origin) {
    if (!_live.contains(origin.imageId)) return const [];
    return state.albums
        .where(
          (a) =>
              state.contains(a.id, origin.imageId) &&
              (origin.albumId == null || origin.albumId == a.id),
        )
        .toList();
  }

  String? applyImportChoice(
    GalleryImportOrigin? origin,
    ImportAlbumChoice choice, {
    bool canBrowse = true,
  }) {
    if (!choice.enabled || origin == null || choice.target == null) return null;
    if (!canBrowse) return l10nNow.imageImportAlbumEditing;
    final candidates = importCandidates(origin);
    final id = choice.target!.albumId;
    final allowed =
        _live.contains(origin.imageId) &&
        (id == null
            ? origin.albumId == null && candidates.isEmpty
            : candidates.any((a) => a.id == id));
    if (!allowed) return l10nNow.imageImportAlbumUnavailable;
    browse(id, alsoSave: choice.alsoSave);
    return [
      l10nNow.imageImportBrowseGallery(state.name(id)),
      if (choice.alsoSave) l10nNow.imageImportSaveHere,
    ].join(' · ');
  }

  Future<AlbumChange> organize(
    Set<String> images,
    Set<String> targets, {
    Set<String>? sources,
  }) async {
    late AlbumChange change;
    await _edit((d) {
      final live = images.intersection(_live);
      final next = d.organize(live, targets, sources: sources);
      change = AlbumChange(d, next, live);
      return next;
    });
    return change;
  }

  Future<void> undo(AlbumChange change) => _edit((d) => change.undo(d, _live));

  Future<GalleryTransferChange> transfer(
    Set<String> images,
    Set<String> targets, {
    required bool copy,
    String? sourceAlbum,
  }) async {
    if (targets.isEmpty || (!copy && targets.length != 1)) {
      throw StateError(l10nNow.gallerySelectTarget);
    }
    if (copy) {
      return GalleryTransferChange.copied(
        await ref
            .read(galleryProvider.notifier)
            .copyResults(images, targets, sourceAlbum: sourceAlbum),
      );
    }
    final target = targets.single;
    late AlbumChange change;
    await _edit((d) {
      if (!d.exists(target) || !d.exists(sourceAlbum)) {
        throw StateError(l10nNow.galleryGone);
      }
      if (target == sourceAlbum) {
        throw StateError(l10nNow.chooseDifferentAlbums);
      }
      final live = images
          .intersection(_live)
          .where((id) => d.contains(sourceAlbum, id))
          .toSet();
      final memberships = {...d.memberships};
      for (final id in live) {
        final albums = {...d.ofImage(id)};
        // Moving keeps the image identity. Copying above creates new identities.
        sourceAlbum == null ? albums.clear() : albums.remove(sourceAlbum);
        albums.add(target);
        memberships[id] = albums;
      }
      final next = d.copyWith(memberships: memberships);
      change = AlbumChange(d, next, live);
      return next;
    });
    return GalleryTransferChange.moved(change);
  }

  Future<void> placeCopies(
    Map<String, String> destinations, {
    required Set<String> sources,
    required String? sourceAlbum,
  }) => _edit((d) {
    if (!d.exists(sourceAlbum) ||
        !destinations.values.every(d.exists) ||
        !sources.every(
          (id) => _live.contains(id) && d.contains(sourceAlbum, id),
        ) ||
        !destinations.keys.every(_live.contains)) {
      throw StateError(l10nNow.galleryCopyChanged);
    }
    return d.copyWith(
      memberships: {
        ...d.memberships,
        for (final e in destinations.entries) e.key: {e.value},
      },
    );
  });

  Future<void> undoTransfer(GalleryTransferChange change) async {
    if (change.memberships case final AlbumChange memberships) {
      await undo(memberships);
    } else {
      final deleted = await ref
          .read(galleryProvider.notifier)
          .deleteResultsVerified(change.copiedIds.toList());
      if (ref.mounted &&
          change.copiedIds.difference(deleted).any(_live.contains)) {
        throw StateError(l10nNow.galleryCopiesRemain);
      }
    }
  }

  Future<void> removeImages(Set<String> ids) =>
      _edit((d) => d.removeImages(ids));

  Future<void> clearAll() async {
    await _edit((_) => AlbumsData(), reset: true);
    if (!ref.mounted) return;
    _lastSelected.clear();
    ref.read(galleryResultPreviewProvider.notifier).clear();
    ref
        .read(uiPrefsProvider.notifier)
        .patch((p) => p.copyWith(galleryBrowseAlbum: '', gallerySaveAlbum: ''));
  }

  Future<void> setCover(
    String? id,
    Uint8List? png, {
    String? sourceImageId,
  }) async {
    if (isFixedGallery(id)) throw StateError(l10nNow.galleryFixedCover);
    final store = ref.read(appStoresProvider).albums;
    await store.setCover(
      id,
      png,
      sourceImageId: sourceImageId,
      imageExists: (image) => ref.mounted && _live.contains(image),
    );
    if (ref.mounted) state = store.data;
  }
}
