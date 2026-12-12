import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/net/google_drive.dart';
import 'package:plana_app/core/util/webp_to_png.dart';
import 'package:plana_app/features/import/image_metadata.dart';
import 'package:plana_app/features/editor/editor_models.dart';
import 'package:plana_app/features/inpaint/inpaint_ops.dart';

Uint8List _minimalPngWithIHDR(int w, int h, {int colorType = 6}) {
  final ihdr = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, colorType);
  List<int> chunk(String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length);
    return [
      ...len.buffer.asUint8List(),
      ...ascii.encode(type),
      ...data,
      0,
      0,
      0,
      0,
    ];
  }

  return Uint8List.fromList([
    0x89,
    0x50,
    0x4e,
    0x47,
    0x0d,
    0x0a,
    0x1a,
    0x0a,
    ...chunk('IHDR', ihdr.buffer.asUint8List()),
    ...chunk('IEND', const []),
  ]);
}

Uint8List _minimalPngWithText(Map<String, String> texts) {
  final crcTable = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  int crc32(List<int> bytes) {
    var c = 0xffffffff;
    for (final b in bytes) {
      c = crcTable[(c ^ b) & 0xff] ^ (c >> 8);
    }
    return (c ^ 0xffffffff) & 0xffffffff;
  }

  List<int> chunk(String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length);
    final body = [...ascii.encode(type), ...data];
    final crc = ByteData(4)..setUint32(0, crc32(body));
    return [...len.buffer.asUint8List(), ...body, ...crc.buffer.asUint8List()];
  }

  final ihdr = ByteData(13)
    ..setUint32(0, 4)
    ..setUint32(4, 4)
    ..setUint8(8, 8)
    ..setUint8(9, 6);
  final idat = ZLibCodec().encode(List<int>.filled(4 * (1 + 16), 0));

  return Uint8List.fromList([
    0x89,
    0x50,
    0x4e,
    0x47,
    0x0d,
    0x0a,
    0x1a,
    0x0a,
    ...chunk('IHDR', ihdr.buffer.asUint8List()),
    for (final e in texts.entries)
      ...chunk('tEXt', [...latin1.encode(e.key), 0, ...latin1.encode(e.value)]),
    ...chunk('IDAT', idat),
    ...chunk('IEND', const []),
  ]);
}

Uint8List _minimalWebpVp8x(int w, int h, {bool alpha = true}) {
  final out = Uint8List(30);
  out.setRange(0, 4, ascii.encode('RIFF'));
  ByteData.sublistView(out).setUint32(4, 22, Endian.little);
  out.setRange(8, 12, ascii.encode('WEBP'));
  out.setRange(12, 16, ascii.encode('VP8X'));
  ByteData.sublistView(out).setUint32(16, 10, Endian.little);
  out[20] = alpha ? 0x10 : 0x00;
  final wm1 = w - 1;
  final hm1 = h - 1;
  out[24] = wm1 & 0xff;
  out[25] = (wm1 >> 8) & 0xff;
  out[26] = (wm1 >> 16) & 0xff;
  out[27] = hm1 & 0xff;
  out[28] = (hm1 >> 8) & 0xff;
  out[29] = (hm1 >> 16) & 0xff;
  return out;
}

/// 把 stealth_pngcomp 头 + 指定 bitLen 与负载写进 RGBA 缓冲的 alpha LSB。
Uint8List _rgbaWithStealth(
  int w,
  int h, {
  required int declaredBits,
  required List<int> payload,
}) {
  final rgba = Uint8List(w * h * 4);
  for (var i = 3; i < rgba.length; i += 4) {
    rgba[i] = 254;
  }
  var row = 0, col = 0;
  void writeBit(int bit) {
    if (col >= w) return;
    final idx = (row * w + col) * 4 + 3;
    rgba[idx] = (rgba[idx] & 0xFE) | (bit & 1);
    row++;
    if (row == h) {
      row = 0;
      col++;
    }
  }

  void writeByte(int b) {
    for (var i = 7; i >= 0; i--) {
      writeBit((b >> i) & 1);
    }
  }

  for (final b in ascii.encode('stealth_pngcomp')) {
    writeByte(b);
  }
  writeByte((declaredBits >> 24) & 0xFF);
  writeByte((declaredBits >> 16) & 0xFF);
  writeByte((declaredBits >> 8) & 0xFF);
  writeByte(declaredBits & 0xFF);
  for (final b in payload) {
    writeByte(b);
  }
  return rgba;
}

