/// 重绘(inpaint)纯图像逻辑:8×8 网格遮罩、mask 导出、裁切/贴回、发送框对齐。
///
/// 对齐 web 桌面端(InpaintOverlay/maskCrop):遮罩最终按 8px 网格量化
/// (有涂抹的格子整格算重绘区,适配 VAE 潜空间),这里索性以网格为存储,
/// 所见即所发;发送框 64 对齐、结果只把 tight 区域贴回原图。
library;

import 'dart:async';
import 'dart:convert';
import '../../core/util/png_meta.dart' show withPngTextFrom;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32, ZLibDecoder;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as image_lib;

import '../../core/store/app_stores.dart';
import '../../core/util/image_resources.dart';
import '../generate/models.dart';
import '../generate/char_position.dart';
import 'dart:ui' as ui;

/// 像素矩形(整数坐标),用于裁切框/发送框。
typedef IntRect = ({int x, int y, int w, int h});

enum MaskBrushShape { square, circle }

/// 扩展画布沿用参考编辑器的单边上限；本应用整张扩图直接送往重绘。
const kInpaintMaxSide = 4096;
const kInpaintMaxPixels = 1024 * 3072;

/// Coordinates stored in the workspace refer to the original canvas. Only the
/// request copy is remapped to the focused crop; history keeps the originals.
GenerateState focusedRequestState(GenerateState state) {
  final paste = state.inpaint?.paste;
  final focus = paste?.focus;
  if (paste == null || focus == null || !state.params.useCoords) return state;
  final crop = focus.requestCrop(paste.outW, paste.outH);
  return state.copyWith(
    characters: state.characters.map((character) {
      final point = resolveCharacterCenter(character.position);
      if (!character.enabled || point == null) return character;
      return character.copyWith(
        position: formatFreeformPosition(
          (point.x * paste.outW - crop.x) / crop.w,
          (point.y * paste.outH - crop.y) / crop.h,
        ),
      );
    }).toList(),
  );
}

IntRect focusedInnerRect(IntRect outer, int context) => (
  x: outer.x + context,
  y: outer.y + context,
  w: outer.w - context * 2,
  h: outer.h - context * 2,
);

// The outer frame may extend by one context margin on each side. Keep the
// request on its 8-pixel grid, including for images with unaligned dimensions.
IntRect focusDragBounds(int width, int height, int context) => (
  x: -context,
  y: -context,
  w: width ~/ 8 * 8 + 2 * context,
  h: height ~/ 8 * 8 + 2 * context,
);

IntRect fitFocusFrame(IntRect frame, IntRect bounds) {
  final w = math.min(frame.w, bounds.w), h = math.min(frame.h, bounds.h);
  return (
    x: frame.x.clamp(bounds.x, bounds.x + bounds.w - w),
    y: frame.y.clamp(bounds.y, bounds.y + bounds.h - h),
    w: w,
    h: h,
  );
}

// Like the launcher, move the context crop inward before sampling. Only shrink
// an axis when the requested span is larger than the original image itself.
IntRect focusSourceCrop(IntRect frame, int width, int height) =>
    fitFocusFrame(frame, (x: 0, y: 0, w: width, h: height));

extension on InpaintFocus {
  IntRect get frame => (x: x, y: y, w: width, h: height);

  IntRect requestCrop(int w, int h) =>
      cropFromSource ? focusSourceCrop(frame, w, h) : frame;
}

String? focusRegionError(
  IntRect outer,
  int context,
  int width,
  int height, {
  bool legacyPaste = false,
}) {
  if ([outer.x, outer.y, outer.w, outer.h, context].any((v) => v % 8 != 0) ||
      context < 32 ||
      context > 96 ||
      math.min(outer.w, outer.h) <= context * 2) {
    return '框选范围无效：请扩大选区内部或减小上下文边距';
  }
  if (legacyPaste) {
    if (!InpaintFocus(
      x: outer.x,
      y: outer.y,
      width: outer.w,
      height: outer.h,
      context: context,
    ).canPasteOn(width, height)) {
      return '框选范围与原图不匹配';
    }
  } else if (outer !=
      fitFocusFrame(outer, focusDragBounds(width, height, context))) {
    return '框选内框不能超出原图边缘';
  }
  try {
    final crop = legacyPaste ? outer : focusSourceCrop(outer, width, height);
    focusedSendSize(crop.w, crop.h);
  } on ArgumentError {
    return '选区长宽比过大，请调整框选范围';
  }
  return null;
}

({int width, int height}) focusedSendSize(int width, int height) {
  if (width <= 0 || height <= 0) throw ArgumentError('框选尺寸无效');
  final ratio = math.sqrt(1048576 / (width * height));
  final w = (width * ratio).floor() ~/ 64 * 64;
  final h = (height * ratio).floor() ~/ 64 * 64;
  if (math.min(w, h) < 64 || math.max(w, h) > kInpaintMaxSide) {
    throw ArgumentError('选区长宽比过大，请调整框选范围');
  }
  return (width: w, height: h);
}

IntRect? snappedFocusRect(
  ui.Offset start,
  ui.Offset end, {
  bool limitArea = false,
}) {
  int snap(double value) => (value / 8 + 1e-7).floor() * 8;
  final sx = snap(start.dx), sy = snap(start.dy);
  final ex = snap(end.dx), ey = snap(end.dy);
  var w = (ex - sx).abs(), h = (ey - sy).abs();
  if (w == 0 || h == 0) return null;
  if (limitArea && w * h > kSmallFocusMaxPixels) {
    final ratio = math.sqrt(kSmallFocusMaxPixels / (w * h));
    w = (w * ratio).floor() ~/ 8 * 8;
    h = (h * ratio).floor() ~/ 8 * 8;
    if (w == 0 || h == 0) return null;
  }
  return (x: ex >= sx ? sx : sx - w, y: ey >= sy ? sy : sy - h, w: w, h: h);
}

IntRect moveFocusRect(IntRect rect, ui.Offset delta) => (
  x: ((rect.x + delta.dx) / 8).round() * 8,
  y: ((rect.y + delta.dy) / 8).round() * 8,
  w: rect.w,
  h: rect.h,
);

typedef ExpandMargins = ({int left, int top, int right, int bottom});

int alignExpandMargin(int pixels) => math.max(0, (pixels / 64).ceil() * 64);

