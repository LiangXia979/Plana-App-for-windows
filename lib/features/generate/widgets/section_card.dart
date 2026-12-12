import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/platform/desktop.dart';

import '../../../core/theme/app_theme.dart';
import 'common.dart';

/// 创作页折叠卡的统一骨架:
/// 头部一行(图标·标题·徽章·内联元素·动作按钮·chevron),
/// 展开体用 AnimatedSize + FadeTransition 过渡。
class SectionCard extends ConsumerWidget {
  const SectionCard({
    super.key,
    required this.icon,
    required this.title,
    this.badge,
    this.inline = const [],
    this.actions = const [],
    this.expanded = false,
    this.onHeaderTap,
    this.body,
    this.muted = false,
    this.reorderIndex,
    this.empty = false,
  });

  final IconData icon;
  final String title;
  final Widget? badge;

  /// 头部标题与动作之间的内联元素(mini 缩略图、"未启用"等)
  final List<Widget> inline;
  final List<Widget> actions;
  final bool expanded;
  final VoidCallback? onHeaderTap;
  final Widget? body;

  /// 禁用观感(如图生图启用时的 Vibe 卡)
  final bool muted;

  /// 非空时卡头可长按拖拽调序(挂头部不挂展开体,避免抢输入框/滑杆手势)。
  final int? reorderIndex;

  /// 没有可展开的内容时，桌面端只显示模块图标，手机端仍保留箭头占位。
  final bool empty;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final desktop = ref.watch(desktopModeProvider);
    final scheme = context.scheme;
    final titleColor = muted ? scheme.onSurfaceVariant : scheme.onSurface;
    Widget header = desktop
        ? _desktopHeader(context, titleColor)
        : _mobileHeader(context, titleColor);
    final idx = reorderIndex;
    if (idx != null) {
      header = ReorderableDelayedDragStartListener(index: idx, child: header);
    }
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          header,
          ExpandBody(
            expanded: expanded && body != null,
            child: Padding(
              padding: desktop
                  ? const EdgeInsets.fromLTRB(12, 0, 12, 10)
                  : const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: body ?? const SizedBox(width: double.infinity),
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopHeader(BuildContext context, Color titleColor) {
    final expandable = onHeaderTap != null && !empty;
    return InkWell(
      onTap: onHeaderTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 4,
              overflowSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 30),
                    Icon(
                      expandable
                          ? (expanded ? Icons.expand_more : Icons.chevron_right)
                          : icon,
                      size: 18,
                      color: context.scheme.primary,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                        ),
                      ),
                    ),
                    if (badge != null) ...[const SizedBox(width: 4), badge!],
                  ],
                ),
                if (actions.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: actions,
                  ),
              ],
            ),
            if (inline.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 23, bottom: 4),
                child: Row(spacing: 6, children: inline),
              ),
          ],
        ),
      ),
    );
  }

  Widget _mobileHeader(BuildContext context, Color titleColor) {
    final scheme = context.scheme;
    return InkWell(
      onTap: onHeaderTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 13, 13, 13),
        child: Row(
          children: [
            // 卡头高度下限 = 动作按钮的高度(RoundIconBtn 36 / RefEnableToggle 38)。
            // 各卡的动作按钮数量不一,没有按钮的卡(如自然语言)收起来会明显
            // 比 LoRA / 重绘放大矮一截 —— 撑一格,所有卡收起时一样高。
            const SizedBox(height: 38),
            Icon(icon, size: 20, color: scheme.onSurfaceVariant),
            const SizedBox(width: 9),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.bodyLarge!.copyWith(
                              fontWeight: FontWeight.w600,
                              color: titleColor,
                            ),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 8),
                          badge!,
                        ],
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 8),
                      for (final w in inline) ...[w, const SizedBox(width: 6)],
                    ],
                  ),
                ],
              ),
            ),
            for (final a in actions) ...[a, const SizedBox(width: 6)],
            if (onHeaderTap != null)
              AnimatedRotation(
                turns: expanded ? .5 : 0,
                duration: Motion.medium,
                curve: Motion.emphasized,
                child: Icon(Icons.expand_more, size: 22, color: scheme.outline),
              )
            else if (empty)
              Icon(Icons.expand_more, size: 22, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}