void main() {
  test('Drive 分段上传仅接受可信的 HTTPS 地址', () {
    // 白名单域名放行
    expect(
      DriveClient.validateUploadSessionUri(
        'https://www.googleapis.com/upload/drive/v3/files?upload_id=1',
      ).host,
      'www.googleapis.com',
    );
    expect(
      DriveClient.validateUploadSessionUri(
        'https://googleapis.com/upload/drive/v3/files?upload_id=1',
      ).host,
      'googleapis.com',
    );
    // 非法协议/域名/凭证前缀全部拒绝
    for (final bad in const [
      'http://www.googleapis.com/upload',
      'https://evil.com/upload',
      'https://evilgoogleapis.com/upload',
      'https://www.googleapis.com.evil.com/upload',
      'https://user@www.googleapis.com/upload',
      'https://.googleapis.com/upload',
      'not a uri ://',
    ]) {
      expect(
        () => DriveClient.validateUploadSessionUri(bad),
        throwsA(isA<DriveException>()),
        reason: '应拒绝 $bad',
      );
    }
  });

  test('MaskGrid 面对非 0/1 字节归一化计数，擦空后 isEmpty 为 true', () {
    final grid = MaskGrid(64, 64);
    final raw = Uint8List(8 + grid.cells.length);
    ByteData.sublistView(raw)
      ..setUint32(0, 64)
      ..setUint32(4, 64);
    raw[8] = 255;
    raw[9] = 7;

    expect(grid.decodeInto(raw), isTrue);
    expect(grid.isEmpty, isFalse);
    expect(grid.cells[0], 1);
    expect(grid.cells[1], 1);

    // 重复写 1 不得再次加计数
    expect(grid.setCell(0, 1), isFalse);
    grid.paintDot(4, 4, 8);
    // 擦除两格后必须归零
    expect(grid.setCell(0, 0), isTrue);
    expect(grid.setCell(1, 0), isTrue);
    expect(grid.isEmpty, isTrue);
  });
  test('outputOf 整组删除未闭合数值组时不残留孤立 ::', () {
    expect(outputOf('1.2::~a~, 0.8::~b~::'), '');
    expect(outputOf('1.2::~a~, 0.8::~b~::, c'), 'c');
    // 仍存活的未闭合数值组仍应正常收口
    expect(outputOf('1.2::keep, ~a~, 0.8::~b~::'), '1.2::keep::');
  });
  test('ComfyUI 多分支循环图触发环检测与预算上限,毫秒级返回不卡死', () async {
    // 构造 10 路扇出循环 conditioning 图:无环检测时 10^12 递归直接卡死
    final graph = <String, dynamic>{
      '1': {
        'class_type': 'KSampler',
        'inputs': {
          'positive': ['2', 0],
          'negative': ['3', 0],
          'steps': 20,
          'cfg': 7.0,
        },
      },
      '2': {
        'class_type': 'ConditioningCombine',
        'inputs': {
          for (var i = 0; i < 10; i++) 'conditioning_$i': ['3', 0],
        },
      },
      '3': {
        'class_type': 'ConditioningCombine',
        'inputs': {
          for (var i = 0; i < 10; i++) 'conditioning_$i': ['2', 0],
        },
      },
    };
    final png = _minimalPngWithText({'prompt': jsonEncode(graph)});
    final sw = Stopwatch()..start();
    final meta = await extractImageMetadata(png);
    sw.stop();

    expect(meta, isNotNull);
    expect(meta!.sourceType, ImageSourceType.comfyui);
    expect(meta.prompt, '');
    expect(sw.elapsedMilliseconds, lessThan(500));
  });

  test('LSB 声明超容量与 20 MiB gzip 解压炸弹均被拦截返回 null', () {
    // 1) 声明长度超出 20x20 图片容量 -> 直接返回 null 不分配 40 MiB
    final tiny = _rgbaWithStealth(
      20,
      20,
      declaredBits: 40 * 1024 * 1024 * 8,
      payload: const [1, 2, 3],
    );
    expect(decodeLsbFromRgba(tiny, 20, 20), isNull);

    // 2) 20 MiB 全零 gzip 炸弹(压缩后仅约 20 KiB,完全塞得进 512x512 RGBA LSB)
    final zeros = Uint8List(20 * 1024 * 1024);
    final gzBomb = Uint8List.fromList(gzip.encode(zeros));
    expect(gzBomb.length, lessThan((512 * 512 - 152) ~/ 8));
    final bombRgba = _rgbaWithStealth(
      512,
      512,
      declaredBits: gzBomb.length * 8,
      payload: gzBomb,
    );
    expect(decodeLsbFromRgba(bombRgba, 512, 512), isNull);
  });

  test('超大 PNG IHDR(含 uint32 乘法溢出)与超大 WebP 在解码前被拦截', () async {
    expect(imagePixelsWithinLimit(8000, 8000), isTrue);
    expect(imagePixelsWithinLimit(8001, 8000), isFalse);
    expect(imagePixelsWithinLimit(0xFFFFFFFF, 0xFFFFFFFF), isFalse);

    final hugePng = _minimalPngWithIHDR(100000, 100000);
    final overflowPng = _minimalPngWithIHDR(0xFFFFFFFF, 0xFFFFFFFF);
    final hugeWebp = _minimalWebpVp8x(10000, 10000);

    expect(await extractImageMetadata(overflowPng), isNull);
    expect(await extractImageMetadata(hugePng), isNull);
    expect(await extractImageMetadata(hugeWebp), isNull);
  });
}
