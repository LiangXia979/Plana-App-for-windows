import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_settings.dart';
import '../../../l10n/l10n.dart';

class DesktopCategoryItem {
  const DesktopCategoryItem({
    required this.id,
    required this.anchor,
    required this.label,
    required this.icon,
    required this.online,
    required this.selected,
    required this.onPick,
  });
  final String id, label;
  final GlobalKey anchor;
  final IconData icon;
  final bool online, selected;
  final VoidCallback onPick;
}

class DesktopCategoryStrip extends StatefulWidget {
  const DesktopCategoryStrip({
    super.key,
    required this.controller,
    required this.mode,
    required this.onReflow,
    required this.items,
  });

  final ScrollController controller;
  final InspirationCategoryBarMode mode;
  final VoidCallback onReflow;
  final List<DesktopCategoryItem> items;

  @override
  State<DesktopCategoryStrip> createState() => _DesktopCategoryStripState();
}

class _DesktopCategoryStripState extends State<DesktopCategoryStrip> {
  Size? _scrollViewport;
  static const gap = 6.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final scheme = Theme.of(context).colorScheme;
      final style = Theme.of(context).textTheme.labelLarge!.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      );
      final badgeStyle = style.copyWith(
        fontSize: 11,
        fontWeight: FontWeight.w500,
      );
      final scaler = MediaQuery.textScalerOf(context);
      final height = math.max(48.0, scaler.scale(15) * 1.6 + 18);
      final width = bounds.maxWidth;
      final items = widget.items;
      double measure(String value, TextStyle textStyle) {
        final painter = TextPainter(
          text: TextSpan(text: value, style: textStyle),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        final result = painter.width.ceilToDouble();
        painter.dispose();
        return result;
      }

      final onlineText = context.l10n.desktopOnline;
      final onlineWidth = measure(onlineText, badgeStyle) + 12;
      final widths = [
        for (final item in items)
          math.min(
            180 + scaler.scale(30),
            math.max(
              76.0,
              24 +
                  20 +
                  7 +
                  measure(item.label, style) +
                  (item.online ? 7 + onlineWidth : 0),
            ),
          ),
      ];

      Widget tab(int index) {
        final item = items[index];
        final fg = item.selected
            ? scheme.onPrimary
            : item.online
            ? scheme.onSecondaryContainer
            : scheme.onSurfaceVariant;
        return SizedBox(
          key: item.anchor,
          width: widths[index],
          height: height,
          child: Semantics(
            selected: item.selected,
            child: Tooltip(
              message: item.label,
              child: TextButton(
                key: ValueKey('inspiration-category-${item.id}'),
                onPressed: item.onPick,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: fg,
                  backgroundColor: item.selected
                      ? scheme.primary
                      : item.online
                      ? scheme.secondaryContainer
                      : scheme.surfaceContainerLow,
                  textStyle: style,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(item.icon, size: 20),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (item.online) ...[
                      const SizedBox(width: 7),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: fg.withValues(alpha: .1),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          onlineText,
                          style: badgeStyle.copyWith(color: fg),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      }

      final scroll = widget.mode == InspirationCategoryBarMode.scroll;
      final viewport = Size(width, height);
      if (scroll && _scrollViewport != viewport) widget.onReflow();
      _scrollViewport = scroll ? viewport : null;
      final prefix = <double>[0];
      for (final w in widths) {
        prefix.add(prefix.last + (prefix.length == 1 ? 0 : gap) + w);
      }
      Widget row(int count, [Widget? more]) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; ++i) ...[
            if (i > 0) const SizedBox(width: gap),
            tab(i),
          ],
          if (more != null) ...[
            if (count > 0) const SizedBox(width: gap),
            more,
          ],
        ],
      );
      Widget content;
      if (scroll) {
        content = _HorizontalCategories(
          controller: widget.controller,
          child: row(items.length),
        );
      } else if (prefix.last <= width || items.isEmpty) {
        content = Align(
          alignment: AlignmentDirectional.centerStart,
          child: row(items.length),
        );
      } else {
        final selectedIndex = items.indexWhere((item) => item.selected);
        var count = prefix.lastIndexWhere((used) => used <= width);
        double moreWidth;
        String label;
        while (true) {
          label = selectedIndex >= count
              ? items[selectedIndex].label
              : context.l10n.more;
          moreWidth = math.min(
            width,
            math.min(measure(label, style), scaler.scale(88)) +
                measure('+${items.length - count}', badgeStyle) +
                60,
          );
          if (count == 0 || prefix[count] + gap + moreWidth <= width) break;
          --count;
        }
        final hidden = items.skip(count);
        final active = selectedIndex >= count;
        final foreground = active ? scheme.onPrimary : scheme.onSurfaceVariant;
        final more = SizedBox(
          width: moreWidth,
          height: height,
          child: Material(
            color: active ? scheme.primary : scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: PopupMenuButton<DesktopCategoryItem>(
              key: const ValueKey('inspiration-category-more'),
              tooltip: context.l10n.categoryMoreMenu,
              position: PopupMenuPosition.under,
              offset: const Offset(0, 4),
              color: scheme.surfaceContainerLow,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: scheme.outlineVariant),
              ),
              constraints: BoxConstraints(
                minWidth: 196,
                maxWidth: 280,
                maxHeight: math.min(
                  360 * scaler.scale(1),
                  MediaQuery.sizeOf(context).height * .6,
                ),
              ),
              onSelected: (item) => item.onPick(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  enabled: false,
                  height: 32,
                  child: Text(
                    '${context.l10n.categories} · ${hidden.length}',
                    style: badgeStyle.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                for (final item in hidden)
                  PopupMenuItem(
                    key: ValueKey('inspiration-overflow-${item.id}'),
                    value: item,
                    child: Row(
                      children: [
                        Icon(item.icon, size: 18),
                        const SizedBox(width: 8),
                        Expanded(child: Text(item.label)),
                        if (item.online) ...[
                          const SizedBox(width: 6),
                          Text(onlineText, style: badgeStyle),
                        ],
                        if (item.selected) const Icon(Icons.check, size: 18),
                      ],
                    ),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(color: foreground),
                      ),
                    ),
                    const SizedBox(width: 5),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: foreground.withValues(alpha: .09),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        child: Text(
                          '+${hidden.length}',
                          style: badgeStyle.copyWith(color: foreground),
                        ),
                      ),
                    ),
                    Icon(Icons.arrow_drop_down, size: 18, color: foreground),
                  ],
                ),
              ),
            ),
          ),
        );
        content = Align(
          alignment: AlignmentDirectional.centerStart,
          child: row(count, more),
        );
      }
      return SizedBox(
        key: const ValueKey('inspiration-category-viewport'),
        height: height,
        width: width,
        child: content,
      );
    },
  );
}

class _HorizontalCategories extends StatefulWidget {
  const _HorizontalCategories({required this.controller, required this.child});
  final ScrollController controller;
  final Widget child;
  @override
  State<_HorizontalCategories> createState() => _HorizontalCategoriesState();
}

class _HorizontalCategoriesState extends State<_HorizontalCategories> {
  bool _back = false, _forward = false;

  bool _metrics(ScrollMetrics m) {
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
            colors: [colors.surface.withValues(alpha: 0), colors.surface],
            stops: const [0, .65],
          ),
        ),
        child: IconButton.filledTonal(
          key: ValueKey('inspiration-category-${forward ? "forward" : "back"}'),
          tooltip: forward
              ? context.l10n.categoryScrollForward
              : context.l10n.categoryScrollBack,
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
                  child: SingleChildScrollView(
                    primary: false,
                    scrollDirection: Axis.horizontal,
                    controller: widget.controller,
                    child: widget.child,
                  ),
                ),
                if (_back) _arrow(false),
                if (_forward) _arrow(true),
              ],
            ),
          ),
        ),
      );
}
