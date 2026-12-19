part of 'star_draw_stage.dart';

/// The dial, small satellites and light trails share the deck's angle. The
/// painter sits behind the cards and never participates in hit testing.
class _OrbitPainter extends CustomPainter {
  _OrbitPainter(this.cards, this.dark, this.textStyle, this.message)
    : super(repaint: cards.clock);

  final _OrbitCards cards;
  OrbitDeal? get deal => cards.deal;
  bool get dock => cards.dock;
  final bool dark;
  final TextStyle textStyle;
  final String message;

  static final _star = Path()
    ..moveTo(0, -1)
    ..quadraticBezierTo(.105, -.105, 1, 0)
    ..quadraticBezierTo(.105, .105, 0, 1)
    ..quadraticBezierTo(-.105, .105, -1, 0)
    ..quadraticBezierTo(-.105, -.105, 0, -1)
    ..close();

  String get _caption {
    if (deal != null) return '揭晓结果';
    if (message.contains('复审') || message.contains('试排')) return '复审方案';
    if (message.contains('写') || message.contains('撰')) return '撰写方案';
    if (message.contains('初选') || message.contains('组合')) return '组合素材';
    if (message.contains('补抽')) return '补抽素材';
    return '抽取素材';
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final g = _Frame(size, cards.clock.value, cards.motion, deal);
    if (deal != null) {
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      _highlights(canvas, g);
      canvas.restore();
    }
    final rx = g.rx, ry = g.ry, r = g.unit, t = g.time;
    final fade = deal == null
        ? 1.0
        : 1 - orbitEase((g.elapsed - deal!.clear) / .33);
    if (fade <= 0) return;
    final jade = dark ? const Color(0xff81f2df) : const Color(0xff249b8d);
    final ink = dark ? const Color(0xffb6fff2) : const Color(0xff157d75);
    final gold = dark ? const Color(0xffffdc98) : const Color(0xffd29947);
    Color tint(Color color, double opacity) =>
        color.withValues(alpha: opacity * fade);
    final stroke = Paint()..style = PaintingStyle.stroke;
    final fill = Paint();
    void arc(
      double x,
      double y,
      Color color,
      double width,
      double alpha, [
      double start = 0,
      double sweep = orbitTau,
    ]) {
      final oval = Rect.fromCenter(
        center: Offset.zero,
        width: 2 * x,
        height: 2 * y,
      );
      stroke
        ..color = tint(color, alpha)
        ..strokeWidth = width;
      canvas.drawArc(oval, start, sweep, false, stroke);
    }

    void star(
      double x,
      double y,
      double radius,
      Color color, [
      double alpha = 1,
      double rotation = 0,
      double aspect = 1,
    ]) {
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(rotation);
      canvas.scale(radius * aspect, radius);
      canvas.drawPath(_star, fill..color = tint(color, alpha));
      canvas.restore();
    }

    void ticks(
      double x,
      double y,
      int count,
      double rotation,
      int every,
      Color color,
      double alpha,
    ) {
      final path = Path();
      for (var i = 0; i < count; i++) {
        final a = rotation + orbitTau * i / count;
        final dx = x * math.cos(a), dy = y * math.sin(a);
        final ratio = i % every == 0 ? .938 : .978;
        path
          ..moveTo(dx, dy)
          ..lineTo(dx * ratio, dy * ratio);
      }
      canvas.drawPath(
        path,
        stroke
          ..color = tint(color, alpha)
          ..strokeWidth = 1,
      );
    }

    canvas.save();
    canvas.translate(g.center.dx, g.center.dy);
    canvas.save();
    canvas.scale(rx, ry);
    const area = Rect.fromLTWH(-1.54, -1.54, 3.08, 3.08);
    final glow = dark ? const Color(0xff16665b) : const Color(0xff96e9d8);
    final paper = dark ? const Color(0xff133336) : const Color(0xfffffbea);
    canvas.drawOval(
      area,
      Paint()
        ..shader = RadialGradient(
          colors: [tint(paper, .95), tint(glow, .23), tint(glow, 0)],
          stops: const [0, .61, 1],
        ).createShader(area),
    );
    canvas.restore();

    for (var i = 0; i < (dock ? 24 : 48); i++) {
      final a = i * 2.4 + t * .06, d = .54 + (i * .39 % .92);
      final k = .55 + .45 * math.sin(i * 5.3 + t * (1 + i % 4 * .23));
      star(
        rx * d * math.cos(a),
        ry * d * math.sin(a),
        (1.2 + i % 4) * k,
        i.isOdd ? jade : gold,
        .64 * k,
        .21 * t,
      );
    }

    for (final sign in [-1, 1]) {
      canvas.save();
      canvas.rotate(sign * (.21 + .028 * math.sin(.53 * t)));
      final color = sign < 0 ? jade : gold;
      final a = t * .76 + sign * 2.14;
      arc(rx * 1.2, ry * .89, color, 1, .43);
      arc(rx * 1.2, ry * .89, color, 1.8, .67, a - .48, .48);
      star(
        rx * 1.2 * math.cos(a),
        ry * .89 * math.sin(a),
        r * .043,
        color,
        .96,
        t * .6,
      );
      canvas.restore();
    }
    arc(rx, ry, jade, 1.8, .64);
    arc(rx * .951, ry * .951, gold, .85, .7);
    ticks(rx * .921, ry * .921, 156, -t * .14, 6, jade, .65);
    final energy = deal == null
        ? g.boost
        : math.max(g.boost, orbitEase(g.elapsed / .32));
    if (energy > 0) {
      for (var i = 0; i < 6; i++) {
        final a = g.angle + orbitTau * i / 6;
        final d = i.isEven ? 1.056 : .88;
        for (var j = 0; j < 7; j++) {
          final k = 1 - j / 7;
          arc(
            rx * d,
            ry * d,
            i.isOdd ? gold : jade,
            k * 2,
            k * .69 * energy,
            a - (j + 1) * .082,
            .084,
          );
        }
      }
    }
    final inner = r * .572;
    arc(inner, inner, gold, 1, .52);
    arc(inner * .938, inner * .938, ink, .8, .25);
    ticks(inner * 1.06, inner * 1.06, 84, t * .104, 7, gold, .8);
    for (var i = 0; i < 4; i++) {
      final a = -g.angle * .34 + i * math.pi / 2;
      arc(inner, inner, jade, 1.65, .76, a + .08, .69);
      star(inner * math.cos(a), inner * math.sin(a), r * .042, gold, .98, a);
    }

    // A small gilded compass above the progress caption.
    canvas.save();
    canvas.translate(0, -r * .154);
    final s = r * .224, rotation = .1 * math.sin(t * .83);
    arc(s * .83, s * .83, gold, 1, .87, t * .34, math.pi * 1.7);
    arc(s * .965, s * .965, jade, .95, .85, -t * .32, math.pi * 1.46);
    for (var i = 0; i < 8; i++) {
      final a = i * orbitTau / 8 + t * .24;
      star(
        s * 1.10 * math.cos(a),
        s * 1.10 * math.sin(a),
        s * (i.isOdd ? .055 : .103),
        gold,
        .92,
        a,
      );
    }
    star(0, 0, s * .78, gold, .95, math.pi * .25 - t * .32);
    star(0, 0, s * 1.2, ink, 1, rotation, .82);
    star(
      0,
      0,
      s * .707,
      dark ? const Color(0xff0d514d) : const Color(0xfffffbec),
      1,
      rotation,
      .78,
    );
    star(0, 0, s * .34, gold, 1, rotation);
    for (final sign in [-1, 1]) {
      canvas.drawLine(
        Offset(sign * s * 1.23, 0),
        Offset(sign * s * 1.75, 0),
        stroke
          ..color = tint(gold, .86)
          ..strokeWidth = 1,
      );
      star(sign * s * 1.84, 0, s * .106, jade);
    }
    canvas.restore();
    if (r >= 64) {
      final label = TextPainter(
        text: TextSpan(
          text: _caption,
          style: textStyle.copyWith(
            fontSize: (r * .10).clamp(10.0, dock ? 12.0 : 16.0),
            color: tint(ink, 1),
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(-label.width / 2, r * .21 - label.height / 2));
      label.dispose();
      for (var i = -1; i <= 1; i++) {
        star(
          i * r * .081,
          r * .35,
          r * .025,
          jade,
          .49 + .24 * math.sin(t * 5 - i),
        );
      }
    }
    canvas.restore();
  }

  // Light follows only the chosen cards and briefly scatters as each lands.
  void _highlights(Canvas canvas, _Frame g) {
    const gold = Color(0xffffca65);
    final paint = Paint();
    for (final turn in deal!.turns) {
      final elapsed = g.elapsed - turn.release;
      if (elapsed < -.11 || elapsed > orbitFlight + .30) continue;
      final pose = elapsed < 0
          ? g.orbit(turn.index, turn)
          : g.flight(turn, cards._target(turn.slot), dock);
      if (pose == null) continue;
      final u = ((elapsed - orbitFlight) / .30).clamp(0.0, 1.0);
      final alpha =
          orbitEase(1 + elapsed / .11) *
              (1 - orbitEase((elapsed - .08) / .33)) +
          math.sin(u * math.pi) * .75;
      final paper = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: pose.center,
          width: pose.width,
          height: pose.width * 1.49,
        ),
        Radius.circular(pose.width * .06),
      );
      canvas.drawRRect(
        paper.inflate(3),
        Paint()
          ..color = gold.withValues(alpha: alpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, pose.width * .07),
      );
      if (u <= 0) continue;
      final distance = pose.width * (1 - math.pow(1 - u, 3));
      for (var j = 0; j < 17; j++) {
        final a = j * 2.4;
        final point =
            pose.center +
            Offset(math.cos(a), math.sin(a)) *
                (distance * (.72 + (j * .27 % .56)));
        canvas.save();
        canvas.translate(point.dx, point.dy);
        canvas.rotate(a + u);
        canvas.scale(2.0 + j % (dock ? 3 : 6));
        final color = j % 3 == 0 ? const Color(0xff22b2a0) : gold;
        canvas.drawPath(_star, paint..color = color.withValues(alpha: 1 - u));
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) => true;
}
