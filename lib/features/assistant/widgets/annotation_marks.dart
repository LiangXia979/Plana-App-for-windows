part of 'image_annotation.dart';

enum _Tool {
  select,
  pen,
  text,
  arrow,
  rectangle,
  ellipse,
  line,
  comment,
  eraser;

  bool get label => this == text || this == comment;
  bool get shape =>
      this == arrow || this == rectangle || this == ellipse || this == line;
}

/// Committed marks live in source pixels. The viewport and the exported PNG
/// use the same drawing code, including the text wrapping and callout placement.
class _Mark {
  const _Mark(this.tool, this.points, this.color, this.width, {this.text});

  final _Tool tool;
  final List<Offset> points;
  final Color color;
  final double width;
  final String? text;

  _Mark copyWith({
    List<Offset>? points,
    Color? color,
    double? width,
    String? text,
  }) => _Mark(
    tool,
    points ?? this.points,
    color ?? this.color,
    width ?? this.width,
    text: text ?? this.text,
  );

  Rect get _extent {
    var r = points.first & Size.zero;
    for (final point in points.skip(1)) {
      r = r.expandToInclude(point & Size.zero);
    }
    return r;
  }

  _Mark move(Offset start, Offset delta, Size image) {
    // Keep the target fixed when dragging a comment out of the way.
    if (tool == _Tool.comment) {
      final layout = _LabelLayout(this, image);
      final bubble = layout.rect;
      layout.dispose();
      final target = points.first;
      if (bubble.contains(start) && (start - target).distance > width * 2) {
        return copyWith(points: [target, bubble.topLeft + delta]);
      }
      final moved = target + delta;
      return copyWith(
        points: [
          Offset(
            moved.dx.clamp(0, image.width),
            moved.dy.clamp(0, image.height),
          ),
          bubble.topLeft,
        ],
      );
    }
    final r = _extent;
    final shift = Offset(
      delta.dx.clamp(-r.left, image.width - r.right),
      delta.dy.clamp(-r.top, image.height - r.bottom),
    );
    if (shift == Offset.zero) return this;
    return copyWith(points: [for (final p in points) p + shift]);
  }

  Rect bounds(Size image) {
    if (!tool.label) return _extent.inflate(width / 2);
    final label = _LabelLayout(this, image);
    final rect = label.rect;
    label.dispose();
    return tool == _Tool.comment ? rect.expandToInclude(_extent) : rect;
  }

  List<Offset> get _head {
    final end = points.last;
    final d = end - points.first;
    final length = math.min(d.distance * .42, width * 4.6);
    final base = Offset.fromDirection(d.direction, length);
    final side = Offset(-base.dy, base.dx) * .53;
    return [end - base + side, end, end - base - side];
  }

  bool hit(Offset position, double slop, Size image) {
    final radius = slop + width / 2;
    if (tool.label) {
      final label = _LabelLayout(this, image);
      final box = label.rect;
      label.dispose();
      return box.inflate(slop).contains(position) ||
          (tool == _Tool.comment &&
              _segmentDistance(position, points.first, box.center) <=
                  radius + width);
    }
    if (points.length == 1) return (position - points.first).distance <= radius;
    if (tool == _Tool.rectangle) {
      final rect = _extent;
      return rect.inflate(radius).contains(position) &&
          !rect.deflate(radius).contains(position);
    }
    if (tool == _Tool.ellipse) {
      final rect = _extent;
      final d = position - rect.center;
      bool inside(double margin) {
        final a = rect.width / 2 + margin;
        final b = rect.height / 2 + margin;
        return a > 0 &&
            b > 0 &&
            (d.dx * d.dx / (a * a) + d.dy * d.dy / (b * b)) <= 1;
      }

      return inside(radius) && !inside(-radius);
    }
    if (tool == _Tool.arrow) {
      final head = _head;
      if (_segmentDistance(position, head.first, head.last) <= radius * 1.5 ||
          _segmentDistance(position, head.first, head[1]) <= radius ||
          _segmentDistance(position, head.last, head[1]) <= radius) {
        return true;
      }
    }
    for (var i = 1; i < points.length; i++) {
      if (_segmentDistance(position, points[i - 1], points[i]) <= radius) {
        return true;
      }
    }
    return false;
  }

  void paint(Canvas canvas, Size image) {
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final a = points.first, b = points.last;
    switch (tool) {
      case _Tool.pen:
        if (points.length == 1) {
          canvas.drawCircle(a, width / 2, line..style = PaintingStyle.fill);
          return;
        }
        final path = Path()..moveTo(a.dx, a.dy);
        for (var i = 1; i < points.length - 1; i++) {
          final p = points[i];
          final mid = (p + points[i + 1]) / 2;
          path.quadraticBezierTo(p.dx, p.dy, mid.dx, mid.dy);
        }
        path.lineTo(b.dx, b.dy);
        canvas.drawPath(path, line);
      case _Tool.rectangle:
        canvas.drawRect(Rect.fromPoints(a, b), line);
      case _Tool.ellipse:
        canvas.drawOval(Rect.fromPoints(a, b), line);
      case _Tool.line:
        canvas.drawLine(a, b, line);
      case _Tool.arrow:
        final head = _head;
        canvas.drawLine(a, (head.first + head.last + b) / 3, line);
        canvas.drawPath(
          Path()..addPolygon(head, true),
          line..style = PaintingStyle.fill,
        );
      case _Tool.text:
      case _Tool.comment:
        final label = _LabelLayout(this, image);
        label.paint(canvas, this);
        label.dispose();
      case _Tool.select:
      case _Tool.eraser:
        break;
    }
  }
}

