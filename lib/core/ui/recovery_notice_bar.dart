import 'package:flutter/material.dart';

/// Recovery actions belong to the same row as their message at desktop widths.
/// Wrap at smaller widths and larger text scales so every action stays usable.
class RecoveryNoticeBar extends StatelessWidget {
  const RecoveryNoticeBar({
    super.key,
    required this.icon,
    required this.message,
    required this.actions,
    required this.onDismiss,
    this.warning = false,
  });

  final IconData icon;
  final String message;
  final List<Widget> actions;
  final VoidCallback? onDismiss;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final background = warning
        ? (dark ? const Color(0xFF2C2314) : const Color(0xFFFDF4E3))
        : Color.alphaBlend(
            scheme.primary.withValues(alpha: dark ? .12 : .08),
            scheme.surfaceContainerLow,
          );
    final ink = warning
        ? (dark ? const Color(0xFFF3C979) : const Color(0xFF7A4B06))
        : scheme.onSurface;
    final amber = dark ? const Color(0xFFEBB34C) : const Color(0xFFBA7812);
    final primaryContrasts =
        ThemeData.estimateBrightnessForColor(scheme.primary) !=
        ThemeData.estimateBrightnessForColor(background);
    final actionColor = warning
        ? ink
        : primaryContrasts
        ? scheme.primary
        : scheme.onPrimaryContainer;
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: actionColor,
      backgroundColor: warning ? amber.withValues(alpha: .12) : null,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      minimumSize: const Size(32, 28),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      textStyle: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: background,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 36),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: warning
                    ? amber.withValues(alpha: .32)
                    : scheme.outlineVariant.withValues(alpha: .55),
              ),
            ),
          ),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 3,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: ink),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      message,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              TextButtonTheme(
                data: TextButtonThemeData(style: buttonStyle),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    ...actions,
                    IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      onPressed: onDismiss,
                      icon: const Icon(Icons.close, size: 17),
                      style: IconButton.styleFrom(
                        foregroundColor: ink,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(30, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
