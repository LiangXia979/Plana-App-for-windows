import 'package:flutter/material.dart';

import 'desktop_panel_dialog.dart';

typedef BackupDialog = DesktopPanelDialog;

class BackupPanel extends StatelessWidget {
  const BackupPanel({super.key, required this.child, this.danger = false});
  final Widget child;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final accent = danger ? c.error : c.primary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          accent.withValues(alpha: .055),
          c.surfaceContainerLowest,
        ),
        border: Border.all(
          color: danger
              ? c.error.withValues(alpha: .28)
              : c.outlineVariant.withValues(alpha: .52),
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    );
  }
}

class BackupNotice extends StatelessWidget {
  const BackupNotice(this.text, {super.key, this.title, this.danger = false});
  final String text;
  final String? title;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme;
    return BackupPanel(
      danger: danger,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                title!,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: danger ? c.error : c.onSurface,
                ),
              ),
            ),
          Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.55,
              color: c.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
