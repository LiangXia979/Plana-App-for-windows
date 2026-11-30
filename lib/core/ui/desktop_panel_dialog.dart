import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// A desktop dialog with a fixed header and footer around the scrollable body.
class DesktopPanelDialog extends StatelessWidget {
  const DesktopPanelDialog({
    super.key,
    required this.title,
    required this.icon,
    required this.body,
    required this.actions,
    this.subtitle,
    this.badge,
    this.leadingAction,
    this.trailing,
    this.scrollableBody = false,
    this.onBack,
    this.danger = false,
    this.width = 472,
  });

  final String title;
  final String? subtitle, badge;
  final IconData icon;
  final Widget body;
  final List<Widget> actions;
  final Widget? leadingAction, trailing;

  /// The body supplies its own scroll view, for example a reorderable list.
  final bool scrollableBody;
  final VoidCallback? onBack;
  final bool danger;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final accent = danger ? colors.error : colors.primary;
    final paper = Color.alphaBlend(
      colors.primary.withValues(alpha: .018),
      colors.surfaceContainerLowest,
    );
    final soft = Color.alphaBlend(
      colors.primary.withValues(alpha: .052),
      colors.surfaceContainerLowest,
    );
    final line = colors.outlineVariant.withValues(alpha: .52);
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 14, 14),
      child: Row(
        children: [
          if (onBack != null)
            IconButton.outlined(
              tooltip: context.l10n.desktopBack,
              onPressed: onBack,
              style: IconButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                side: BorderSide(color: line),
              ),
              icon: const Icon(Icons.chevron_left, size: 20),
            )
          else
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .07),
                border: Border.all(color: accent.withValues(alpha: .23)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 21, color: accent),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 3,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 17,
                          height: 1.3,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (badge != null)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: .07),
                          border: Border.all(
                            color: accent.withValues(alpha: .24),
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          child: Text(
                            badge!,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: accent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          trailing ??
              IconButton(
                tooltip: context.l10n.close,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 19),
              ),
        ],
      ),
    );
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 22, 18),
      child: body,
    );
    final footer = Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
      decoration: BoxDecoration(
        color: soft,
        border: Border(top: BorderSide(color: line)),
      ),
      child: TextButtonTheme(
        data: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
        ),
        child: OverflowBar(
          alignment: leadingAction == null
              ? MainAxisAlignment.end
              : MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          overflowSpacing: 6,
          spacing: 8,
          children: [
            ?leadingAction,
            if (actions.isNotEmpty)
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: actions,
              ),
          ],
        ),
      ),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      constraints: BoxConstraints(maxWidth: width),
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      elevation: 14,
      backgroundColor: paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: line),
      ),
      child: SizedBox(
        width: width,
        child: LayoutBuilder(
          builder: (context, box) {
            if (box.maxHeight < MediaQuery.textScalerOf(context).scale(280)) {
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [header, content, footer],
                ),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                Flexible(
                  child: scrollableBody
                      ? content
                      : SingleChildScrollView(child: content),
                ),
                footer,
              ],
            );
          },
        ),
      ),
    );
  }
}
