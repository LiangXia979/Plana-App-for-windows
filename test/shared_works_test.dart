import 'dart:io';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/gallery/albums/album_state.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'new, replaced and removed works follow the shared folder without copying images or making date albums',
    () async {
      final root = await Directory.systemTemp.createTemp('plana-shared-');
      var stores = await AppStores.open(rootOverride: root);
      final works = stores.desktopOutput.root;
      await stores.prefs.write(
        key: 'desktop_output_directory',
        value: works.path,
      );
      ProviderContainer session() => ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(stores)],
      );
      var c = session();
      addTearDown(() async {
        await stores.flushForExit();
        c.dispose();
        await root.delete(recursive: true);
      });
      Future<void> openAgain() async {
        await stores.flushForExit();
        c.dispose();
        stores = await AppStores.open(rootOverride: root);
        c = session();
        await c.read(galleryProvider.notifier).refreshSharedWorks();
      }

      final day = await Directory(
        '${works.path}/2026-11-30',
      ).create(recursive: true);
      final path = File('${day.path}/23-29-22-123.png');
      final image = img.Image(width: 10, height: 12);
      image.textData = {
        'Software': 'NovelAI',
        'Source': 'NovelAI V4.5 Full',
        'Description': 'clouds',
        'Comment': jsonEncode({
          'prompt': 'clouds',
          'uc': 'rain',
          'width': 10,
          'height': 12,
          'seed': 123,
          'steps': 24,
          'sampler': 'k_euler',
          'scale': 5,
        }),
      };
      final bytes = img.encodePng(image);
      await path.writeAsBytes(bytes);
      final hidden = await Directory('${day.path}/.thumbs').create();
      await File('${hidden.path}/preview.png').writeAsBytes(bytes);
      await File('${day.path}/broken.png').writeAsBytes([1, 2, 3]);
      final notifier = c.read(galleryProvider.notifier);
      await Future.wait([
        notifier.refreshSharedWorks(),
        notifier.refreshSharedWorks(),
      ]);
      final first = c.read(libraryImagesProvider).single;
      expect(first.seed, 123);
      expect(
        first.createdAt,
        DateTime(2026, 11, 30, 23, 29, 22).millisecondsSinceEpoch,
      );
      expect(
        await FileSystemEntity.identical(
          stores.gallery.publicOriginal(first.id)!.path,
          path.path,
        ),
        isTrue,
      );
      expect(await stores.gallery.readImage(first.id), bytes);
      expect((await stores.gallery.readInput(first.id))?.prompt, 'clouds');
      expect(c.read(albumsProvider).albums, isEmpty);
      expect(Directory('${root.path}/gallery/images').listSync(), isEmpty);
      await openAgain();
      expect(c.read(libraryImagesProvider).single.id, first.id);
      await path.delete();
      await c.read(galleryProvider.notifier).refreshSharedWorks();
      expect(c.read(libraryImagesProvider), isEmpty);
      await path.writeAsBytes(img.encodePng(img.Image(width: 11, height: 13)));
      await openAgain();
      expect(c.read(libraryImagesProvider).single.width, 11);
      expect(c.read(libraryImagesProvider).single.id, first.id);
      final gallery = c.read(galleryProvider.notifier);
      await gallery.deleteResults([first.id]);
      await gallery.refreshSharedWorks();
      expect(c.read(libraryImagesProvider), isEmpty);
      await gallery.purgeTrash([first.id]);
      await openAgain();
      expect(path.existsSync(), isTrue);
      expect(c.read(libraryImagesProvider), isEmpty);
    },
  );
}