String? expansionError(int width, int height, ExpandMargins margins) {
  final sides = [margins.left, margins.top, margins.right, margins.bottom];
  if (width <= 0 || height <= 0 || width % 64 != 0 || height % 64 != 0) {
    return '原图宽高需要为 64 的倍数';
  }
  if (sides.any((v) => v < 0 || v % 64 != 0)) {
    return '扩展量需要为非负的 64 像素倍数';
  }
  final w = width + margins.left + margins.right;
  final h = height + margins.top + margins.bottom;
  if (w > kInpaintMaxSide || h > kInpaintMaxSide) {
    return '扩图后每边最多 $kInpaintMaxSide 像素';
  }
  if (w * h > kInpaintMaxPixels) {
    return '整图重绘最多 3,145,728 像素，请减少扩展量';
  }
  return null;
}

/// 移动发送框而不改宽高，原点沿 64 网格且始终在图内。
IntRect moveCropRect(IntRect rect, ui.Offset delta, int width, int height) => (
  x:
      ((rect.x + delta.dx) / 64)
          .round()
          .clamp(0, math.max(0, (width - rect.w) ~/ 64))
          .toInt() *
      64,
  y:
      ((rect.y + delta.dy) / 64)
          .round()
          .clamp(0, math.max(0, (height - rect.h) ~/ 64))
          .toInt() *
      64,
  w: rect.w,
  h: rect.h,
);

/// 8×8 网格遮罩位图。cells 一格一字节,非 0 = 重绘区。
class MaskGrid {
  MaskGrid(this.imgW, this.imgH)
    : gw = (imgW / 8).ceil(),
      gh = (imgH / 8).ceil(),
      cells = Uint8List((imgW / 8).ceil() * (imgH / 8).ceil());

  MaskGrid._(
    this.imgW,
    this.imgH,
    this.gw,
    this.gh,
    this.cells,
    this._nonEmptyCount,
  );

  final int imgW, imgH;
  final int gw, gh;
  final Uint8List cells;
  int _nonEmptyCount = 0;

  bool get isEmpty => _nonEmptyCount == 0;

  int _recount() {
    var n = 0;
    for (var i = 0; i < cells.length; i++) {
      if (cells[i] != 0) {
        cells[i] = 1;
        n++;
      }
    }
    return _nonEmptyCount = n;
  }

  /// 设置单格状态并维护非空格计数;状态实际变化时返回 true。
  bool setCell(int index, int value) {
    final next = value == 0 ? 0 : 1;
    final prevOccupied = cells[index] != 0;
    final nextOccupied = next != 0;
    cells[index] = next;
    if (prevOccupied == nextOccupied) return false;
    _nonEmptyCount += nextOccupied ? 1 : -1;
    return true;
  }

  MaskGrid copy() =>
      MaskGrid._(imgW, imgH, gw, gh, Uint8List.fromList(cells), _nonEmptyCount);

  void restore(Uint8List snapshot) {
    cells.setAll(0, snapshot);
    _recount();
  }

  /// 落盘格式:`[imgW:u32BE][imgH:u32BE][cells…]`。
  ///
  /// 直接存格子而不是光栅化成 PNG —— cells 本来就是每格 1 字节的 0/1,
  /// 一张 1216×832 图才 ~15KB,存 PNG 反而要编解码一遍还更大。
  /// 带上原图尺寸是为了 [decodeInto] 能拒绝尺寸对不上的旧蒙版(扩图/裁切后)。
  Uint8List encode() {
    final out = Uint8List(8 + cells.length);
    ByteData.sublistView(out)
      ..setUint32(0, imgW)
      ..setUint32(4, imgH);
    out.setRange(8, out.length, cells);
    return out;
  }

  /// 把 [encode] 的字节读回本网格;尺寸不符或数据损坏返回 false(调用方保持空白)。
  bool decodeInto(Uint8List data) {
    if (data.length < 8) return false;
    final bd = ByteData.sublistView(data);
    if (bd.getUint32(0) != imgW || bd.getUint32(4) != imgH) return false;
    if (data.length - 8 != cells.length) return false;
    cells.setRange(0, cells.length, data, 8);
    _recount();
    return true;
  }

  void clear() {
    cells.fillRange(0, cells.length, 0);
    _nonEmptyCount = 0;
  }

  void fill() => cells.fillRange(0, cells.length, 1);

  void fillRegion(IntRect rect) {
    for (
      var y = math.max(0, rect.y ~/ 8);
      y < math.min(gh, (rect.y + rect.h) ~/ 8);
      y++
    ) {
      final start = y * gw + math.max(0, rect.x ~/ 8);
      final end = y * gw + math.min(gw, (rect.x + rect.w) ~/ 8);
      if (end > start) cells.fillRange(start.toInt(), end.toInt(), 1);
    }
  }

  /// 方形笔刷落格(对齐 web 桌面端 drawBrush 方块模式):
  /// 以所在格为中心、round(brush/8) 个格的正方形块,网格锚定。
  void paintDot(
    double cx,
    double cy,
    double brush, {
    bool erase = false,
    MaskBrushShape shape = MaskBrushShape.square,
  }) {
    final v = erase ? 0 : 1;
    final gridCount = math.max(1, (brush / 8).round());
    final half = gridCount ~/ 2;
    final sx = (cx / 8).floor() - half;
    final sy = (cy / 8).floor() - half;
    final gx1 = math.min(gw, sx + gridCount);
    final gy1 = math.min(gh, sy + gridCount);
    for (var gy = math.max(0, sy); gy < gy1; gy++) {
      final row = gy * gw;
      for (var gx = math.max(0, sx); gx < gx1; gx++) {
        if (shape == MaskBrushShape.circle) {
          final dx = gx - sx + .5 - gridCount / 2;
          final dy = gy - sy + .5 - gridCount / 2;
          if (dx * dx + dy * dy > gridCount * gridCount / 4) continue;
        }
        setCell(row + gx, v);
      }
    }
  }

  /// 两点间连续落格(步长 4px,对齐 web 方块模式),避免快速滑动断点。
  void paintLine(
    ui.Offset from,
    ui.Offset to,
    double brush, {
    bool erase = false,
    MaskBrushShape shape = MaskBrushShape.square,
  }) {
    final dist = (to - from).distance;
    const step = 4.0;
    final n = (dist / step).ceil();
    for (var i = 0; i <= n; i++) {
      final t = n == 0 ? 0.0 : i / n;
      final p = ui.Offset.lerp(from, to, t)!;
      paintDot(p.dx, p.dy, brush, erase: erase, shape: shape);
    }
  }

