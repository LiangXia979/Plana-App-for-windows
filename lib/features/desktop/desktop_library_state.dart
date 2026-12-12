import 'dart:async';

import '../../l10n/l10n.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import '../gallery/albums/album_models.dart';
export '../../core/store/date_album.dart';

class DesktopLibrarySelection {
  const DesktopLibrarySelection({this.choice = ''});

  final String choice;
  GallerySaveTarget get target => albumId == null
      ? const GallerySaveTarget.all()
      : GallerySaveTarget.album(albumId!);
  String? get albumId => choice.isEmpty ? null : choice;
}

final desktopLibraryProvider =
    NotifierProvider<DesktopLibraryNotifier, DesktopLibrarySelection>(
      DesktopLibraryNotifier.new,
    );

class DesktopLibraryNotifier extends Notifier<DesktopLibrarySelection> {
  @override
  DesktopLibrarySelection build() {
    final stored = ref.read(prefsStoreProvider).get('desktop_gallery_choice');
    final choice =
        stored == 'auto' ||
            isFixedGallery(stored) ||
            !ref.read(appStoresProvider).albums.data.exists(stored)
        ? null
        : stored;
    return DesktopLibrarySelection(choice: choice ?? '');
  }

  void choose(String? albumId) {
    if (isFixedGallery(albumId)) throw StateError('收藏与回收站不能作为生成保存目标');
    final choice = albumId ?? '';
    state = DesktopLibrarySelection(choice: choice);
    unawaited(
      ref
          .read(prefsStoreProvider)
          .write(key: 'desktop_gallery_choice', value: choice),
    );
  }
}

String desktopLibraryLabel(
  DesktopLibrarySelection selection,
  AlbumsData albums, [
  AppLocalizations? strings,
]) {
  return albums.name(selection.albumId, strings);
}
