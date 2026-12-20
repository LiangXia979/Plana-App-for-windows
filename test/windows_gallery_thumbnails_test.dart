import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/platform/session_history.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/util/image_ops.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/gallery_store.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/thumbnail_read_queue.dart';
import 'package:plana_app/features/gallery/widgets/result_thumb.dart';

Uint8List _png(int w, int h, {bool transparent = false}) {
  final pixels = img.Image(width: w, height: h, numChannels: 4);
  pixels.clear(img.ColorRgba8(255, 0, 0, 255));
  if (transparent) {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x <= w ~/ 2; x++) {
        pixels.setPixelRgba(x, y, 0, 0, 0, 0);
      }
    }
  }
  return Uint8List.fromList(img.encodePng(pixels));
}

class _ObservedStore extends GalleryStore {
  _ObservedStore(super.blobs, super.root, this.onFirstRead);

  final Future<void> Function(String id) onFirstRead;
  int reads = 0;

  @override
  Future<Uint8List?> readImage(String id) async {
    final original = await super.readImage(id);
    if (++reads == 1) await onFirstRead(id);
    return original;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late AppStores stores;
  var widgetFlushed = false;
  setUp(() async {
    widgetFlushed = false;
    root = await Directory.systemTemp.createTemp('plana_thumb_v3_');
    stores = await AppStores.open(rootOverride: root);
  });
  tearDown(() async {
    if (!widgetFlushed) await stores.flushForExit();
    expect(root.parent.absolute.path, Directory.systemTemp.absolute.path);
    expect(
      root.uri.pathSegments.where((p) => p.isNotEmpty).last,
      startsWith('plana_thumb_v3_'),
    );
    await root.delete(recursive: true);
  });

  File cache(String id, String extension) =>
      File('${root.path}/gallery/thumbs/$id.$extension');

  Future<ResultImage> persist(
    String id,
    int w,
    int h, {
    bool transparent = false,
  }) async {
    final r = ResultImage(
      id: id,
      width: w,
      height: h,
      seed: 1,
      bytes: _png(w, h, transparent: transparent),
    );
    await stores.gallery.persistResult(r);
    return r;
  }

  test(
    'very wide and tall thumbnails cap the long edge without cropping',
    () async {
      for (final (w, h, tw, th) in [
        (3200, 400, 1536, 192),
        (400, 3200, 192, 1536),
        (480, 1200, 480, 1200),
      ]) {
        final thumbnail = await makeThumb(_png(w, h));
        expect(thumbnail.jpeg, isTrue);
        expect(await decodeImageSize(thumbnail.bytes), (tw, th));
      }
    },
  );

  test(
    'v2 square cache and unsigned JPEG are rebuilt from the untouched original',
    () async {
      final original = await persist('gen1', 768, 1152);
      final file = stores.gallery.imageFileForPreview(original.id);
      final source = await file.stat();
      final old = _png(256, 256, transparent: true);
      await cache(original.id, 'png').writeAsBytes(old);
      await cache(original.id, 'png.bak').writeAsBytes(old);
      await cache(original.id, 'png.tmp').writeAsBytes(old);
      await cache(original.id, 'png.pending').writeAsString('{}');
      await cache(original.id, 'jpg').writeAsBytes(old);
      await cache(original.id, 'json').writeAsString(
        jsonEncode({
          'v': 2,
          'id': original.id,
          'size': source.size,
          'modified': source.modified.microsecondsSinceEpoch,
          'thumbSha256': sha256.convert(old).toString(),
        }),
      );
      final rebuilt = (await stores.gallery.readThumb(original.id))!;
      expect(rebuilt.take(2), [0xff, 0xd8]);
      expect(await decodeImageSize(rebuilt), (512, 768));
      expect(await file.readAsBytes(), original.bytes);
      expect((await file.stat()).modified, source.modified);
      final signature = jsonDecode(
        await cache(original.id, 'json').readAsString(),
      );
      expect(signature['v'], 3);
      expect(signature['format'], 'jpg');
      expect(signature['thumbSha256'], sha256.convert(rebuilt).toString());
      for (final suffix in ['png', 'png.tmp', 'png.bak', 'png.pending']) {
        expect(await cache(original.id, suffix).exists(), isFalse);
      }
    },
  );

  test(
    'changing source transparency switches format and revokes obsolete recovery',
    () async {
      final original = await persist('gen2', 160, 240);
      final file = stores.gallery.imageFileForPreview(original.id);
      final jpeg = await cache(original.id, 'jpg').readAsBytes();
      for (final suffix in ['jpg.bak', 'jpg.tmp']) {
        await cache(original.id, suffix).writeAsBytes(jpeg);
      }
      await cache(original.id, 'jpg.pending').writeAsString('{}');
      final alpha = _png(160, 240, transparent: true);
      await file.writeAsBytes(alpha);
      await file.setLastModified(DateTime(2030));
      final thumbnail = (await stores.gallery.readThumb(original.id))!;
      final decoded = img.decodePng(thumbnail)!;
      expect(decoded.getPixel(0, 0).a, 0);
      expect(decoded.getPixel(159, 239).a, 255);
      expect((decoded.width, decoded.height), (160, 240));
      for (final suffix in ['jpg', 'jpg.bak', 'jpg.tmp', 'jpg.pending']) {
        expect(await cache(original.id, suffix).exists(), isFalse);
      }
      expect(await file.readAsBytes(), alpha);
      expect(
        jsonDecode(await cache(original.id, 'json').readAsString())['format'],
        'png',
      );
    },
  );

  test(
    'concurrent cache reads share regeneration and survive a decode failure',
    () async {
      final original = await persist('gen3', 640, 960);
      await cache(original.id, 'json').delete();
      final a = stores.gallery.readThumb(original.id);
      final b = stores.gallery.readThumb(original.id);
      expect(identical(a, b), isTrue);
      expect(await a, await b);
      final modified = (await cache(original.id, 'jpg').stat()).modified;
      expect(await stores.gallery.readThumb(original.id), await a);
      expect((await cache(original.id, 'jpg').stat()).modified, modified);

      final bad = stores.gallery.imageFileForPreview('gen_bad');
      const session = '134371441230000000-417';
      SessionHistory.current = SessionHistory(root, session);
      addTearDown(() => SessionHistory.current = null);
      await bad.writeAsBytes([1, 2, 3]);
      expect(await stores.gallery.readThumb('gen_bad'), [1, 2, 3]);
      final line = File(
        '${root.path}/$session.events',
      ).readAsLinesSync().single;
      expect(jsonDecode(line)['failures'], 1);
      expect(jsonDecode(line)['outcome'], 'failed');
      expect(line, isNot(contains('gen_bad')));
      await bad.writeAsBytes(original.bytes!);
      expect(
        await decodeImageSize((await stores.gallery.readThumb('gen_bad'))!),
        (512, 768),
      );
    },
  );

  test('thumbnail originals respect both slots and the byte budget', () async {
    final queue = ThumbnailReadQueue();
    const mib = 1024 * 1024;
    final started = <int>[];
    final gates = List.generate(7, (_) => Completer<void>());
    Future<void> read(int index, int size) => queue.run(size * mib, () {
      started.add(index);
      return gates[index].future;
    });
    final jobs = [
      read(0, 10),
      read(1, 10),
      read(2, 10),
      read(3, 10),
      read(4, 30),
      read(5, 60),
      read(6, 1),
    ];
    Future<void> finish(int index) async {
      gates[index].complete();
      await jobs[index];
      // The next admitted reader resumes on a separate microtask.
      await Future<void>.delayed(Duration.zero);
    }

    await Future<void>.delayed(Duration.zero);
    expect(started, [0, 1, 2]);
    await finish(1);
    expect(started, [0, 1, 2, 3]);
    await finish(0);
    expect(started, hasLength(4)); // 20 + 30 exceeds 48 MiB.
    await finish(2);
    expect(started.last, 4);
    await finish(3);
    expect(started.last, 4);
    await finish(4);
    expect(started.last, 5); // The single oversized file runs alone.
    final failed = expectLater(jobs[5], throwsStateError);
    gates[5].completeError(StateError('read failed'));
    await failed;
    await Future<void>.delayed(Duration.zero);
    expect(started.last, 6);
    await finish(6);
  });

  test('offscreen reads skip rebuild and a returning tile can retry', () async {
    final image = await persist('gen11', 160, 240);
    final signature = cache(image.id, 'json');
    await signature.delete();
    var visible = true;
    final departed = stores.gallery.readThumb(
      image.id,
      isWanted: () => visible,
    );
    visible = false;
    expect(await departed, isNull);
    expect(await signature.exists(), isFalse);
    final returning = stores.gallery.readThumb(image.id, isWanted: () => false);
    final active = stores.gallery.readThumb(image.id, isWanted: () => true);
    expect(identical(returning, active), isTrue);
    expect(await active, isNotEmpty);
    expect(await signature.exists(), isTrue);
    final retiring = stores.gallery.readThumb(image.id, isWanted: () => false);
    expect(identical(retiring, stores.gallery.readThumb(image.id)), isTrue);
    expect(await retiring, await active);
  });

  test('waiting originals stay on disk and do not block cache hits', () async {
    for (var i = 0; i < 5; i++) {
      await persist('gen$i', 80, 120);
      if (i < 4) await cache('gen$i', 'json').delete();
    }
    const session = '134371441230000000-417';
    SessionHistory.current = SessionHistory(root, session);
    addTearDown(() => SessionHistory.current = null);
    // Independent stores model the separate writers for temporary canvases.
    final release = Completer<void>();
    final full = Completer<void>();
    var started = 0;
    final busy = [
      for (var i = 0; i < 3; i++)
        _ObservedStore(stores.blobs, root, (_) {
          if (++started == 3) full.complete();
          return release.future;
        }).readThumb('gen$i'),
    ];
    final target = _ObservedStore(stores.blobs, root, (_) async {});
    var visible = true;
    late Future<Uint8List?> waiting;
    try {
      await full.future.timeout(const Duration(seconds: 5));
      waiting = target.readThumb('gen3', isWanted: () => visible);
      final hit = await target
          .readThumb('gen4')
          .timeout(const Duration(seconds: 5));
      expect(hit, isNotEmpty);
      await target.idle;
      expect(target.reads, 0);
      visible = false;
    } finally {
      release.complete();
      await Future.wait(busy);
    }
    expect(await waiting, isNull);
    expect(target.reads, 0);
    expect(await cache('gen3', 'json').exists(), isFalse);
    final events = File('${root.path}/$session.events').readAsLinesSync();
    final batch = jsonDecode(events.last);
    expect(batch['operation'], 'thumbnailBatch');
    expect(batch['count'], 4);
    expect(batch['queued'], 1);
    expect(batch['skipped'], 1);
    expect(batch['failures'], 0);
    expect(batch['maxWaitMs'], isNonNegative);
    expect(events.join(), isNot(contains('gen3')));
  });

  test('replacing the original mid-read rebuilds for the new size', () async {
    final original = await persist('gen12', 160, 240);
    await cache(original.id, 'json').delete();
    final replacement = _png(256, 128, transparent: true);
    final store = _ObservedStore(stores.blobs, root, (id) async {
      await stores.gallery.imageFileForPreview(id).writeAsBytes(replacement);
    });
    final thumb = await store.readThumb(original.id);
    expect(await decodeImageSize(thumb!), (256, 128));
    expect(store.reads, 2);
    expect(await store.readThumb(original.id), thumb);
    expect(store.reads, 2);
    expect(
      await store.imageFileForPreview(original.id).readAsBytes(),
      replacement,
    );
  });

  test('disposing the thumbnail provider cancels unstarted work', () async {
    final image = await persist('gen13', 120, 160);
    final signature = cache(image.id, 'json');
    await signature.delete();
    final container = ProviderContainer(
      overrides: [appStoresProvider.overrideWithValue(stores)],
    );
    container.listen(galleryThumbProvider(image.id), (_, _) {});
    container.dispose();
    await stores.gallery.idle;
    expect(await signature.exists(), isFalse);
    expect(await stores.gallery.readThumb(image.id), isNotEmpty);
    expect(await signature.exists(), isTrue);
  });

  for (final clearAll in [false, true]) {
    test(
      'queued cache rebuilds cannot recreate files after ${clearAll ? 'clear' : 'delete'}',
      () async {
        final images = [
          for (var i = 0; i < 8; i++) await persist('gen$i', 640, 960),
        ];
        for (final image in images) {
          await cache(image.id, 'json').delete();
        }
        final reads = [
          for (final image in images) stores.gallery.readThumb(image.id),
        ];
        if (clearAll) {
          await stores.gallery.clearAllFiles(seq: 8);
        } else {
          expect(
            await stores.gallery.deleteResultFilesVerified(
              images.map((r) => r.id).toList(),
            ),
            images.map((r) => r.id).toSet(),
          );
        }
        await Future.wait(reads);
        await stores.gallery.idle;
        for (final image in images) {
          expect(await stores.gallery.readImage(image.id), isNull);
          expect(await stores.gallery.readThumb(image.id), isNull);
          for (final extension in ['jpg', 'png', 'json']) {
            for (final suffix in ['', '.tmp', '.bak', '.pending']) {
              expect(
                await cache(image.id, '$extension$suffix').exists(),
                isFalse,
              );
            }
          }
        }
      },
    );
  }

  testWidgets(
    'desktop contain previews use verified 512-short-edge thumbnails',
    (tester) async {
      final original = (await tester.runAsync(
        () => persist('gen9', 768, 1152),
      ))!;
      final container = ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(stores)],
      );
      var disposed = false;
      addTearDown(() {
        if (!disposed) container.dispose();
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ResultThumb(
                result: original.stripped(),
                width: 400,
                height: 600,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      );
      final image = find.byType(RawImage);
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (image.evaluate().isNotEmpty &&
            tester.widget<RawImage>(image).image != null) {
          break;
        }
      }
      final decoded = tester.widget<RawImage>(image).image!;
      expect((decoded.width, decoded.height), (512, 768));
      expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
      expect(
        await tester.runAsync(() => stores.gallery.readImage(original.id)),
        original.bytes,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      container.dispose();
      disposed = true;
      unawaited(stores.flushForExit().then((_) => widgetFlushed = true));
      for (var i = 0; i < 300 && !widgetFlushed; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(widgetFlushed, isTrue);
    },
  );
}