  /// 区域内是否有涂抹格子(格中心落在 [r] 内)。局部重绘发送前校验用。
  bool hasCellsIn(IntRect r) {
    final gx0 = math.max(0, r.x ~/ 8);
    final gx1 = math.min(gw - 1, (r.x + r.w) ~/ 8);
    final gy0 = math.max(0, r.y ~/ 8);
    final gy1 = math.min(gh - 1, (r.y + r.h) ~/ 8);
    for (var gy = gy0; gy <= gy1; gy++) {
      for (var gx = gx0; gx <= gx1; gx++) {
        if (cells[gy * gw + gx] != 0) {
          final cx = gx * 8 + 4, cy = gy * 8 + 4;
          if (cx >= r.x && cx < r.x + r.w && cy >= r.y && cy < r.y + r.h) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// 遮罩区域的**并集轮廓**(图像素坐标):只画邻格为空的那些边,
  /// 相邻两格之间的内部边跳过 —— 出来的是外轮廓,不是一片网格线。
  ///
  /// 重绘完成后遮罩改用轮廓显示:55% 实心紫盖住的恰好就是唯一变了的那块,
  /// 挡着没法看结果;轮廓既不遮像素,又还留着"刚才涂的是哪"。
  ui.Path outlinePath() {
    final p = ui.Path();
    bool on(int gx, int gy) =>
        gx >= 0 && gy >= 0 && gx < gw && gy < gh && cells[gy * gw + gx] != 0;
    for (var gy = 0; gy < gh; gy++) {
      for (var gx = 0; gx < gw; gx++) {
        if (!on(gx, gy)) continue;
        final l = gx * 8.0;
        final t = gy * 8.0;
        final r = l + 8;
        final b = t + 8;
        if (!on(gx, gy - 1)) {
          p.moveTo(l, t);
          p.lineTo(r, t);
        }
        if (!on(gx, gy + 1)) {
          p.moveTo(l, b);
          p.lineTo(r, b);
        }
        if (!on(gx - 1, gy)) {
          p.moveTo(l, t);
          p.lineTo(l, b);
        }
        if (!on(gx + 1, gy)) {
          p.moveTo(r, t);
          p.lineTo(r, b);
        }
      }
    }
    return p;
  }

  /// 遮罩格子的显示矩形集合(图像素坐标,行内连续格子合并)。
  List<ui.Rect> displayRects() {
    final rects = <ui.Rect>[];
    for (var gy = 0; gy < gh; gy++) {
      var runStart = -1;
      for (var gx = 0; gx <= gw; gx++) {
        final on = gx < gw && cells[gy * gw + gx] != 0;
        if (on && runStart < 0) runStart = gx;
        if (!on && runStart >= 0) {
          rects.add(
            ui.Rect.fromLTWH(
              runStart * 8.0,
              gy * 8.0,
              (gx - runStart) * 8.0,
              8.0,
            ),
          );
          runStart = -1;
        }
      }
    }
    return rects;
  }
}

/// 涂抹格子的包围盒(图像素,贴 8px 网格,夹在图内);无涂抹返回 null。
IntRect? maskBounds(MaskGrid g) {
  var minGx = g.gw, minGy = g.gh, maxGx = -1, maxGy = -1;
  for (var gy = 0; gy < g.gh; gy++) {
    for (var gx = 0; gx < g.gw; gx++) {
      if (g.cells[gy * g.gw + gx] != 0) {
        if (gx < minGx) minGx = gx;
        if (gx > maxGx) maxGx = gx;
        if (gy < minGy) minGy = gy;
        if (gy > maxGy) maxGy = gy;
      }
    }
  }
  if (maxGx < 0) return null;
  final x = minGx * 8, y = minGy * 8;
  return (
    x: x,
    y: y,
    w: math.min(g.imgW, (maxGx + 1) * 8) - x,
    h: math.min(g.imgH, (maxGy + 1) * 8) - y,
  );
}

/// 遮罩涂抹区域的紧凑包围盒(对齐 web `calculateCropRect`):
/// bbox + [padding],最小 [minSize],clamp 图内;
/// 面积占比 ≥90% 或无涂抹时返回 null(等效全图,不值得裁)。
IntRect? tightCropRect(MaskGrid g, {int padding = 128, int minSize = 256}) {
  final m = maskBounds(g);
  if (m == null) return null; // 无涂抹

  var x0 = math.max(0, m.x - padding);
  var y0 = math.max(0, m.y - padding);
  var x1 = math.min(g.imgW, m.x + m.w + padding);
  var y1 = math.min(g.imgH, m.y + m.h + padding);

  // 最小尺寸:不足则向两侧对称扩(贴边时向另一侧让)
  if (x1 - x0 < minSize) {
    final grow = minSize - (x1 - x0);
    x0 = math.max(0, x0 - grow ~/ 2);
    x1 = math.min(g.imgW, x0 + minSize);
    x0 = math.max(0, x1 - minSize);
  }
  if (y1 - y0 < minSize) {
    final grow = minSize - (y1 - y0);
    y0 = math.max(0, y0 - grow ~/ 2);
    y1 = math.min(g.imgH, y0 + minSize);
    y0 = math.max(0, y1 - minSize);
  }

  final area = (x1 - x0) * (y1 - y0);
  if (area >= g.imgW * g.imgH * 0.9) return null; // 占比过大,等效全图
  return (x: x0, y: y0, w: x1 - x0, h: y1 - y0);
}

/// 发送框:把 tight 区域扩展到**原图的 64px 网格**(左/上边界向下对齐、
/// 右/下边界向上对齐)。x/y 必须落在网格线上——原图遮罩已按 8×8 网格
/// 量化,若裁切原点不对齐,子图内遮罩相对 VAE 网格相位错开,圆刷边缘
/// 会出块状伪影(对齐 web `maskCrop.ts` 的修复版实现)。
/// 原图本身非 64 倍数时无法两全,优先保证发送尺寸合法。
IntRect alignSendRect(IntRect tight, int fullW, int fullH) {
  const grid = 64;
  var x = tight.x ~/ grid * grid;
  var y = tight.y ~/ grid * grid;
  final right = math.min(fullW, ((tight.x + tight.w) / grid).ceil() * grid);
  final bottom = math.min(fullH, ((tight.y + tight.h) / grid).ceil() * grid);

  var w = right - x;
  var h = bottom - y;
  // 夹到原图边后尺寸不再是 64 倍数(非对齐图)→ 回退 floor(原图/64)*64
  if (w > fullW || w % grid != 0) w = math.max(grid, fullW ~/ grid * grid);
  if (h > fullH || h % grid != 0) h = math.max(grid, fullH ~/ grid * grid);
  if (x + w > fullW) x = math.max(0, fullW - w);
  if (y + h > fullH) y = math.max(0, fullH - h);

  // 尽量把 tight 的右/下边缘包含进发送区
  final tr = tight.x + tight.w;
  final tb = tight.y + tight.h;
  if (tr > x + w) x = math.min(fullW - w, tr - w);
  if (tb > y + h) y = math.min(fullH - h, tb - h);
  return (x: x, y: y, w: w, h: h);
}

/// 把发送框收进 [maxSide]×[maxSide]([maxSide] 须是 64 的倍数)。
/// 横竖各自处理,放得下的方向原样返回。
///
/// 放不下就在 [rect] 里挑一段 [maxSide] 长的窗口,起点从 rect 起点按 64 步进
/// (不破坏网格对齐):先尽量多盖 [focus](遮罩本体),再尽量多留 [keep]
/// (用户拉过的框),都一样时贴着 focus 居中。
IntRect capSendRect(
  IntRect rect,
  int maxSide, {
  IntRect? focus,
  IntRect? keep,
}) {
  final (x, w) = _capAxis(rect, maxSide, focus, keep, vertical: false);
  final (y, h) = _capAxis(rect, maxSide, focus, keep, vertical: true);
  return (x: x, y: y, w: w, h: h);
}

/// [capSendRect] 的单方向版本,返回 (起点, 长度)。
(int, int) _capAxis(
  IntRect rect,
  int cap,
  IntRect? focus,
  IntRect? keep, {
  required bool vertical,
}) {
  int at(IntRect r) => vertical ? r.y : r.x;
  int len(IntRect r) => vertical ? r.h : r.w;
  final pos = at(rect), span = len(rect);
  if (span <= cap) return (pos, span);
  // 窗口 [s, s+cap) 与 r 在这个方向上重叠的长度
  int cover(int s, IntRect? r) => r == null
      ? 0
      : math.max(0, math.min(s + cap, at(r) + len(r)) - math.max(s, at(r)));
  final center = focus == null ? pos + span / 2 : at(focus) + len(focus) / 2;
  var best = pos, bestF = -1, bestK = -1;
  var bestD = double.infinity;
  for (var s = pos; s + cap <= pos + span; s += 64) {
    final f = cover(s, focus), k = cover(s, keep);
    final d = (s + cap / 2 - center).abs();
    if (f > bestF || (f == bestF && (k > bestK || (k == bestK && d < bestD)))) {
      best = s;
      bestF = f;
      bestK = k;
      bestD = d;
    }
  }
  return (best, cap);
}

/// 网格导出黑白 mask PNG(白=重绘区)。[region] 非空时输出该区域
/// (坐标相对原图,尺寸=region;框外格子自然丢弃),空时输出整图尺寸。
Future<Uint8List> maskToPng(
  MaskGrid g, {
  IntRect? region,
  int? outW,
  int? outH,
}) async {
  final rw = region?.w ?? g.imgW;
  final rh = region?.h ?? g.imgH;
  final ox = region?.x ?? 0;
  final oy = region?.y ?? 0;
  final w = outW ?? rw;
  final h = outH ?? rh;

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0));
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
    ui.Paint()..color = const ui.Color(0xFF000000),
  );
  final white = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
  if (w == rw && h == rh) {
    for (final r in g.displayRects()) {
      final shifted = r.shift(ui.Offset(-ox * 1.0, -oy * 1.0));
      if (shifted.right <= 0 ||
          shifted.bottom <= 0 ||
          shifted.left >= w ||
          shifted.top >= h) {
        continue;
      }
      canvas.drawRect(shifted, white);
    }
  } else {
    bool on(int px, int py) {
      final gx = px ~/ 8, gy = py ~/ 8;
      return px >= 0 &&
          py >= 0 &&
          gx < g.gw &&
          gy < g.gh &&
          g.cells[gy * g.gw + gx] != 0;
    }

    final sgw = (w / 8).ceil(), sgh = (h / 8).ceil();
    for (var sy = 0; sy < sgh; sy++) {
      final py = oy + ((sy * 8 + 4) * rh / h).floor();
      var runStart = -1;
      for (var sx = 0; sx <= sgw; sx++) {
        final hit = sx < sgw && on(ox + ((sx * 8 + 4) * rw / w).floor(), py);
        if (hit && runStart < 0) runStart = sx;
        if (!hit && runStart >= 0) {
          canvas.drawRect(
            ui.Rect.fromLTWH(
              runStart * 8.0,
              sy * 8.0,
              (sx - runStart) * 8.0,
              8,
            ),
            white,
          );
          runStart = -1;
        }
      }
    }
  }
  return pictureToPng(recorder.endRecording(), w, h);
}

/// 从 PNG 裁出子区(像素精确),输出 PNG。
Future<Uint8List> cropPng(
  Uint8List src,
  IntRect rect, {
  int? outW,
  int? outH,
}) => withDecodedImage(src, (image) async {
  final w = outW ?? rect.w, h = outH ?? rect.h;
  final source = ui.Rect.fromLTWH(
    rect.x.toDouble(),
    rect.y.toDouble(),
    rect.w.toDouble(),
    rect.h.toDouble(),
  );
  final dest = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder, dest).drawImageRect(
    image,
    source,
    dest,
    ui.Paint()
      ..filterQuality = (w == rect.w && h == rect.h)
          ? ui.FilterQuality.none
          : ui.FilterQuality.medium,
  );
  return pictureToPng(recorder.endRecording(), w, h);
});

