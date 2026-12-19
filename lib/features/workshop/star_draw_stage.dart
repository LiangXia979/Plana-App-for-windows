import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'idea_workspace.dart';
import 'star_orbit_motion.dart';
import 'tarot_card.dart';

part 'star_orbit_painter.dart';

/// An overlay on the real overview. Only a running full draw can enter the
/// reveal state, so loading an old hand or stopping a draw never replays it.
class StarDrawStage extends StatefulWidget {
  const StarDrawStage({
    super.key,
    required this.enabled,
    required this.embedded,
    required this.state,
    required this.coverKeys,
    required this.monitor,
    required this.child,
  });

  final bool enabled, embedded;
  final IdeaRow state;
  final List<GlobalKey> coverKeys;
  final Widget monitor, child;

  @override
  State<StarDrawStage> createState() => _StarDrawStageState();
}

class _StarDrawStageState extends State<StarDrawStage>
    with SingleTickerProviderStateMixin {
  final _stage = GlobalKey();
  final _clock = ValueNotifier(0.0);
  late final Ticker _ticker;
  StarOrbitMotion? _motion;
  OrbitDeal? _deal;
  Set<Object?> _previous = const {};

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _sync();
  }

  @override
  void didUpdateWidget(StarDrawStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _stop() {
    if (_motion == null) return;
    _ticker.stop();
    _motion = null;
    _deal = null;
    _previous = const {};
  }

  void _sync() {
    final snapshot = widget.state;
    if (!widget.enabled ||
        snapshot['active'] != null ||
        snapshot['stopping'] == true ||
        snapshot['message'] == '已停止抽牌') {
      _stop();
      return;
    }
    final cards = ideaRows(snapshot['cards']);
    if (snapshot['phase'] == 'planning') {
      if (_motion == null || _deal != null) {
        _stop();
        _clock.value = 0;
        _previous = {for (final c in cards) c['id']};
        _motion = StarOrbitMotion();
        _ticker.start();
      }
      _motion!.receive(_clock.value, orbitOutputTokens(snapshot));
      return;
    }
    if (_motion == null) return;
    if (snapshot['phase'] != 'ready' ||
        cards.isEmpty ||
        cards.length > widget.coverKeys.length ||
        cards.every((c) => _previous.contains(c['id']))) {
      _stop();
      return;
    }
    if (_deal != null) return;
    final indices = [
      for (final (slot, card) in cards.indexed)
        StarCover.resolve(card['coverId'], slot).index,
    ];
    // Invalid legacy hands can repeat a cover. Show the real hand directly.
    if (indices.toSet().length != indices.length) {
      _stop();
      return;
    }
    _deal = OrbitDeal(
      _clock.value,
      _motion!.sample(_clock.value),
      indices,
      StarCover.values.length,
    );
  }

  void _tick(Duration elapsed) {
    _clock.value = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final deal = _deal;
    if (deal != null && _clock.value >= deal.at + deal.done) setState(_stop);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = _motion, deal = _deal;
    final waiting = motion != null && deal == null;
    final message = widget.state['message'] as String? ?? '';
    final cards = motion == null
        ? null
        : _OrbitCards(
            _clock,
            motion,
            deal,
            widget.embedded,
            _stage,
            widget.coverKeys,
          );
    return Stack(
      key: _stage,
      fit: StackFit.expand,
      children: [
        if (!waiting)
          IgnorePointer(
            ignoring: deal != null,
            child: ExcludeSemantics(
              excluding: deal != null,
              child: ValueListenableBuilder<double>(
                valueListenable: _clock,
                child: widget.child,
                builder: (_, time, child) => Opacity(
                  opacity: deal == null
                      ? 1
                      : orbitEase((time - deal.at - deal.settle) / .22),
                  child: child,
                ),
              ),
            ),
          ),
        if (cards != null)
          IgnorePointer(
            child: RepaintBoundary(
              key: const ValueKey('star-orbit'),
              child: Semantics(
                label: deal == null ? message : '揭晓星座牌',
                liveRegion: true,
                child: CustomPaint(
                  painter: _OrbitPainter(
                    cards,
                    Theme.of(context).brightness == Brightness.dark,
                    Theme.of(context).textTheme.labelMedium!,
                    message,
                  ),
                  child: Flow(
                    delegate: cards,
                    children: [
                      for (final cover in StarCover.values)
                        RepaintBoundary(child: StarCoverArt(cover)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (waiting)
          LayoutBuilder(
            builder: (context, box) => Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight * .55),
                child: SingleChildScrollView(
                  primary: false,
                  child: widget.monitor,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Resolve the targets during paint, after the real tiles have been laid
/// out. This also handles moving/resizing a window during a deal.
class _OrbitCards extends FlowDelegate {
  _OrbitCards(
    this.clock,
    this.motion,
    this.deal,
    this.dock,
    this.stage,
    this.keys,
  ) : super(repaint: clock);

  final ValueNotifier<double> clock;
  final StarOrbitMotion motion;
  final OrbitDeal? deal;
  final bool dock;
  final GlobalKey stage;
  final List<GlobalKey> keys;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      const BoxConstraints.tightFor(width: 236, height: 354);

  Rect? _target(int slot) {
    final ancestor = stage.currentContext?.findRenderObject();
    final box = keys[slot].currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || ancestor == null) return null;
    final origin = box.localToGlobal(Offset.zero, ancestor: ancestor);
    final width = box.size.width;
    return origin &
        Size(width, dock ? box.size.height : width / StarCoverArt.aspect);
  }

  @override
  void paintChildren(FlowPaintingContext context) {
    if (context.size.isEmpty) return;
    final g = _Frame(context.size, clock.value, motion, deal);
    final poses = <_Pose>[];
    for (var i = 0; i < context.childCount; i++) {
      final turn = deal?.turns.where((turn) => turn.index == i).firstOrNull;
      final pose = turn != null && g.elapsed >= turn.release
          ? g.flight(turn, _target(turn.slot), dock)
          : g.orbit(i, turn);
      if (pose != null && pose.opacity > 0) poses.add(pose);
    }
    poses.sort((a, b) => a.depth.compareTo(b.depth));
    for (final p in poses) {
      final scale = p.width / 236;
      context.paintChild(
        p.index,
        opacity: p.opacity,
        transform: Matrix4.identity()
          ..translateByDouble(p.center.dx, p.center.dy, 0, 1)
          ..rotateZ(p.tilt)
          ..rotateY(p.yaw)
          ..scaleByDouble(scale, scale, 1, 1)
          ..translateByDouble(-118, -177, 0, 1),
      );
    }
  }

  @override
  bool shouldRepaint(_OrbitCards oldDelegate) => true;
}

class _Pose {
  const _Pose(
    this.index,
    this.center,
    this.width,
    this.tilt,
    this.yaw,
    this.depth,
    this.opacity,
  );
  final int index;
  final Offset center;
  final double width, tilt, yaw, depth, opacity;
}

class _Frame {
  _Frame(Size size, this.time, StarOrbitMotion motion, this.deal) {
    final top = math.min(92.0, size.height * .25);
    final height = size.height - top;
    center = Offset(size.width / 2, top + height * .487);
    ry = math.min(340.0, math.min(height * .333, size.width * .39));
    rx = math.min(size.width * .363, ry * 1.68);
    width = math.min(ry * .415, rx * .382);
    unit = math.min(rx, ry);
    elapsed = deal == null ? -1 : time - deal!.at;
    final incoming = motion.sample(deal?.at ?? time);
    angle = deal?.angleAt(elapsed) ?? incoming.angle;
    boost = ((incoming.speed - .72) / 1.88).clamp(0.0, 1.0);
  }

  final double time;
  final OrbitDeal? deal;
  late final Offset center;
  late final double rx, ry, unit, width, elapsed, angle, boost;

  _Pose orbit(int index, OrbitTurn? turn) {
    final a = angle + orbitTau * index / StarCover.values.length;
    final b = a - .46 * (rx - ry) / (rx + ry) * math.sin(2 * a);
    final x = math.sin(b), y = -math.cos(b);
    final drift = 1 - orbitEase(elapsed / .21);
    final radius = 1 + drift * .018 * math.sin(time * 1.72 + index * 1.85);
    final tilt = x * 11 + drift * 2.7 * math.sin(time * 1.42 + index);
    final lit = turn == null
        ? 0.0
        : orbitEase(1 + (elapsed - turn.release) / .11);
    final dim = deal == null
        ? 0.0
        : orbitEase((elapsed - deal!.turns.first.release + .06) / .36);
    final leave = deal == null ? 0.0 : orbitEase((elapsed - deal!.clear) / .26);
    return _Pose(
      index,
      center + Offset(rx * x, ry * y) * radius,
      width * (1 + y * .148) * (1 - .22 * leave),
      tilt * math.pi / 180,
      x * math.pi / 15,
      lit > .1 ? 3 : y,
      (1 - .51 * dim * (1 - lit)) * (1 - leave),
    );
  }

  _Pose? flight(OrbitTurn turn, Rect? target, bool dock) {
    if (target == null) return null;
    final u = ((elapsed - turn.release) / orbitFlight).clamp(0.0, 1.0);
    final k = orbitEase(u), arc = math.sin(math.pi * k);
    final tangent = rx * (1 - .92 * (rx - ry) / (rx + ry)) * turn.outSpeed;
    final carry =
        tangent *
        orbitFlight *
        u *
        math.pow(1 - u, dock ? 4 : 4 + 3 * turn.slot);
    final side = dock ? -1.0 : turn.slot - (deal!.turns.length - 1) / 2;
    final fan = dock ? 0.0 : side * target.width * (side > 0 ? .32 : .26) * arc;
    final from = center + Offset(0, ry);
    final position =
        Offset.lerp(from, target.center, k)! +
        Offset(fan - carry, -arc * target.width * (dock ? .13 : .085));
    final scale = orbitEase((u - .06) / .94);
    final size = width * 1.148 * (1 - scale) + target.width * scale;
    return _Pose(
      turn.index,
      position,
      size * (1 + .025 * arc),
      side * arc * .084,
      side * arc * .157,
      4.0 + turn.slot,
      1 - orbitEase((elapsed - deal!.settle - .09) / .19),
    );
  }
}
