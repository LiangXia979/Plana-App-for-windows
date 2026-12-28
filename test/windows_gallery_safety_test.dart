import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/storage_settings.dart';
import 'package:plana_app/features/desktop/desktop_library_state.dart';
import 'package:plana_app/features/gallery/albums/album_models.dart';
import 'package:plana_app/features/gallery/albums/album_state.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/temporary_gallery_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bytes = Uint8List.fromList(
    img.encodePng(img.Image(width: 8, height: 6)),
  );
  late Directory root;
  late AppStores stores;
  late ProviderContainer c;
  late GalleryNotifier gallery;
  late AlbumsNotifier albums;
  const day = 'day_2026-12-28';
  const date = '2026-12-28';

  Future<void> open() async {
    stores = await AppStores.open(rootOverride: root);
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
      ],
    );
    gallery = c.read(galleryProvider.notifier);
    albums = c.read(albumsProvider.notifier);
    await c.read(storageSettingsProvider.future);
  }

  Future<void> close() async {
    await stores.flushForExit();
    c.dispose();
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('plana_gallery_safety_');
    await open();
  });
  tearDown(() async {
    await close();
    expect(root.parent.absolute.path, Directory.systemTemp.absolute.path);
    await root.delete(recursive: true);
  });

  Future<ResultImage> save([String? album]) => gallery.addResultToGallery(
    bytes: bytes,
    width: 8,
    height: 6,
    seed: 7,
    target: album == null
        ? const GallerySaveTarget.all()
        : GallerySaveTarget.album(album),
  );
  Future<void> cap(int value) async {
    await c
        .read(storageSettingsProvider.notifier)
        .patch((s) => s.copyWith(galleryCap: value));
    await gallery.enforceCap();
  }

  List<String> live() =>
      c.read(galleryProvider).results.map((r) => r.id).toList();
  List<String> trash() =>
      c.read(galleryProvider).trash.map((t) => t.image.id).toList();

  test(
    'cap retains favorites, saved flags and custom memberships, including shared dates',
    () async {
      final custom = await albums.create(date);
      final member = await save(custom);
      final shared = await save(day);
      await albums.organize({shared.id}, {custom});
      final favorite = await save();
      gallery.setFavorite(favorite.id, true);
      final collected = await save();
      await gallery.markSaved([collected.id], individual: false);
      final individual = await save();
      c.read(temporaryOptionsProvider.notifier).update(collectSaved: false);
      await gallery.markSaved([individual.id]);
      expect(c.read(galleryProvider).results.first.saved, isFalse);
      expect(c.read(galleryProvider).results.first.savedIndividually, isTrue);
      final pastDate = await save(day);
      final unfiled = await save();
      final recent = await save();
      final oldOrder = live();
      final file = (await stores.desktopOutput.locateOriginal(pastDate))!;
      await cap(1);
      expect(live(), [
        recent.id,
        individual.id,
        collected.id,
        favorite.id,
        shared.id,
        member.id,
      ]);
      expect(trash(), [unfiled.id, pastDate.id]);
      expect(await stores.gallery.readImage(pastDate.id), bytes);
      expect(file.existsSync(), isTrue);
      await close();
      await open();
      expect(trash(), [unfiled.id, pastDate.id]);
      await cap(0);
      expect(await gallery.restoreTrash(trash()), 2);
      expect(live(), oldOrder);
      expect(c.read(albumsProvider).ofImage(pastDate.id), {day});
      expect(file.existsSync(), isTrue);
      expect(c.read(albumsProvider).ofImage(shared.id), contains(custom));
    },
  );

  test(
    'cap protects images explicitly transferred from a temporary gallery',
    () async {
      await stores.temporaryGallery.open();
      try {
        final old = await gallery.addResultToGallery(
          bytes: bytes,
          width: 8,
          height: 6,
          seed: 9,
          target: const GallerySaveTarget.temporary('canvas-1', 'Test'),
        );
        await gallery.retainTemporary(
          old.id,
          destination: const GallerySaveTarget.all(),
        );
        final newest = await save();
        await cap(1);
        expect(live(), [newest.id, old.id]);
        expect(trash(), isEmpty);
        expect(await stores.desktopOutput.locateOriginal(old), isNotNull);
      } finally {
        await stores.temporaryGallery.abandon();
      }
    },
  );

  test(
    'cap uses existing trash expiry and keeps files until permanent cleanup',
    () async {
      final old = await save();
      final file = (await stores.desktopOutput.locateOriginal(old))!;
      final latest = await save();
      await cap(1);
      expect(trash(), [old.id]);
      final deleted = DateTime.fromMillisecondsSinceEpoch(
        c.read(galleryProvider).trash.single.deletedAt,
      );
      await gallery.purgeExpiredTrash(
        now: deleted.add(const Duration(days: 29)),
      );
      expect(file.existsSync(), isTrue);
      await gallery.purgeExpiredTrash(
        now: deleted.add(const Duration(days: 31)),
      );
      expect(file.existsSync(), isFalse);
      expect(await stores.gallery.readImage(old.id), isNull);
      expect(live(), [latest.id]);
    },
  );

  test(
    'parallel saves and pending album edits are protected while the cap is active',
    () async {
      final folder = await albums.create('Keep');
      await cap(1);
      final results = await Future.wait([
        save(folder),
        save(day),
        save(folder),
        save(),
      ]);
      await gallery.enforceCap();
      expect(live(), [results[3].id, results[2].id, results[0].id]);
      expect(trash(), [results[1].id]);
      final editing = albums.organize({results[3].id}, {folder});
      final next = await save();
      await editing;
      await gallery.enforceCap();
      expect(live(), containsAll([next.id, results[3].id]));
      expect(c.read(albumsProvider).ofImage(results[3].id), contains(folder));
    },
  );

  test(
    'read-only membership data suspends automatic cleanup, manual deletion still works',
    () async {
      final older = await save();
      await save();
      stores.albums.readOnly = true;
      await cap(1);
      expect(trash(), isEmpty);
      stores.albums.readOnly = false;
      gallery.setFavorite(older.id, true);
      await gallery.enforceCap();
      expect(live(), contains(older.id));
      await gallery.deleteResults([older.id]);
      expect(trash(), [older.id]);
    },
  );

  test(
    'automatic date label avoids existing names and retains a single stable ID',
    () async {
      final custom = await albums.create(date);
      final auto = const DesktopLibrarySelection(day: date);
      final firstName = desktopLibraryLabel(auto, c.read(albumsProvider));
      expect(firstName, isNot(date));
      await albums.create(firstName);
      final expected = desktopLibraryLabel(auto, c.read(albumsProvider));
      await Future.wait([
        albums.ensureDailyAlbum(day),
        albums.ensureDailyAlbum(day),
      ]);
      final data = c.read(albumsProvider);
      expect(data.albums.map((a) => a.name).toSet(), {
        date,
        firstName,
        expected,
      });
      expect(data.albums, hasLength(3));
      expect(data.name(day), expected);
      expect(data.name(custom), date);
      final work = await save(day);
      final file = (await stores.desktopOutput.locateOriginal(work))!;
      expect(p.basename(file.parent.path), date);
      expect(c.read(albumsProvider).ofImage(work.id), {day});
      await expectLater(albums.create('已保存'), throwsStateError);
    },
  );

  test(
    'legacy duplicate names are resolved without moving images or renaming custom galleries',
    () {
      final legacy = AlbumsData(
        albums: const [
          GalleryAlbum(id: day, name: date, createdAt: 1),
          GalleryAlbum(id: 'custom', name: date, createdAt: 2),
        ],
        memberships: {
          'a': {day},
          'b': {'custom'},
        },
      );
      final loaded = AlbumsData.fromJson(legacy.toJson());
      expect(loaded.name('custom'), date);
      expect(loaded.name(day), isNot(date));
      expect(loaded.memberships, legacy.memberships);
      expect(AlbumsData.fromJson(loaded.toJson()).toJson(), loaded.toJson());
    },
  );

  test(
    'after an album move and restart the source is located in the original folder',
    () async {
      final target = await albums.create('Target');
      final work = await save(day);
      final original = (await stores.desktopOutput.locateOriginal(work))!;
      await albums.transfer({work.id}, {target}, copy: false, sourceAlbum: day);
      await close();
      await open();
      expect(c.read(albumsProvider).ofImage(work.id), {target});
      expect(
        (await stores.desktopOutput.locateOriginal(work))?.path,
        original.path,
      );
      expect(stores.desktopOutput.browseFolder(target).existsSync(), isFalse);
    },
  );
}