/// 扩图发送底图(对齐 web 桌面端 handleGenerate 扩图分支):
/// 白底 (imgW+padL+padR)×(imgH+padT+padB) 画布,原图贴在 (padL, padT)。
Future<Uint8List> buildExpandImage(
  Uint8List src, {
  required int padL,
  required int padT,
  required int padR,
  required int padB,
}) async {
  return withDecodedImage(src, (img) async {
    final error = expansionError(img.width, img.height, (
      left: padL,
      top: padT,
      right: padR,
      bottom: padB,
    ));
    if (error != null) {
      throw ArgumentError(error);
    }
    final w = img.width + padL + padR;
    final h = img.height + padT + padB;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
    );
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    canvas.drawImage(img, ui.Offset(padL * 1.0, padT * 1.0), ui.Paint());
    final picture = recorder.endRecording();
    return pictureToPng(picture, w, h);
  });
}

/// 扩图 mask:全白(新增区=重绘),原图覆盖区黑(保留)。
/// 原图 64 对齐 + padding 恒 64 倍数,边界天然落 8×8 网格,无需再量化。
Future<Uint8List> buildExpandMask({
  required int imgW,
  required int imgH,
  required int padL,
  required int padT,
  required int padR,
  required int padB,
  MaskGrid? grid,
}) async {
  final error = expansionError(imgW, imgH, (
    left: padL,
    top: padT,
    right: padR,
    bottom: padB,
  ));
  if (error != null) throw ArgumentError(error);
  final w = imgW + padL + padR;
  final h = imgH + padT + padB;

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0));
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(padL * 1.0, padT * 1.0, imgW * 1.0, imgH * 1.0),
    ui.Paint()..color = const ui.Color(0xFF000000),
  );
  if (grid != null && grid.imgW == imgW && grid.imgH == imgH) {
    canvas.save();
    canvas.translate(padL.toDouble(), padT.toDouble());
    canvas.clipRect(ui.Rect.fromLTWH(0, 0, imgW.toDouble(), imgH.toDouble()));
    final white = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
    for (final rect in grid.displayRects()) {
      canvas.drawRect(rect, white);
    }
    canvas.restore();
  }
  final picture = recorder.endRecording();
  return pictureToPng(picture, w, h);
}

