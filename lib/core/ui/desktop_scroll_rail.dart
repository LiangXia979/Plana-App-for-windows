import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Wrap a horizontal scrollable with wheel support and edge arrows.
class DesktopScrollRail extends StatefulWidget {
  const DesktopScrollRail({
    super.key,
    required this.controller,
    required this.child,
    required this.keyPrefix,
    required this.backTooltip,
    required this.forwardTooltip,
    this.edgeColor,
  });
  final Color? edgeColor;
  final String keyPrefix, backTooltip, forwardTooltip;
  final ScrollController controller;
  final Widget child;
  @override
  State<DesktopScrollRail> createState() => DesktopScrollRailState();
}

class DesktopScrollRailState extends State<DesktopScrollRail> {
  bool _back = false, _forward = false;

  bool _metrics(ScrollMetrics m) {
    if (m.axis != Axis.horizontal) return false;
    final back = m.extentBefore > .5, forward = m.extentAfter > .5;
    if (_back != back || _forward != forward) {
      setState(() {
        _back = back;
        _forward = forward;
      });
    }
    return false;
  }

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !widget.controller.hasClients) return;
    final p = widget.controller.position;
    final delta = event.scrollDelta.dy.abs() > event.scrollDelta.dx.abs()
        ? event.scrollDelta.dy
        : event.scrollDelta.dx *
              (p.axisDirection == AxisDirection.left ? -1 : 1);
    final target = (p.pixels + delta).clamp(
      p.minScrollExtent,
      p.maxScrollExtent,
    );
    if (target == p.pixels) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => p.pointerScroll(target - p.pixels),
    );
  }

  Widget _arrow(bool forward) {
    final colors = Theme.of(context).colorScheme;
    final edge = widget.edgeColor ?? colors.surface;
    final end = forward
        ? AlignmentDirectional.centerEnd
        : AlignmentDirectional.centerStart;
    final start = forward
        ? AlignmentDirectional.centerStart
        : AlignmentDirectional.centerEnd;
    return Align(
      alignment: end,
      child: Container(
        width: 42,
        alignment: end,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: start,
            end: end,
            colors: [edge.withValues(alpha: 0), edge],
            stops: const [0, .65],
          ),
        ),
        child: IconButton.filledTonal(
          key: ValueKey('${widget.keyPrefix}-${forward ? "forward" : "back"}'),
          tooltip: forward ? widget.forwardTooltip : widget.backTooltip,
          style: IconButton.styleFrom(
            minimumSize: const Size.square(30),
            fixedSize: const Size.square(30),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: colors.surfaceContainerLow,
          ),
          icon: Icon(
            forward ? Icons.chevron_right : Icons.chevron_left,
            size: 18,
          ),
          onPressed: () {
            final p = widget.controller.position;
            p.animateTo(
              (p.pixels +
                      (forward ? 1 : -1) *
                          math.min(p.viewportDimension * .8, 240))
                  .clamp(p.minScrollExtent, p.maxScrollExtent),
              duration: Motion.fast,
              curve: Curves.easeOut,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _metrics(n.metrics),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) => _metrics(n.metrics),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerSignal: _wheel,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ScrollConfiguration(
                  behavior: ScrollConfiguration.of(
                    context,
                  ).copyWith(scrollbars: false),
                  child: widget.child,
                ),
                if (_back) _arrow(false),
                if (_forward) _arrow(true),
              ],
            ),
          ),
        ),
      );
}