double _segmentDistance(Offset p, Offset a, Offset b) {
  final d = b - a;
  final v = p - a;
  if (d.distanceSquared == 0) return v.distance;
  final t = ((v.dx * d.dx + v.dy * d.dy) / d.distanceSquared).clamp(0.0, 1.0);
  return (v - d * t).distance;
}

class _LabelLayout {
  _LabelLayout(_Mark mark, Size image) {
    final note = mark.tool == _Tool.comment;
    final contrast = mark.color.computeLuminance() > .32
        ? Colors.black
        : Colors.white;
    final unit = math.min(mark.width, image.shortestSide * .035);
    final fontSize = unit * (note ? 5.0 : 5.7);
    final pad = note ? unit * 1.65 : unit * .55;
    painter = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: mark.text,
        style: TextStyle(
          fontFamily: 'Microsoft YaHei',
          color: note ? contrast : mark.color,
          fontWeight: FontWeight.w600,
          fontSize: fontSize,
          height: 1.28,
          shadows: note
              ? null
              : [
                  for (var n = 0; n < 8; n++)
                    Shadow(
                      offset: Offset.fromDirection(n * math.pi / 4, unit * .28),
                      color: contrast,
                    ),
                ],
        ),
      ),
    )..layout(maxWidth: image.width * (note ? .72 : .94) - pad * 2);
    scale = math.min(
      1,
      (image.height - pad * 2) / math.max(.01, painter.height),
    );
    final size =
        Size(painter.width, painter.height) * scale + Offset(pad * 2, pad * 2);
    final point = mark.points.first;
    final gap = unit * 6;
    final manual = note && mark.points.length > 1 ? mark.points.last : null;
    final x =
        manual?.dx ??
        (note
            ? (point.dx < image.width / 2
                  ? point.dx + gap
                  : point.dx - gap - size.width)
            : point.dx - pad);
    final y =
        manual?.dy ??
        (note
            ? (point.dy < image.height / 2
                  ? point.dy + gap
                  : point.dy - gap - size.height)
            : point.dy - pad);
    rect =
        Offset(
          x.clamp(0.0, math.max(0.0, image.width - size.width)),
          y.clamp(0.0, math.max(0.0, image.height - size.height)),
        ) &
        size;
    origin = rect.topLeft + Offset(pad, pad);
  }

  late final TextPainter painter;
  late final Rect rect;
  late final Offset origin;
  late final double scale;

  void paint(Canvas canvas, _Mark mark) {
    if (mark.tool == _Tool.comment) {
      final paint = Paint()..color = mark.color;
      final anchor = mark.points.first;
      final r = mark.width;
      final bubble = RRect.fromRectAndRadius(rect, Radius.circular(r * 2.1));
      canvas.drawShadow(
        Path()..addRRect(bubble),
        Colors.black45,
        r * .65,
        false,
      );
      canvas.drawLine(anchor, rect.center, paint..strokeWidth = r * .82);
      canvas.drawCircle(anchor, r * 1.8, Paint()..color = Colors.white);
      canvas.drawCircle(anchor, r * 1.42, paint);
      canvas.drawRRect(bubble, paint);
    }
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale);
    painter.paint(canvas, Offset.zero);
    canvas.restore();
  }

  void dispose() => painter.dispose();
}

class _AnnotationPainter extends CustomPainter {
  const _AnnotationPainter(this.marks, this.source, this.scale, this.selection);

  final List<_Mark> marks;
  final Size source;
  final double scale;
  final int? selection;

  static void drawMarks(Canvas canvas, Size source, List<_Mark> marks) {
    for (final mark in marks) {
      mark.paint(canvas, source);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale);
    drawMarks(canvas, source, marks);
    if (selection case final i? when i < marks.length) {
      final frame = marks[i].bounds(source).inflate(5 / scale);
      final border = Paint()..style = PaintingStyle.stroke;
      canvas.drawRect(
        frame,
        border
          ..color = Colors.white
          ..strokeWidth = 3 / scale,
      );
      canvas.drawRect(
        frame,
        border
          ..color = const Color(0xff1977ed)
          ..strokeWidth = 1.5 / scale,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AnnotationPainter old) =>
      marks != old.marks ||
      source != old.source ||
      scale != old.scale ||
      selection != old.selection;
}

Future<Uint8List> _flatten(ui.Image source, List<_Mark> marks) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImage(source, Offset.zero, Paint());
  _AnnotationPainter.drawMarks(
    canvas,
    Size(source.width.toDouble(), source.height.toDouble()),
    marks,
  );
  final picture = recorder.endRecording();
  try {
    final output = await picture.toImage(source.width, source.height);
    try {
      final data = await output.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('PNG encoding failed');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      output.dispose();
    }
  } finally {
    picture.dispose();
  }
}