/// Select only painted cells inside the context border. With no interior
/// strokes, the entire interior is selected; marks elsewhere do not prevent it.
MaskGrid focusedSelection(MaskGrid grid, IntRect outer, int context) {
  final error = focusRegionError(outer, context, grid.imgW, grid.imgH);
  if (error != null) throw ArgumentError(error);
  final inner = focusedInnerRect(outer, context);
  final selected = MaskGrid(grid.imgW, grid.imgH);
  var painted = false;
  for (
    var y = math.max(0, inner.y ~/ 8);
    y < math.min(grid.gh, (inner.y + inner.h) ~/ 8);
    y++
  ) {
    for (
      var x = math.max(0, inner.x ~/ 8);
      x < math.min(grid.gw, (inner.x + inner.w) ~/ 8);
      x++
    ) {
      if (grid.cells[y * grid.gw + x] != 0) {
        selected.setCell(y * selected.gw + x, 1);
        painted = true;
      }
    }
  }
  if (!painted) selected.fillRegion(inner);
  return selected;
}

/// Prepare a focused request while retaining the unscaled source geometry.
/// The caller supplies a snapshot; this method also copies the editable grid
/// before yielding, so subsequent edits cannot alter a request in preparation.
Future<({InpaintJob job, int width, int height})> prepareFocusedInpaint({
  required Uint8List original,
  required MaskGrid grid,
  required IntRect outer,
  int context = 32,
  required double strength,
  String? sourceId,
}) async {
  final error = focusRegionError(outer, context, grid.imgW, grid.imgH);
  if (error != null) throw ArgumentError(error);
  final rawGrid = grid.encode();
  final crop = focusSourceCrop(outer, grid.imgW, grid.imgH);
  final prepared = await compute(_prepareFocus, (
    original: original,
    grid: rawGrid,
    width: grid.imgW,
    height: grid.imgH,
    outer: outer,
    crop: crop,
    context: context,
  ));
  final inner = focusedInnerRect(outer, context);
  final size = focusedSendSize(crop.w, crop.h);
  return (
    width: size.width,
    height: size.height,
    job: InpaintJob(
      image: prepared.image,
      mask: prepared.mask,
      strength: strength,
      sourceId: sourceId,
      grid: rawGrid,
      paste: InpaintPaste(
        original: original,
        sendX: crop.x,
        sendY: crop.y,
        tightX: inner.x,
        tightY: inner.y,
        tightW: inner.w,
        tightH: inner.h,
        outW: grid.imgW,
        outH: grid.imgH,
        focus: InpaintFocus(
          x: outer.x,
          y: outer.y,
          width: outer.w,
          height: outer.h,
          context: context,
          cropFromSource: true,
        ),
        focusMask: prepared.selection,
      ),
    ),
  );
}

typedef _FocusPreparation = ({
  Uint8List original,
  Uint8List grid,
  int width,
  int height,
  IntRect outer,
  IntRect crop,
  int context,
});

({Uint8List image, Uint8List mask, Uint8List selection}) _prepareFocus(
  _FocusPreparation input,
) {
  final decoded = image_lib.decodeImage(input.original);
  if (decoded == null ||
      decoded.width != input.width ||
      decoded.height != input.height) {
    throw ArgumentError('重绘底图尺寸与蒙版不一致');
  }
  final source = decoded.hasPalette
      ? decoded.convert(format: image_lib.Format.uint8, numChannels: 4)
      : decoded;
  final grid = MaskGrid(input.width, input.height);
  if (!grid.decodeInto(input.grid)) throw ArgumentError('重绘蒙版无效');
  final selection = focusedSelection(grid, input.outer, input.context);
  final region = input.crop;
  final size = focusedSendSize(region.w, region.h);
  final crop = image_lib.copyCrop(
    source,
    x: region.x,
    y: region.y,
    width: region.w,
    height: region.h,
  );
  final image = image_lib.copyResize(
    crop,
    width: size.width,
    height: size.height,
    interpolation: image_lib.Interpolation.cubic,
  );
  final raw = image_lib.Image(
    width: region.w,
    height: region.h,
    numChannels: 3,
  );
  final white = image_lib.ColorRgb8(255, 255, 255);
  for (final rect in selection.displayRects()) {
    image_lib.fillRect(
      raw,
      x1: rect.left.toInt() - region.x,
      y1: rect.top.toInt() - region.y,
      x2: rect.right.toInt() - region.x - 1,
      y2: rect.bottom.toInt() - region.y - 1,
      color: white,
    );
  }
  final resized = image_lib.copyResize(
    raw,
    width: size.width,
    height: size.height,
    interpolation: image_lib.Interpolation.nearest,
  );
  // Resizing can split a latent cell. Any selected request pixel selects its
  // whole 8×8 cell, just as when a mask is painted at the request resolution.
  final requestGrid = MaskGrid(size.width, size.height);
  for (final pixel in resized) {
    if (pixel.r > 128) {
      requestGrid.setCell((pixel.y ~/ 8) * requestGrid.gw + pixel.x ~/ 8, 1);
    }
  }
  final mask = image_lib.Image(
    width: size.width,
    height: size.height,
    numChannels: 3,
  );
  for (final rect in requestGrid.displayRects()) {
    image_lib.fillRect(
      mask,
      x1: rect.left.toInt(),
      y1: rect.top.toInt(),
      x2: rect.right.toInt() - 1,
      y2: rect.bottom.toInt() - 1,
      color: white,
    );
  }
  return (
    image: Uint8List.fromList(image_lib.encodePng(image)),
    mask: Uint8List.fromList(image_lib.encodePng(mask)),
    selection: selection.encode(),
  );
}

