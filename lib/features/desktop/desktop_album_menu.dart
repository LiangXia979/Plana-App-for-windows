import 'desktop_album_groups.dart';
import '../../l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import '../../core/theme/app_theme.dart';
import '../gallery/albums/album_cover_dialog.dart';
import '../gallery/albums/album_deletion.dart';
import '../gallery/albums/album_state.dart';
import '../gallery/albums/album_models.dart';
import '../gallery/widgets/gallery_trash_actions.dart';
import '../gallery/albums/album_ui.dart' show albumError, showAlbumName;
import '../gallery/gallery_state.dart';
import '../generate/generation_controller.dart';
import '../generate/widgets/common.dart' show confirmDialog, hintSnack;
import 'desktop_library_state.dart';

enum _AlbumAction { rename, cover, move, delete }

/// One management flow for the overview and the library picker. Opening this
/// menu, renaming, and choosing a cover never selects a different library.
class DesktopAlbumMenuController {
  bool _busy = false;

  Future<void> show(
    BuildContext context,
    String? albumId,
    Offset position,
  ) async {
    if (_busy || albumId == favoritesId || albumId == savedGalleryId) return;
    if (albumId == trashId) {
      await showGalleryTrashMenu(context, position);
      return;
    }
    _busy = true;
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final readOnly = container.read(appStoresProvider).albums.readOnly;
      final canRename = albumId != null && !readOnly;
      final canDelete =
          !readOnly &&
          (albumId != null ||
              container.read(galleryProvider).results.isNotEmpty);
      final overlay =
          Navigator.of(context).overlay!.context.findRenderObject()
              as RenderBox;
      final local = overlay.globalToLocal(position);
      final action = await showMenu<_AlbumAction>(
        context: context,
        position: RelativeRect.fromRect(
          Rect.fromLTWH(local.dx, local.dy, 0, 0),
          Offset.zero & overlay.size,
        ),
        items: [
          PopupMenuItem(
            key: const ValueKey('desktop-library-rename'),
            value: _AlbumAction.rename,
            enabled: canRename,
            child: ListTile(
              enabled: canRename,
              leading: const Icon(Icons.edit_outlined),
              title: Text(l10nNow.rename),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
          PopupMenuItem(
            key: const ValueKey('desktop-library-cover'),
            value: _AlbumAction.cover,
            enabled: !readOnly,
            child: ListTile(
              enabled: !readOnly,
              leading: const Icon(Icons.image_outlined),
              title: Text(l10nNow.desktopCustomCover),
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
          if (canRename)
            PopupMenuItem(
              key: const ValueKey('desktop-library-group'),
              value: _AlbumAction.move,
              child: ListTile(
                leading: const Icon(Icons.drive_file_move_outlined),
                title: Text(context.l10n.moveToGroup),
                contentPadding: EdgeInsets.zero,
                dense: true,
              ),
            ),
          PopupMenuItem(
            key: const ValueKey('desktop-library-delete'),
            value: _AlbumAction.delete,
            enabled: canDelete,
            child: ListTile(
              enabled: canDelete,
              leading: const Icon(Icons.delete_outline),
              title: Text(
                albumId == null
                    ? context.l10n.galleryExportClearAll
                    : context.l10n.delete,
              ),
              iconColor: canDelete ? context.scheme.error : null,
              textColor: canDelete ? context.scheme.error : null,
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ),
        ],
      );
      if (action == null || !context.mounted) return;
      switch (action) {
        case _AlbumAction.rename:
          final album = container.read(albumsProvider).album(albumId);
          if (album != null) await showAlbumName(context, album: album);
        case _AlbumAction.cover:
          await showAlbumCoverDialog(context, albumId: albumId);
        case _AlbumAction.move:
          if (albumId != null) await chooseAlbumGroup(context, albumId);
        case _AlbumAction.delete:
          await _deleteAlbum(context, container, albumId);
      }
    } catch (error) {
      if (context.mounted) albumError(context, error);
    } finally {
      _busy = false;
    }
  }

  Future<void> _deleteAlbum(
    BuildContext context,
    ProviderContainer container,
    String? albumId,
  ) async {
    bool hasGeneration() => container
        .read(generationProvider)
        .jobs
        .any((job) => albumId == null || job.galleryTarget.albumId == albumId);
    if (hasGeneration()) {
      hintSnack(
        context,
        l10nNow.desktopWaitForGenerationToFinishBeforeDeletingThis,
      );
      return;
    }
    if (albumId == null) {
      final ids = container
          .read(galleryProvider)
          .results
          .map((r) => r.id)
          .toList();
      if (ids.isEmpty) return;
      final confirmed = await confirmDialog(
        context,
        title: l10nNow.desktopClearAllImages,
        message: context.l10n.galleryClearAllBody(ids.length),
        confirmLabel: context.l10n.galleryExportClearAll,
      );
      if (!confirmed || !context.mounted) return;
      if (hasGeneration()) {
        hintSnack(
          context,
          l10nNow.desktopImagesWereKeptBecauseGenerationIsStillRunning,
        );
        return;
      }
      final deleted = await container
          .read(galleryProvider.notifier)
          .deleteResultsVerified(ids);
      if (!context.mounted) return;
      final stores = container.read(appStoresProvider);
      await stores.gallery.flushIndex();
      await stores.albums.idle;
      if (!context.mounted) return;
      final failed = ids.length - deleted.length;
      hintSnack(
        context,
        failed == 0
            ? context.l10n.galleryClearedCount(deleted.length)
            : context.l10n.galleryClearFailed(deleted.length, failed),
        icon: failed == 0 ? Icons.check_circle_outline : Icons.error_outline,
      );
      return;
    }
    final albums = container.read(albumsProvider);
    if (!albums.exists(albumId)) return;
    final plan = AlbumDeletionPlan.capture(
      albumId: albumId,
      albums: albums,
      images: container.read(galleryProvider).results,
    );
    final confirmed = await confirmDialog(
      context,
      title: context.l10n.deleteAlbumQ(albums.name(albumId, context.l10n)),
      message: [
        context.l10n.galleryDeleteContents(plan.imageIds.length),
        if (plan.exclusiveIds.isNotEmpty)
          context.l10n.galleryDeleteExclusive(plan.exclusiveIds.length),
        if (plan.sharedIds.isNotEmpty)
          context.l10n.galleryKeepShared(plan.sharedIds.length),
        if (plan.imageIds.isEmpty) context.l10n.galleryDeleteEmpty,
        context.l10n.cantUndoShort,
      ].join('\n\n'),
      confirmLabel: context.l10n.desktopDeleteGallery,
    );
    if (!confirmed || !context.mounted) return;
    final result = await deleteGalleryAlbum(container, plan);
    if (!context.mounted) return;
    if (!result.albumDeleted) {
      final reason = switch (result.status) {
        AlbumDeletionStatus.generationPending => context.l10n.galleryDeleteBusy,
        AlbumDeletionStatus.contentsChanged =>
          context.l10n.galleryDeleteChanged,
        AlbumDeletionStatus.filesRemain =>
          context.l10n.galleryDeleteFilesRemain,
        AlbumDeletionStatus.deleted => '',
      };
      hintSnack(
        context,
        result.deletedIds.isEmpty
            ? reason
            : context.l10n.galleryDeletedReason(
                result.deletedIds.length,
                reason,
              ),
        icon: Icons.error_outline,
      );
      return;
    }
    final selected = container.read(desktopLibraryProvider);
    if (!selected.automatic && selected.albumId == albumId) {
      container.read(desktopLibraryProvider.notifier).choose(null);
      container.read(generationProvider.notifier).select(null);
      container.read(galleryResultPreviewProvider.notifier).clear();
    }
    hintSnack(
      context,
      plan.sharedIds.isEmpty
          ? context.l10n.galleryDeletedWithImages(result.deletedIds.length)
          : context.l10n.galleryDeletedWithShared(
              result.deletedIds.length,
              plan.sharedIds.length,
            ),
    );
  }
}
