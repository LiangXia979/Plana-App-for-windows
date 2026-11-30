import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

import 'image_resources.dart';
import 'transparency.dart' show rgbaHasAlpha;
import 'webp_to_png.dart' show isWebp, webpToPng;

bool isNaiImageFormat(Uint8List b) {
  bool at(int i, List<int> sig) {
    if (b.length < i + sig.length) return false;
    for (var k = 0; k < sig.length; k++) {
      if (b[i + k] != sig[k]) return false;
    }
    return true;
  }

  return at(0, const [0x89, 0x50, 0x4E, 0x47]) ||
      at(0, const [0xFF, 0xD8, 0xFF]) ||
      (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits));
}

/// 转成 PNG:本来就是 PNG 的原样返回;WebP 无损还原(像素 / alpha 隐写 / 参数都在,
/// 见 webp_to_png);其余格式(JPEG 等)解码后重编码。
Future<Uint8List> ensurePng(Uint8List src) async {
  const sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  var isPng = src.length >= sig.length;
  for (var i = 0; isPng && i < sig.length; i++) {
    isPng = src[i] == sig[i];
  }
  if (isPng) return src;
  if (isWebp(src)) {
    try {
      return await compute(webpToPng, src);
    } catch (_) {} // 有损 / 动图之类 webpToPng 解不了的,走下面通用那条
  }
  return withDecodedImage(src, (image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('PNG 编码失败');
    return data.buffer.asUint8List();
  });
}

Future<(int, int)> decodeImageSize(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return (descriptor.width, descriptor.height);
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// img2img 目标分辨率(与 web `setImg2imgWithAutoRes` 一致):
/// 各边取整到 64 的倍数、最小 64;总像素超 1024×3072 则等比缩回。
({int w, int h}) img2imgResolution(int rawW, int rawH) {
  int w = math.max(64, (rawW / 64).round() * 64);
  int h = math.max(64, (rawH / 64).round() * 64);
  const maxPixels = 1024 * 3072; // 3,145,728
  if (w * h > maxPixels) {
    final scale = math.sqrt(maxPixels / (w * h));
    w = math.max(64, ((w * scale) / 64).floor() * 64);
    h = math.max(64, ((h * scale) / 64).floor() * 64);
  }
  return (w: w, h: h);
}

/// 导入底图时同步处理像素与声明尺寸，避免进入重绘后又回到未缩放的原图。
/// 合法尺寸直接复用原字节；否则沿用图生图的居中填充规则，保留透明度。
Future<({Uint8List image, int w, int h})> prepareImg2ImgBase(
  Uint8List bytes,
) async {
  final (width, height) = await decodeImageSize(bytes);
  final size = img2imgResolution(width, height);
  final image = width == size.w && height == size.h
      ? bytes
      : await coverResizePng(bytes, size.w, size.h, keepAlpha: true);
  return (image: image, w: size.w, h: size.h);
}

/// 把图 cover(填满,居中裁切)到目标尺寸、黑底兜底,输出 PNG 字节。
/// 复刻 web `processImg2ImgImage` 的 canvas.drawImage 行为。
Future<Uint8List> coverResizePng(
  Uint8List src,
  int targetW,
  int targetH, {

  /// true = 不垫黑底,源图的 alpha 原样带过去。
  ///
  /// 黑底本来只是 cover 的边缘保险(cover 铺满整块画布,底色看不见)——
  /// 可它对**透明图**是致命的:透过 alpha 显出来,缩略图变黑方块、图生图底图
  /// 变黑底。所以凡是要保透明的调用方(缩略图、透明底图)都该传 true。
  bool keepAlpha = false,
  double alignX = 0,
  double alignY = 0,
}) async {
  return withDecodedImage(src, (img) async {
    final iw = img.width.toDouble();
    final ih = img.height.toDouble();
    final tw = targetW.toDouble();
    final th = targetH.toDouble();
    final scale = math.max(tw / iw, th / ih); // cover
    final sw = iw * scale;
    final sh = ih * scale;
    final dx = (tw - sw) * (alignX.clamp(-1.0, 1.0) + 1) / 2;
    final dy = (th - sh) * (alignY.clamp(-1.0, 1.0) + 1) / 2;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, tw, th));
    if (!keepAlpha) {
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, tw, th),
        ui.Paint()..color = const ui.Color(0xFF000000),
      );
    }
    canvas.drawImageRect(
      img,
      ui.Rect.fromLTWH(0, 0, iw, ih),
      ui.Rect.fromLTWH(dx, dy, sw, sh),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final picture = recorder.endRecording();
    return pictureToPng(picture, targetW, targetH);
  });
}

/// 缩略图短边像素。
const kThumbShortSide = 512;

/// 保留原比例，短边至多 512、长边至多 1536，不放大、不裁切。
/// 不透明图使用 JPEG，透明图使用 PNG；所有解码和渲染资源均在完成后释放。
Future<({Uint8List bytes, bool jpeg})> makeThumb(Uint8List src) async {
  final image = await _decodeThumbnail(src);
  try {
    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (raw == null) throw StateError('缩略图像素读取失败');
    final rgba = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    if (!rgbaHasAlpha(rgba)) {
      return (
        bytes: await compute(_thumbJpg, (rgba, image.width, image.height)),
        jpeg: true,
      );
    }
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw StateError('缩略图 PNG 编码失败');
    return (
      bytes: png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      jpeg: false,
    );
  } finally {
    image.dispose();
  }
}