/// Resize the generated request to its original outer rectangle and replace
/// only its effective interior mask. Context and unselected pixels remain
/// byte-for-byte unchanged, including transparent source pixels.
Future<Uint8List> pasteFocusedInpaint({
  required InpaintJob job,
  required Uint8List patch,
  bool preview = false,
}) {
  final paste = job.paste;
  if (paste == null || paste.focus == null || paste.focusMask == null) {
    throw ArgumentError('缺少框选重绘的原图或蒙版');
  }
  return compute(_pasteFocus, (
    original: paste.original,
    patch: patch,
    focus: paste.focus!,
    selection: paste.focusMask!,
    width: paste.outW,
    height: paste.outH,
    preview: preview,
  ));
}

typedef _FocusComposite = ({
  Uint8List original,
  Uint8List patch,
  InpaintFocus focus,
  Uint8List selection,
  int width,
  int height,
  bool preview,
});

Uint8List _pasteFocus(_FocusComposite input) {
  final focus = input.focus;
  final outer = focus.frame;
  final crop = focus.requestCrop(input.width, input.height);
  final error = focusRegionError(
    outer,
    focus.context,
    input.width,
    input.height,
    legacyPaste: !focus.cropFromSource,
  );
  if (error != null) throw ArgumentError(error);
  final base = image_lib.decodeImage(input.original);
  final patch = image_lib.decodeImage(input.patch);
  if (base == null ||
      base.width != input.width ||
      base.height != input.height ||
      patch == null) {
    throw ArgumentError('重绘图像尺寸与画布不一致');
  }
  final size = focusedSendSize(crop.w, crop.h);
  if (!input.preview &&
      (patch.width != size.width || patch.height != size.height)) {
    throw ArgumentError('重绘结果尺寸与发送尺寸不一致，已停止合成');
  }
  final selected = MaskGrid(input.width, input.height);
  if (!selected.decodeInto(input.selection) || selected.isEmpty) {
    throw ArgumentError('框选重绘蒙版缺失或损坏');
  }
  var generated = image_lib.copyResize(
    patch.hasPalette
        ? patch.convert(format: image_lib.Format.uint8, numChannels: 4)
        : patch,
    width: crop.w,
    height: crop.h,
    interpolation: image_lib.Interpolation.cubic,
  );
  final inner = focusedInnerRect(outer, focus.context);
  // Indexed and grayscale pixels cannot accept arbitrary generated colors.
  // Expand them to RGBA while preserving the source's actual color values.
  final output = base.hasPalette
      ? base.convert(format: image_lib.Format.uint8, numChannels: 4)
      : base.numChannels == 4
      ? base
      : base.convert(numChannels: 4);
  if (generated.format != output.format) {
    generated = generated.convert(format: output.format, numChannels: 4);
  }
  for (
    var y = math.max(0, inner.y);
    y < math.min(input.height, inner.y + inner.h);
    y++
  ) {
    for (
      var x = math.max(0, inner.x);
      x < math.min(input.width, inner.x + inner.w);
      x++
    ) {
      if (selected.cells[(y ~/ 8) * selected.gw + x ~/ 8] == 0) continue;
      output.setPixel(x, y, generated.getPixel(x - crop.x, y - crop.y));
    }
  }
  // Source pixels stay exact, while exported parameters must describe the new
  // generation. Do not clear alpha LSBs here: that would change protected pixels.
  output.textData = null;
  final png = Uint8List.fromList(image_lib.encodePng(output));
  final encoded = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(png, 0, png.length - 12));
  for (final chunk in _focusResultTextChunks(
    input.patch,
    input.width,
    input.height,
  )) {
    encoded.add(chunk);
  }
  encoded.add(Uint8List.sublistView(png, png.length - 12));
  return encoded.takeBytes();
}

/// Retain the generated PNG's text chunks, including UTF-8 iTXt unsupported by
/// the image package. Rewrite only Comment dimensions for the pasted canvas.
Iterable<Uint8List> _focusResultTextChunks(
  Uint8List patch,
  int width,
  int height,
) sync* {
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  if (patch.length < 8) return;
  for (var i = 0; i < 8; i++) {
    if (patch[i] != signature[i]) return;
  }
  final data = ByteData.sublistView(patch);
  for (var offset = 8; offset + 12 <= patch.length;) {
    final length = data.getUint32(offset);
    final end = offset + 12 + length;
    if (end > patch.length) return;
    final type = String.fromCharCodes(patch, offset + 4, offset + 8);
    if (type == 'tEXt' || type == 'iTXt' || type == 'zTXt') {
      final payload = Uint8List.sublistView(patch, offset + 8, end - 4);
      final split = payload.indexOf(0);
      Uint8List? replacement;
      if (split > 0 &&
          latin1.decode(payload.sublist(0, split)).toLowerCase() == 'comment') {
        try {
          var start = split + 1;
          var compressed = false;
          if (type == 'iTXt') {
            compressed = payload[start] == 1;
            if (payload[start] > 1 || payload[start + 1] != 0) {
              throw const FormatException('Unsupported PNG text compression');
            }
            start += 2;
            for (var segment = 0; segment < 2; segment++) {
              final zero = payload.indexOf(0, start);
              if (zero < 0) throw const FormatException('Invalid PNG text');
              start = zero + 1;
            }
          } else if (type == 'zTXt') {
            if (payload[start++] != 0) {
              throw const FormatException('Unsupported PNG text compression');
            }
            compressed = true;
          }
          final raw = payload.sublist(start);
          final text = compressed ? const ZLibDecoder().decodeBytes(raw) : raw;
          final comment = jsonDecode(
            type == 'iTXt' ? utf8.decode(text) : latin1.decode(text),
          );
          if (comment is Map<String, dynamic>) {
            comment['width'] = width;
            comment['height'] = height;
            final body = Uint8List.fromList([
              ...ascii.encode('iTXtComment'),
              0,
              0,
              0,
              0,
              0,
              ...utf8.encode(jsonEncode(comment)),
            ]);
            replacement =
                (BytesBuilder(copy: false)
                      ..add(
                        (ByteData(
                          4,
                        )..setUint32(0, body.length - 4)).buffer.asUint8List(),
                      )
                      ..add(body)
                      ..add(
                        (ByteData(
                          4,
                        )..setUint32(0, getCrc32(body))).buffer.asUint8List(),
                      ))
                    .takeBytes();
          }
        } catch (_) {
          // Invalid optional metadata must not discard a successful image.
        }
      }
      yield replacement ?? Uint8List.sublistView(patch, offset, end);
    }
    offset = end;
  }
}

