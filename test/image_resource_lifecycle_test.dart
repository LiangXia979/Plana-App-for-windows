import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/util/image_ops.dart';
import 'package:plana_app/features/inpaint/inpaint_ops.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final png = Uint8List.fromList(
    img.encodePng(img.Image(width: 64, height: 64)),
  );
  late List<ui.Image> images;
  late List<ui.Picture> pictures;
  ui.ImageEventCallback? previousImageCallback;
  ui.PictureEventCallback? previousPictureCallback;

  setUp(() {
    images = [];
    pictures = [];
    previousImageCallback = ui.Image.onCreate;
    previousPictureCallback = ui.Picture.onCreate;
    ui.Image.onCreate = images.add;
    ui.Picture.onCreate = pictures.add;
  });

  tearDown(() {
    ui.Image.onCreate = previousImageCallback;
    ui.Picture.onCreate = previousPictureCallback;
    // Clean up even when a regression leaves a handle open.
    for (final image in images.where((image) => !image.debugDisposed)) {
      image.dispose();
    }
    for (final picture in pictures.where((picture) => !picture.debugDisposed)) {
      picture.dispose();
    }
  });

  void expectReleased() {
    expect(images, isNotEmpty);
    expect(
      images.where((image) => !image.debugDisposed),
      isEmpty,
      reason: 'Decoded and rendered native image handles must be released',
    );
    expect(
      pictures.where((picture) => !picture.debugDisposed),
      isEmpty,
      reason: 'Recorded pictures must be released even after an error',
    );
  }

  test('dimension probing creates no decoded pixel frame', () async {
    expect(await decodeImageSize(png), (64, 64));
    expect(images, isEmpty);
    expect(pictures, isEmpty);
    await expectLater(
      decodeImageSize(Uint8List.fromList([1, 2, 3])),
      throwsA(anything),
    );
  });

  test(
    'thumbnail sizing and pixels follow the JPEG display orientation',
    () async {
      final source = img.Image(width: 1200, height: 600)
        ..clear(img.ColorRgb8(220, 30, 10));
      img.fillRect(
        source,
        x1: 600,
        y1: 0,
        x2: 1199,
        y2: 599,
        color: img.ColorRgb8(10, 30, 220),
      );
      source.exif.imageIfd.orientation = 6;
      final thumb = await makeThumb(img.encodeJpg(source));
      final displayed = img.decodeJpg(thumb.bytes)!;
      expect((displayed.width, displayed.height), (512, 1024));
      expect(displayed.getPixel(256, 128).r, greaterThan(200));
      expect(displayed.getPixel(256, 896).b, greaterThan(200));
      expectReleased();
    },
  );

  test('a failed patch decode releases the already decoded original', () async {
    await expectLater(
      pasteBack(
        original: png,
        patch: Uint8List.fromList([1, 2, 3]),
        send: (x: 0, y: 0, w: 64, h: 64),
        tight: (x: 0, y: 0, w: 32, h: 32),
      ),
      throwsA(anything),
    );
    expectReleased();
  });

  test(
    'reference crops keep alignment and alpha with a bounded panorama decode',
    () async {
      final source = img.Image(width: 8192, height: 256, numChannels: 4)
        ..clear(img.ColorRgba8(240, 20, 10, 255));
      img.fillRect(
        source,
        x1: 4096,
        y1: 0,
        x2: 8191,
        y2: 255,
        color: img.ColorRgba8(0, 0, 240, 128),
        alphaBlend: false,
      );
      expect(source.getPixel(128, 128).r, 240);
      expect(source.getPixel(8064, 128).a, 128);
      final bytes = img.encodePng(source);
      for (final left in [true, false]) {
        final result = await coverResizePng(
          bytes,
          256,
          256,
          keepAlpha: true,
          alignX: left ? -1 : 1,
        );
        final center = img.decodePng(result)!.getPixel(128, 128);
        expect(
          left ? center.r : center.b,
          greaterThan(210),
          reason: 'left=$left, center=$center',
        );
        expect(center.a, closeTo(left ? 255 : 128, 1));
      }
      expect(
        images.every(
          (i) => i.width * i.height <= 4 * 256 * 256 && i.width <= 4096,
        ),
        isTrue,
      );
      expectReleased();
    },
  );

  test(
    '4.5 contains on black and V5 covers with alpha using the original aspect',
    () async {
      final bytes = img.encodePng(
        img.Image(width: 2500, height: 2000, numChannels: 4)
          ..clear(img.ColorRgba8(200, 30, 10, 128)),
      );
      final legacy = img.decodePng(await crResizePng(bytes))!;
      expect((legacy.width, legacy.height), (1472, 1472));
      expect(legacy.getPixel(736, 16).r, 0);
      expect(legacy.getPixel(736, 736).r, closeTo(100, 2));
      expect(legacy.getPixel(736, 736).a, 255);
      final v5 = img.decodePng(await crResizePng(bytes, v5: true))!;
      expect((v5.width, v5.height), (1152, 896));
      expect(v5.getPixel(v5.width ~/ 2, 16).a, closeTo(128, 1));
      expect(images.every((i) => i.width < 2500 && i.height < 2000), isTrue);
      expectReleased();
    },
  );

  test('failed image rendering releases the source and picture', () async {
    await expectLater(coverResizePng(png, 0, 64), throwsA(anything));
    expectReleased();
  });

  test(
    'repeated resize, crop and paste operations release every handle',
    () async {
      for (var i = 0; i < 3; i++) {
        expect(await decodeImageSize(png), (64, 64));
        await coverResizePng(png, 32, 32);
        await cropPng(png, (x: 0, y: 0, w: 32, h: 32));
        await pasteBack(
          original: png,
          patch: png,
          send: (x: 0, y: 0, w: 64, h: 64),
          tight: (x: 0, y: 0, w: 32, h: 32),
        );
        expectReleased();
      }
    },
  );
}
