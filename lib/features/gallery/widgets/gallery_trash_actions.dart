import '../../../l10n/l10n.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/store/app_stores.dart';
import '../../generate/widgets/common.dart' show confirmDialog, hintSnack;
import '../gallery_state.dart';

Future<int> restoreGalleryTrash(
  BuildContext context,
  Iterable<String> ids,
) async {
  final gallery = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(galleryProvider.notifier);
  try {
    final count = await gallery.restoreTrash(ids.toList());
    if (context.mounted) {
      hintSnack(context, context.l10n.restoredN(count), icon: Icons.restore);
    }
    return count;
  } catch (error) {
    if (context.mounted) {
      hintSnack(
        context,
        error is StateError
            ? error.message.toString()
            : context.l10n.galleryTrashRestoreFailed,
        icon: Icons.error_outline,
      );
    }
    return 0;
  }
}

Future<Set<String>> moveGalleryImagesToTrash(
  BuildContext context,
  List<String> ids,
) async {
  final gallery = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(galleryProvider.notifier);
  final history = ids.isNotEmpty && ids.every((id) => id.startsWith('history_'));
  final moved = await gallery.deleteResults(ids);
  if (context.mounted) {
    hintSnack(
      context,
      moved.isEmpty
          ? context.l10n.galleryDeleteFailedKept
          : history ? '已移除 ${moved.length} 条生图历史' : context.l10n.movedNToTrash(moved.length),
      icon: Icons.delete_outline,
      actionLabel: moved.isEmpty ? null : context.l10n.undo,
      onAction: moved.isEmpty
          ? null
          : () => unawaited(restoreGalleryTrash(context, moved)),
    );
  }
  return moved;
}

Future<Set<String>> purgeGalleryTrash(
  BuildContext context,
  Iterable<String> ids,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final want = ids.toSet();
  final present = container
      .read(galleryProvider)
      .trash
      .where((t) => want.contains(t.image.id))
      .map((t) => t.image.id)
      .toList();
  if (present.isEmpty) return {};
  if (!await confirmDialog(
        context,
        title: context.l10n.deleteNForeverQ(present.length),
        message: l10nNow
            .desktopPermanentlyDeleteTheOriginalsGenerationSettingsAndApp,
        confirmLabel: context.l10n.deleteForever,
      ) ||
      !context.mounted) {
    return {};
  }
  try {
    final removed = await container
        .read(galleryProvider.notifier)
        .purgeTrash(present);
    if (context.mounted) {
      hintSnack(
        context,
        [
          context.l10n.galleryPurged(removed.length),
          if (removed.length < present.length) context.l10n.galleryRestInTrash,
        ].join(' · '),
        icon: Icons.delete_forever_outlined,
      );
    }
    return removed;
  } catch (_) {
    if (context.mounted) {
      hintSnack(
        context,
        l10nNow.desktopCleanupIsIncompleteCheckYourDiskAndTry,
        icon: Icons.error_outline,
      );
    }
    return {};
  }
}

Future<void> showGalleryTrashMenu(BuildContext context, Offset position) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
  final local = overlay.globalToLocal(position);
  final choice = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(
      local & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: [
      PopupMenuItem(value: 'restore', child: Text(l10nNow.restoreAll)),
      PopupMenuItem(value: 'purge', child: Text(l10nNow.emptyTrash)),
    ],
  );
  if (!context.mounted || choice == null) return;
  final ids = container
      .read(galleryProvider)
      .libraryTrash
      .map((t) => t.image.id)
      .toList();
  if (choice == 'restore') {
    await restoreGalleryTrash(context, ids);
  } else {
    await purgeGalleryTrash(context, ids);
  }
}

Future<void> toggleGalleryFavorite(BuildContext context, String id) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final image = container
      .read(galleryProvider)
      .results
      .where((r) => r.id == id)
      .firstOrNull;
  if (image == null) return;
  final on = !image.favorite;
  final temp = container.read(appStoresProvider).temporaryGallery;
  final gallery = container.read(galleryProvider.notifier);
  try {
    if (temp.contains(id)) {
      await gallery.retainTemporary(id, favorite: on);
    } else {
      gallery.setFavorite(id, on);
    }
    await container.read(appStoresProvider).gallery.flushIndex();
  } catch (_) {
    if (context.mounted) {
      hintSnack(
        context,
        l10nNow.desktopCouldNotSaveFavoritesCheckYourDiskAnd,
        icon: Icons.error_outline,
      );
    }
    return;
  }
  if (!context.mounted) return;
  hintSnack(
    context,
    on ? context.l10n.favorited : context.l10n.unfavoritedSnack,
    icon: on ? Icons.favorite : Icons.favorite_border,
    actionLabel: on ? null : context.l10n.undo,
    onAction: on
        ? null
        : () {
            if (temp.contains(id)) {
              unawaited(
                gallery.retainTemporary(id, favorite: true).catchError((
                  Object e,
                ) {
                  if (context.mounted) {
                    hintSnack(
                      context,
                      context.l10n.galleryFavoriteRestoreFailed(e.toString()),
                    );
                  }
                }),
              );
              return;
            }
            gallery.setFavorite(id, true);
            unawaited(
              container
                  .read(appStoresProvider)
                  .gallery
                  .flushIndex()
                  .catchError((Object _) {}),
            );
          },
  );
}