/// 局部重绘结果贴回:以原图为底,把 patch(发送框尺寸)中对应
/// tight 区域的部分贴到原图 tight 位置(对齐 web:只覆盖紧凑区,
/// 其余保持原像素,减少 VAE 往返色差影响范围)。输出整图 PNG。
Future<Uint8List> pasteBack({
  required Uint8List original,
  required Uint8List patch,
  required IntRect send,
  required IntRect tight,
}) async {
  return withDecodedImage(original, (base) async {
    return withDecodedImage(patch, (patchImg) async {
      final w = base.width, h = base.height;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
      );
      canvas.drawImage(base, ui.Offset.zero, ui.Paint());
      canvas.drawImageRect(
        patchImg,
        ui.Rect.fromLTWH(
          (tight.x - send.x) * 1.0,
          (tight.y - send.y) * 1.0,
          tight.w * 1.0,
          tight.h * 1.0,
        ),
        ui.Rect.fromLTWH(
          tight.x * 1.0,
          tight.y * 1.0,
          tight.w * 1.0,
          tight.h * 1.0,
        ),
        ui.Paint(),
      );
      final picture = recorder.endRecording();
      return pictureToPng(picture, w, h);
    });
  });
}

/// 重绘编辑器的工具偏好。
///
/// 只记**「我习惯怎么用」**,不记**「这一张要怎么处理」**。所以:
///  * 记:笔刷、强度、偏位、上次停在哪一档、打码的样式与颜色;
///  * 不记:画笔/橡皮(上次停在橡皮的话,下次进来空遮罩选着橡皮,什么也擦不了)、
///    局部框(那是这一张发多大范围)、马赛克块大小(**故意**每次按图长边重算,
///    记住会让不同尺寸的图强度乱跳)。
class InpaintPrefs {
  const InpaintPrefs({
    this.brush = 50, // 笔刷直径(图像素),对齐 web 默认
    this.strength = 0.7,
    this.assist = false,
    this.brushShape = MaskBrushShape.square,
    this.mode = 'paint',
    this.limitFocusArea = false,
    this.censorStyle = 'mosaic',
    this.censorColor = 0xFF000000,
  });

  final double brush;
  final double strength;

  /// 偏位套杆:光标偏于触点上方,手指不挡涂抹点。用不用是个人习惯。
  final bool assist;
  final MaskBrushShape brushShape;

  /// 上次停在哪一档:`paint` / `expand` / `censor`。
  ///
  /// **存字符串而不是枚举下标** —— 下标会随枚举顺序变动而错位,而这份数据
  /// 是要跨版本读回来的。认不出的值一律回落 `paint`。
  final String mode;
  final bool limitFocusArea;

  /// 打码样式:`mosaic` / `solid`。同样存字符串,理由同上。
  final String censorStyle;

  /// 打码的纯色填充色(0xAARRGGBB)。
  final int censorColor;

  Map<String, dynamic> toJson() => {
    'brush': brush,
    'strength': strength,
    'assist': assist,
    'brushShape': brushShape.name,
    'mode': mode,
    'limitFocusArea': limitFocusArea,
    'censorStyle': censorStyle,
    'censorColor': censorColor,
  };

  factory InpaintPrefs.fromJson(Map<String, dynamic> j) => InpaintPrefs(
    brush: ((j['brush'] as num?)?.toDouble() ?? 50).clamp(4, 400),
    strength: ((j['strength'] as num?)?.toDouble() ?? 0.7).clamp(0.01, 1.0),
    assist: j['assist'] == true,
    brushShape: j['brushShape'] == 'circle'
        ? MaskBrushShape.circle
        : MaskBrushShape.square,
    limitFocusArea: j['limitFocusArea'] == true,
    mode: switch (j['mode']) {
      'expand' => 'expand',
      'censor' => 'censor',
      _ => 'paint',
    },
    censorStyle: j['censorStyle'] == 'solid' ? 'solid' : 'mosaic',
    censorColor: (j['censorColor'] as num?)?.toInt() ?? 0xFF000000,
  );
}

const _inpaintPrefsKey = 'inpaint_prefs';

/// 同步读:PrefsStore 的内存表在 AppStores.open 时已经装满,所以这里没有
/// 「首帧还没读出来」那一档 —— 面板一开就是上次的手感,不会先跳回默认值。
final inpaintPrefsProvider =
    NotifierProvider<InpaintPrefsNotifier, InpaintPrefs>(
      InpaintPrefsNotifier.new,
    );

class InpaintPrefsNotifier extends Notifier<InpaintPrefs> {
  @override
  InpaintPrefs build() {
    try {
      final raw = ref.read(prefsStoreProvider).get(_inpaintPrefsKey);
      if (raw == null || raw.isEmpty) return const InpaintPrefs();
      return InpaintPrefs.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const InpaintPrefs(); // 损坏/无 AppStores(测试)按默认
    }
  }

  /// 关面板时存一次。**不在滑杆每一跳都写** —— 那是每帧一次整份 JSON 落盘。
  Future<void> save(InpaintPrefs p) async {
    state = p;
    try {
      await ref
          .read(prefsStoreProvider)
          .write(key: _inpaintPrefsKey, value: jsonEncode(p.toJson()));
    } catch (_) {} // 写失败只影响下次恢复
  }
}

/// 混合遮罩外扩的格数(8px 一格)与模糊半径、遍数,与官方一致。
const _blendDilateCells = 4;
const _blendBlurRadius = 20;
const _blendBlurPasses = 2;

