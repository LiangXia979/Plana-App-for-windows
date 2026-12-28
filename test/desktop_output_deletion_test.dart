import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plana_app/core/store/desktop_output_store.dart';
import 'package:plana_app/features/gallery/models.dart';

void main() {
  late Directory temp;
  late DesktopOutputStore store;
  late ResultImage original;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('plana_output_delete_');
    store = DesktopOutputStore(Directory('${temp.path}/作品'));
    original = ResultImage(
      id: 'gen1',
      width: 1,
      height: 1,
      seed: 1,
      createdAt: DateTime(2026, 10, 3).millisecondsSinceEpoch,
      bytes: Uint8List.fromList([1, 2, 3]),
    );
  });
  tearDown(() async {
    await store.idle;
    await temp.delete(recursive: true);
  });

  test(
    'legacy metadata, collision suffixes and all managed folders are cleaned; manual exports survive',
    () async {
      final files = [
        await store.save(original),
        await store.save(original),
        await store.save(original, albumId: 'some-album'),
      ];
      final sidecar = File(files.first.path.replaceAll('.png', '.json'));
      final legacy =
          jsonDecode(await sidecar.readAsString()) as Map<String, dynamic>;
      legacy.remove('managedBy');
      await sidecar.writeAsString(jsonEncode(legacy));
      final manual = await File(
        '${files.first.parent.path}/plana_gen1_1.png',
      ).writeAsBytes([9]);
      final foreignFolder = await Directory(
        '${store.root.path}/exports',
      ).create();
      final foreign = await files.first.copy(
        '${foreignFolder.path}/${files.first.uri.pathSegments.last}',
      );
      await sidecar.copy(foreign.path.replaceAll('.png', '.json'));
      final reopened = DesktopOutputStore(store.root);
      expect(await reopened.deleteResults([original]), {'gen1'});
      for (final file in files) {
        expect(await file.exists(), isFalse);
        expect(
          await File(file.path.replaceAll('.png', '.json')).exists(),
          isFalse,
        );
      }
      expect(await manual.exists(), isTrue);
      expect(await foreign.exists(), isTrue);
    },
  );

  test(
    'guarded deletion leaves files untouched, delayed save cannot resurrect a deleted output',
    () async {
      final saved = store.save(original);
      final rejected = store.deleteResults([original], canDelete: (_) => false);
      final file = await saved;
      expect(await rejected, isEmpty);
      expect(await file.exists(), isTrue);
      expect(await store.deleteResults([original]), {'gen1'});
      await expectLater(store.save(original), throwsStateError);
      expect(await file.exists(), isFalse);
    },
  );

  test(
    'lookup validates collision suffixes and each cached sidecar, even for WebP',
    () async {
      final folder = store.folderFor(null, DateTime(2026, 10, 3));
      await folder.create(recursive: true);
      final manual = File('${folder.path}/gen1_${original.createdAt}.png');
      await manual.writeAsBytes([9]);
      final png = await store.save(original);
      expect(png.path, endsWith('_1.png'));
      expect(
        p.equals((await store.locateOriginal(original))!.path, png.path),
        isTrue,
      );
      final json = File(png.path.replaceAll('.png', '.json'));
      final meta =
          jsonDecode(await json.readAsString()) as Map<String, dynamic>;
      meta['id'] = 'another-image';
      await json.writeAsString(jsonEncode(meta));
      expect(await store.locateOriginal(original), isNull);
      meta['id'] = original.id;
      meta['format'] = 'webp';
      final webp = await png.rename(png.path.replaceAll('.png', '.webp'));
      await json.writeAsString(jsonEncode(meta));
      expect(
        p.equals((await store.locateOriginal(original))!.path, webp.path),
        isTrue,
      );
      await store.deleteResults([original]);
      expect(await store.locateOriginal(original), isNull);
      expect(manual.readAsBytesSync(), [9]);
      expect(await webp.exists(), isFalse);
    },
  );

  test(
    'changed folders are re-indexed and a missing original never creates an empty folder',
    () async {
      expect(await store.locateOriginal(original), isNull);
      expect(store.root.existsSync(), isFalse);
      final file = await store.save(original);
      expect(await store.locateOriginal(original), isNotNull);
      final second = await store.save(original, albumId: 'sample');
      await file.delete();
      expect(
        p.equals((await store.locateOriginal(original))!.path, second.path),
        isTrue,
      );
      final sidecar = File(second.path.replaceAll('.png', '.json'));
      await sidecar.writeAsString('{broken');
      await expectLater(store.locateOriginal(original), throwsStateError);
      await expectLater(store.deleteResults([original]), throwsStateError);
      expect(second.existsSync(), isTrue);
    },
  );

  test(
    'a partial unmarked sidecar never authorizes locating or deleting a same-name image',
    () async {
      final file = await store.save(original);
      final json = File(p.setExtension(file.path, '.json'));
      await json.writeAsString(
        jsonEncode({'id': original.id, 'createdAt': original.createdAt}),
      );
      expect(await store.locateOriginal(original), isNull);
      await store.deleteResults([original]);
      expect(file.existsSync(), isTrue);
      expect(json.existsSync(), isTrue);
    },
  );

  test(
    'cached lookup follows a verified legacy migration and handles duplicate copies',
    () async {
      final current = DesktopOutputStore(
        Directory('${temp.path}/new'),
        legacyRoots: [store.root],
      );
      final old = await store.save(original);
      expect(
        p.equals((await current.locateOriginal(original))!.path, old.path),
        isTrue,
      );
      expect((await current.migrateLegacy()).migrated, 1);
      final migrated = (await current.locateOriginal(original))!;
      expect(p.isWithin(current.root.path, migrated.path), isTrue);
      expect(old.existsSync(), isFalse);
      final duplicate = await current.save(original);
      expect(await current.deleteResults([original]), {original.id});
      expect(migrated.existsSync(), isFalse);
      expect(duplicate.existsSync(), isFalse);
    },
  );

  test(
    'matching name with another identity is retained and another image is unaffected',
    () async {
      final file = await store.save(original);
      final sidecar = File(file.path.replaceAll('.png', '.json'));
      final metadata =
          jsonDecode(await sidecar.readAsString()) as Map<String, dynamic>;
      metadata['id'] = 'another-image';
      await sidecar.writeAsString(jsonEncode(metadata));
      final other = ResultImage(
        id: 'gen10',
        width: 1,
        height: 1,
        seed: 1,
        createdAt: original.createdAt,
        bytes: original.bytes,
      );
      final otherFile = await store.save(other);
      expect(await store.deleteResults([original]), {'gen1'});
      expect(await file.exists(), isTrue);
      expect(await sidecar.exists(), isTrue);
      expect(await otherFile.exists(), isTrue);
    },
  );

  test(
    'unreadable matching sidecar stops deletion and keeps the PNG for retry',
    () async {
      final file = await store.save(original);
      final sidecar = File(file.path.replaceAll('.png', '.json'));
      await sidecar.writeAsString('{broken');
      await expectLater(store.deleteResults([original]), throwsStateError);
      expect(await file.exists(), isTrue);
      expect(await sidecar.exists(), isTrue);
    },
  );
}