// Request the display-sized frame from the codec. This avoids uploading the
// full original, painting a second surface and reading that surface back.
Future<ui.Image> _decodeThumbnail(Uint8List src) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(src);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final width = descriptor.width, height = descriptor.height;
      final scale = math.min(
        1.0,
        math.min(
          kThumbShortSide / math.min(width, height),
          kThumbShortSide * 3 / math.max(width, height),
        ),
      );
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (width * scale).round()),
        targetHeight: math.max(1, (height * scale).round()),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Uint8List _thumbJpg((Uint8List, int, int) arg) {
  final (rgba, w, h) = arg;
  final image = img.Image.fromBytes(
    width: w,
    height: h,
    bytes: rgba.buffer,
    bytesOffset: rgba.offsetInBytes,
    numChannels: 4,
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: 88));
}

/// Krea 风格参考预处理,复刻 web `applyKreaStyleRefFile`:长边缩到
/// [maxDim] 以内(不放大、不裁切、不加黑边)→ 合白底 → JPEG。
///
/// 与角色参考(CR)那套刻意不同:服务端的 FluxKontextImageScale 会自己把参考图
/// 缩到 ~1024² 的像素预算,填黑边只会让黑色也进参考;JPEG 而不是 PNG 是因为
/// 最多三张一起进请求体,PNG 能把一次生成的载荷撑到十几 MB。
///
/// 跑在后台 isolate(解码 + 重采样 + 编码对主线程来说太重,会掉帧)。
Future<Uint8List> styleRefResizeJpg(
  Uint8List src, {
  int maxDim = 1024,
  int quality = 92,
}) => compute(_styleRefResizeJpg, (src, maxDim, quality));

Uint8List _styleRefResizeJpg((Uint8List, int, int) arg) {
  final (src, maxDim, quality) = arg;
  final decoded = img.decodeImage(src);
  if (decoded == null) throw StateError('图片解码失败');
  final longest = math.max(decoded.width, decoded.height);
  final scaled = longest > maxDim
      ? img.copyResize(
          decoded,
          width: longest == decoded.width ? maxDim : null,
          height: longest == decoded.height ? maxDim : null,
          interpolation: img.Interpolation.average,
        )
      : decoded;
  // 白底而不是黑底:透明像素在 JPEG 里会变成纯黑,一块黑斑照样会被当画风搬走。
  final canvas = img.Image(
    width: scaled.width,
    height: scaled.height,
    numChannels: 3,
  );
  img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(canvas, scaled);
  return Uint8List.fromList(img.encodeJpg(canvas, quality: quality));
}

/// 4.5 在三种尺寸的黑底画布内完整显示参考图。V5 按最近的宽高比居中裁切并保留透明度。
Future<Uint8List> crResizePng(Uint8List src, {bool v5 = false}) async {
  return withDecodedImage(src, (img) async {
    final iw = img.width.toDouble();
    final ih = img.height.toDouble();
    final ar = iw / ih;
    if (v5) {
      final (width, height) = _v5ReferenceSize(ar);
      final scale = math.max(width / iw, height / ih);
      final sw = math.max(width, (iw * scale).round());
      final sh = math.max(height, (ih * scale).round());
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawImageRect(
        img,
        ui.Rect.fromLTWH(0, 0, iw, ih),
        ui.Rect.fromLTWH(
          -((sw - width) ~/ 2).toDouble(),
          -((sh - height) ~/ 2).toDouble(),
          sw.toDouble(),
          sh.toDouble(),
        ),
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );
      return pictureToPng(recorder.endRecording(), width, height);
    }

    int cw, ch;
    if (ar >= 0.8 && ar <= 1.25) {
      cw = 1472;
      ch = 1472;
    } else if (iw > ih) {
      cw = 1536;
      ch = 1024;
    } else {
      cw = 1024;
      ch = 1536;
    }

    final twd = cw.toDouble();
    final thd = ch.toDouble();
    final scale = math.min(twd / iw, thd / ih); // contain
    final sw = iw * scale;
    final sh = ih * scale;
    final dx = (twd - sw) / 2;
    final dy = (thd - sh) / 2;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, twd, thd));
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, twd, thd),
      ui.Paint()..color = const ui.Color(0xFF000000),
    );
    canvas.drawImageRect(
      img,
      ui.Rect.fromLTWH(0, 0, iw, ih),
      ui.Rect.fromLTWH(dx, dy, sw, sh),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final picture = recorder.endRecording();
    return pictureToPng(picture, cw, ch);
  });
}

// V5 chooses the nearest log aspect ratio in its 1-megapixel, 64-pixel grid.
(int, int) _v5ReferenceSize(double ratio) {
  final target = math.log(ratio);
  var result = (1024, 1024);
  var distance = double.infinity;
  // Traverse portrait to landscape to preserve the official tie order.
  for (var step = -48; step <= 48; step++) {
    final long = 1024 + 64 * step.abs();
    final short = (1024 * 1024 ~/ (64 * long)) * 64;
    final (width, height) = step < 0 ? (short, long) : (long, short);
    final delta = (math.log(width / height) - target).abs();
    if (delta < distance) {
      distance = delta;
      result = (width, height);
    }
  }
  return result;
}