/// 重绘成图混回底图用的 alpha(w×h,一像素一字节,255 = 全取成图)。
///
/// [cells] 是发送遮罩的 8×8 格(gw×gh,非 0 = 重绘):外扩 [_blendDilateCells] 格、
/// 放大回像素后做 [_blendBlurPasses] 遍半径 [_blendBlurRadius] 的盒式模糊(边缘按
/// 最近像素延伸)。过渡带落在遮罩外圈,遮罩内恒为成图、远处恒为原图。
Uint8List inpaintBlendAlpha(Uint8List cells, int gw, int gh, int w, int h) {
  const d = _blendDilateCells;
  final grown = Uint8List(gw * gh);
  for (var gy = 0; gy < gh; gy++) {
    for (var gx = 0; gx < gw; gx++) {
      if (cells[gy * gw + gx] == 0) continue;
      for (var y = math.max(0, gy - d); y <= math.min(gh - 1, gy + d); y++) {
        grown.fillRange(
          y * gw + math.max(0, gx - d),
          y * gw + math.min(gw, gx + d + 1),
          1,
        );
      }
    }
  }
  var a = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final row = (y >> 3) * gw;
    for (var x = 0; x < w; x++) {
      if (grown[row + (x >> 3)] != 0) a[y * w + x] = 255;
    }
  }
  for (var i = 0; i < _blendBlurPasses; i++) {
    a = _boxBlur(a, w, h, _blendBlurRadius);
  }
  return a;
}

Uint8List _blendAlphaJob((Uint8List, int, int, int, int) a) =>
    inpaintBlendAlpha(a.$1, a.$2, a.$3, a.$4, a.$5);

/// 单通道盒式模糊,窗口 2r+1,边缘按最近像素延伸。
Uint8List _boxBlur(Uint8List src, int w, int h, int r) {
  final rows = Int32List(w * h); // 横向窗口和
  for (var y = 0; y < h; y++) {
    final o = y * w;
    var sum = 0;
    for (var k = -r; k <= r; k++) {
      sum += src[o + k.clamp(0, w - 1)];
    }
    for (var x = 0; x < w; x++) {
      rows[o + x] = sum;
      sum += src[o + math.min(x + r + 1, w - 1)] - src[o + math.max(x - r, 0)];
    }
  }
  final out = Uint8List(w * h);
  final div = (2 * r + 1) * (2 * r + 1);
  for (var x = 0; x < w; x++) {
    var sum = 0;
    for (var k = -r; k <= r; k++) {
      sum += rows[k.clamp(0, h - 1) * w + x];
    }
    for (var y = 0; y < h; y++) {
      out[y * w + x] = (sum + div ~/ 2) ~/ div;
      sum +=
          rows[math.min(y + r + 1, h - 1) * w + x] -
          rows[math.max(y - r, 0) * w + x];
    }
  }
  return out;
}

/// 重绘成图按羽化遮罩混回底图,输出底图尺寸的 PNG。
///
/// [base]:局部重绘是原图,整图 / 扩图是发出去的那张底图;[patch] 与 [mask] 是
/// 发送尺寸的成图和黑白遮罩(白 = 重绘)。它们在 [base] 里占的区域左上角是
/// ([x], [y]),大小 [regionW]×[regionH](不给 = 发送尺寸;局部框放大发送时
/// 成图与羽化遮罩一起缩回这个大小,同官方)。
/// 混合按预乘 alpha 线性插值:透明成图在遮罩里照样透明,不会透出底图。
/// 成图里的 PNG 文本块(生成参数)搬到输出上。
Future<({Uint8List png, int width, int height})> blendInpaintResult({
  required Uint8List base,
  required Uint8List patch,
  required Uint8List mask,
  int x = 0,
  int y = 0,
  int? regionW,
  int? regionH,
}) async {
  return withDecodedImage(
    base,
    (baseImg) => withDecodedImage(
      patch,
      (patchImg) => withDecodedImage(mask, (maskImg) async {
        ui.Image? alphaImg;
        try {
          final w = patchImg.width, h = patchImg.height;
          if (maskImg.width != w || maskImg.height != h) {
            throw StateError(
              '成图 $w×$h 与遮罩 ${maskImg.width}×${maskImg.height} 尺寸不符',
            );
          }
          // 每格取格心像素判定
          final rgba = (await maskImg.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!.buffer.asUint8List();
          final gw = (w / 8).ceil(), gh = (h / 8).ceil();
          final cells = Uint8List(gw * gh);
          for (var gy = 0; gy < gh; gy++) {
            final py = math.min(h - 1, gy * 8 + 4);
            for (var gx = 0; gx < gw; gx++) {
              final px = math.min(w - 1, gx * 8 + 4);
              if (rgba[(py * w + px) * 4] > 127) cells[gy * gw + gx] = 1;
            }
          }
          final alpha = await compute(_blendAlphaJob, (cells, gw, gh, w, h));
          final pixels = Uint8List(w * h * 4);
          for (var i = 0; i < alpha.length; i++) {
            final v = alpha[i];
            pixels
              ..[i * 4] = v
              ..[i * 4 + 1] = v
              ..[i * 4 + 2] = v
              ..[i * 4 + 3] = v;
          }
          final done = Completer<ui.Image>();
          ui.decodeImageFromPixels(
            pixels,
            w,
            h,
            ui.PixelFormat.rgba8888,
            done.complete,
          );
          alphaImg = await done.future;

          final bw = baseImg.width, bh = baseImg.height;
          final rw = regionW != null && regionW > 0 ? regionW : w;
          final rh = regionH != null && regionH > 0 ? regionH : h;
          final src = ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0);
          final dst = ui.Rect.fromLTWH(x * 1.0, y * 1.0, rw * 1.0, rh * 1.0);
          // 缩回区域时成图与遮罩同一种采样;缩小用 medium(带 mipmap),high 缩小会出锯齿
          final q = rw == w && rh == h
              ? ui.FilterQuality.none
              : ui.FilterQuality.medium;
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(
            recorder,
            ui.Rect.fromLTWH(0, 0, bw * 1.0, bh * 1.0),
          );
          canvas.drawImage(baseImg, ui.Offset.zero, ui.Paint());
          // 底图 × (1 - a) 与 成图 × a 相加
          canvas.drawImageRect(
            alphaImg,
            src,
            dst,
            ui.Paint()
              ..blendMode = ui.BlendMode.dstOut
              ..filterQuality = q,
          );
          canvas.saveLayer(dst, ui.Paint()..blendMode = ui.BlendMode.plus);
          canvas.drawImageRect(
            patchImg,
            src,
            dst,
            ui.Paint()..filterQuality = q,
          );
          canvas.drawImageRect(
            alphaImg,
            src,
            dst,
            ui.Paint()
              ..blendMode = ui.BlendMode.dstIn
              ..filterQuality = q,
          );
          canvas.restore();
          final picture = recorder.endRecording();
          final png = await pictureToPng(picture, bw, bh);
          return (png: withPngTextFrom(png, patch), width: bw, height: bh);
        } finally {
          alphaImg?.dispose();
        }
      }),
    ),
  );
}
