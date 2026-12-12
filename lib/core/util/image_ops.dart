import 'dart:isolate' show TransferableTypedData;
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
}) => _resizePng(
  src,
  canvasSize: (_) => (targetW, targetH),
  cover: true,
  keepAlpha: keepAlpha,
  alignX: alignX,
  alignY: alignY,
);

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
Future<ui.Image> _decodeThumbnail(Uint8List src) =>
    _decodeSizedImage(src, (width, height) {
      final scale = math.min(
        1.0,
        math.min(
          kThumbShortSide / math.min(width, height),
          kThumbShortSide * 3 / math.max(width, height),
        ),
      );
      return (
        math.max(1, (width * scale).round()),
        math.max(1, (height * scale).round()),
      );
    });

Future<ui.Image> _decodeSizedImage(
  Uint8List src,
  (int, int) Function(int, int) targetSize,
) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(src);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final (width, height) = targetSize(descriptor.width, descriptor.height);
      final codec = await descriptor.instantiateCodec(
        targetWidth: width,
        targetHeight: height,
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
Future<Uint8List> crResizePng(Uint8List src, {bool v5 = false}) => _resizePng(
  src,
  canvasSize: v5
      ? _v5ReferenceSize
      : (ratio) {
          if (ratio >= 0.8 && ratio <= 1.25) return (1472, 1472);
          return ratio > 1 ? (1536, 1024) : (1024, 1536);
        },
  cover: v5,
  keepAlpha: v5,
  alignToPixels: v5,
);

Future<Uint8List> _resizePng(
  Uint8List src, {
  required (int, int) Function(double ratio) canvasSize,
  required bool cover,
  required bool keepAlpha,
  bool alignToPixels = false,
  double alignX = 0,
  double alignY = 0,
}) async {
  late int width, height;
  late ui.Rect destination;
  final image = await _decodeSizedImage(src, (iw, ih) {
    (width, height) = canvasSize(iw / ih);
    final scale = cover
        ? math.max(width / iw, height / ih)
        : math.min(width / iw, height / ih);
    var sw = iw * scale, sh = ih * scale;
    if (alignToPixels) {
      sw = math.max(width, sw.round()).toDouble();
      sh = math.max(height, sh.round()).toDouble();
    }
    final dx = (width - sw) * (alignX.clamp(-1.0, 1.0) + 1) / 2;
    final dy = (height - sh) * (alignY.clamp(-1.0, 1.0) + 1) / 2;
    destination = ui.Rect.fromLTWH(
      alignToPixels ? dx.truncateToDouble() : dx,
      alignToPixels ? dy.truncateToDouble() : dy,
      sw,
      sh,
    );

    // A panorama can cover a square with only a small part of its width.
    // Bound the sampled surface even when most of it falls outside the crop.
    final maxPixels = math.max(1, 4 * width * height);
    final pixelScale = math.sqrt(maxPixels / (iw * ih));
    final longSide = math.max(4096, 2 * math.max(width, height));
    final decode = math.min(
      1.0,
      math.min(scale, math.min(pixelScale, longSide / math.max(iw, ih))),
    );
    final dw = math.max(1, (iw * decode).round());
    final dh = math.max(1, (ih * decode).round());
    // Rounding the narrow dimension up can otherwise exceed the pixel budget.
    return dw >= dh
        ? (math.min(dw, maxPixels ~/ dh), dh)
        : (dw, math.min(dh, maxPixels ~/ dw));
  });
  try {
    final recorder = ui.PictureRecorder();
    final bounds = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    final canvas = ui.Canvas(recorder, bounds);
    if (!keepAlpha) {
      canvas.drawRect(bounds, ui.Paint()..color = const ui.Color(0xFF000000));
    }
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      destination,
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    return await pictureToPng(recorder.endRecording(), width, height);
  } finally {
    image.dispose();
  }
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

/// V4.5 角色参考目标画布尺寸:方形(0.8≤AR≤1.25)→1472²;横图→1536×1024;竖图→1024×1536。
({int w, int h}) cr45CanvasSize(int width, int height) {
  final ar = math.max(width, 1) / math.max(height, 1);
  if (ar >= 0.8 && ar <= 1.25) return (w: 1472, h: 1472);
  return width > height ? (w: 1536, h: 1024) : (w: 1024, h: 1536);
}

/// 交给后端缩放角色参考图时的原图最大像素预算(避免超大分辨率占用后端解码内存)。
const kRawCharRefMaxPixels = 4096 * 4096;

/// 高压缩原图(如 JPEG/WebP)的体积阈值:不高于此值且像素在预算内时直发原图,
/// 避免本地重编码成 1MP–2MP 无损 PNG 反而变大。
const kRawCharRefSmallBytes = 512 * 1024;

/// 后端支持角色参考缩放(`char_ref_fit`)时,判断是否应跳过本地缩放直接发原图。
bool shouldPreferRawCharRef({
  required int srcW,
  required int srcH,
  required int srcBytes,
  required bool useBucket,
}) {
  if (srcW <= 0 || srcH <= 0) return false;
  final pixels = srcW * srcH;
  if (pixels > kRawCharRefMaxPixels) return false;
  if (srcBytes <= kRawCharRefSmallBytes) return true;
  if (useBucket) {
    final (w, h) = _v5ReferenceSize(srcW / srcH);
    return pixels <= w * h;
  }
  final target = cr45CanvasSize(srcW, srcH);
  return pixels <= target.w * target.h;
}

/// NAI Vibe 编码图片像素上限（4096×4096）与单边上限。
const kVibeEncodeMaxPixels = 4096 * 4096;
const kVibeEncodeMaxSide = 16383;

/// 计算不超 [maxPixels] 与单边 [maxSide] 的等比目标尺寸；未超限返回 null。
({int w, int h})? fitImageWithinLimits(
  int width,
  int height, {
  int maxPixels = kVibeEncodeMaxPixels,
  int maxSide = kVibeEncodeMaxSide,
}) {
  if (width <= 0 || height <= 0) return null;
  if (width <= maxSide && height <= maxSide && width * height <= maxPixels) {
    return null;
  }
  final scale = math.min(
    math.sqrt(maxPixels / (width * height)),
    math.min(maxSide / width, maxSide / height),
  );
  var tw = math.min(maxSide, math.max(1, (width * scale).floor()));
  var th = math.min(maxSide, math.max(1, (height * scale).floor()));
  while (tw * th > maxPixels) {
    if (tw >= th && tw > 1) {
      tw--;
    } else if (th > 1) {
      th--;
    } else {
      break;
    }
  }
  return (w: tw, h: th);
}

/// 缩小超过 NAI Vibe 编码尺寸上限的图片；未超限或无法解码时原样返回。
/// 不透明图片编码为 JPEG，带透明通道的图片保留 PNG。
Future<Uint8List> shrinkForVibeEncode(
  Uint8List src, {
  int maxPixels = kVibeEncodeMaxPixels,
  int maxSide = kVibeEncodeMaxSide,
}) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? decoded;
  ui.Image? out;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(src);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final target = fitImageWithinLimits(
      descriptor.width,
      descriptor.height,
      maxPixels: maxPixels,
      maxSide: maxSide,
    );
    if (target == null) return src;

    codec = await descriptor.instantiateCodec(
      targetWidth: target.w,
      targetHeight: target.h,
    );
    decoded = (await codec.getNextFrame()).image;

    final ui.Image finalImg;
    final exact = fitImageWithinLimits(
      decoded.width,
      decoded.height,
      maxPixels: maxPixels,
      maxSide: maxSide,
    );
    if (exact == null) {
      finalImg = decoded;
    } else {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        ui.Rect.fromLTWH(0, 0, exact.w.toDouble(), exact.h.toDouble()),
      );
      canvas.drawImageRect(
        decoded,
        ui.Rect.fromLTWH(
          0,
          0,
          decoded.width.toDouble(),
          decoded.height.toDouble(),
        ),
        ui.Rect.fromLTWH(0, 0, exact.w.toDouble(), exact.h.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );
      final picture = recorder.endRecording();
      try {
        out = await picture.toImage(exact.w, exact.h);
      } finally {
        picture.dispose();
      }
      finalImg = out;
    }

    final raw = await finalImg.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (raw == null) return src;
    final rgba = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    if (!rgbaHasAlpha(rgba)) {
      final w = finalImg.width;
      final h = finalImg.height;
      final transfer = TransferableTypedData.fromList([rgba]);
      out?.dispose();
      out = null;
      decoded.dispose();
      decoded = null;
      codec.dispose();
      codec = null;
      descriptor.dispose();
      descriptor = null;
      buffer.dispose();
      buffer = null;
      return await compute(_encodeRgbaJpg, (transfer, w, h, 92));
    }
    final png = await finalImg.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) return src;
    return png.buffer.asUint8List();
  } catch (_) {
    return src;
  } finally {
    out?.dispose();
    decoded?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

Uint8List _encodeRgbaJpg((TransferableTypedData, int, int, int) arg) {
  final (data, w, h, quality) = arg;
  final rgba = data.materialize().asUint8List();
  final image = img.Image.fromBytes(
    width: w,
    height: h,
    bytes: rgba.buffer,
    bytesOffset: rgba.offsetInBytes,
    numChannels: 4,
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: quality));
}
