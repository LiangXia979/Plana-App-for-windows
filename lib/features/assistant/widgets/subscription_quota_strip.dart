import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../l10n/l10n.dart';

typedef QuotaMeter = ({String name, double remaining, DateTime? resetsAt});

/// Presentation only. Each subscription owns its account, data and refresh policy.
class SubscriptionQuotaStrip extends StatefulWidget {
  const SubscriptionQuotaStrip({
    super.key,
    required this.windows,
    required this.embedded,
    required this.refreshKey,
    required this.onRefresh,
    this.onCancel,
    this.loading = false,
    this.link = false,
    this.message,
    this.openUsage,
  });

  final List<QuotaMeter> windows;
  final bool embedded, loading, link;
  final Key refreshKey;
  final VoidCallback? onRefresh, onCancel, openUsage;
  final String? message;

  @override
  State<SubscriptionQuotaStrip> createState() => _SubscriptionQuotaStripState();
}

class _SubscriptionQuotaStripState extends State<SubscriptionQuotaStrip> {
  Timer? _countdown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncCountdown();
  }

  @override
  void didUpdateWidget(SubscriptionQuotaStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCountdown();
  }

  void _syncCountdown() {
    final visible =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (!visible || !widget.windows.any((entry) => entry.resetsAt != null)) {
      _countdown?.cancel();
      _countdown = null;
      return;
    }
    _countdown ??= Timer.periodic(
      const Duration(minutes: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _countdown?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final windows = widget.windows;
    final message = widget.message;
    final refresh = OutlinedButton.icon(
      key: widget.refreshKey,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        side: widget.embedded || widget.link ? null : BorderSide.none,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: Theme.of(context).textTheme.labelMedium,
      ),
      onPressed: widget.onCancel ?? widget.onRefresh,
      icon: widget.onCancel != null || (widget.loading && windows.isEmpty)
          ? const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(widget.link ? Icons.link : Icons.refresh, size: 15),
      label: Text(
        widget.onCancel != null
            ? l.cancel
            : widget.link
            ? l.planQuotaLink
            : l.planQuotaRefresh,
      ),
    );
    return ColoredBox(
      color: Color.alphaBlend(
        colors.surface.withValues(alpha: .55),
        colors.surfaceContainerLow,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final inset = constraints.maxWidth >= 460 ? 46.0 : 14.0;
          final room = (constraints.maxWidth - inset - 14) / scale;
          final horizontal = widget.embedded && room >= 510;
          final meters = windows.isNotEmpty;
          return Padding(
            padding: EdgeInsets.fromLTRB(inset, 8, 14, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (meters && horizontal)
                  Row(
                    children: [
                      Expanded(
                        child: _QuotaMeters(windows: windows, compact: true),
                      ),
                      const SizedBox(width: 12),
                      refresh,
                    ],
                  )
                else ...[
                  if (meters)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l.planQuotaBalance,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                        Flexible(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: refresh,
                          ),
                        ),
                      ],
                    )
                  else
                    Align(alignment: Alignment.centerLeft, child: refresh),
                  if (meters) ...[
                    const SizedBox(height: 5),
                    _QuotaMeters(windows: windows),
                  ],
                ],
                if (message != null)
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        message,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (widget.openUsage != null)
                        TextButton(
                          onPressed: widget.openUsage,
                          child: Text(l.planQuotaOpenWeb),
                        ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _QuotaMeters extends StatelessWidget {
  const _QuotaMeters({required this.windows, this.compact = false});
  final bool compact;
  final List<QuotaMeter> windows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return LayoutBuilder(
      builder: (context, constraints) {
        final longLabel = windows.any((entry) => entry.name.length > 10);
        final narrow =
            constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(14) * (longLabel ? 28 : 15);
        final rows = <TableRow>[];
        final stacked = <Widget>[];
        for (final entry in windows) {
          final remaining = entry.remaining;
          final reset = entry.resetsAt?.toLocal();
          final left = reset?.difference(DateTime.now());
          final expired = left != null && left <= Duration.zero;
          final pct = NumberFormat.decimalPercentPattern(
            locale: locale,
            decimalDigits: remaining == remaining.round() ? 0 : 1,
          ).format(remaining / 100);
          final color = remaining <= 20
              ? theme.colorScheme.error
              : remaining <= 40
              ? (theme.brightness == Brightness.dark
                    ? Colors.amber.shade300
                    : Colors.orange.shade900)
              : theme.colorScheme.primary;
          final label = Text(
            entry.name,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          );
          final value = Text(
            expired ? '—' : pct,
            textAlign: TextAlign.end,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.bold,
              color: expired || remaining > 40 ? null : color,
            ),
          );
          final bar = expired
              ? const SizedBox(height: 6)
              : LinearProgressIndicator(
                  value: remaining / 100,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(5),
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  color: color,
                  semanticsLabel: l.planQuotaRemaining(entry.name, pct),
                );
          Widget countdown = Text(
            expired
                ? l.planQuotaResetPending
                : left == null
                ? ''
                : l.planQuotaResetsIn(_duration(l, left)),
            textAlign: TextAlign.end,
            style: theme.textTheme.bodySmall,
          );
          if (reset != null) {
            final material = MaterialLocalizations.of(context);
            countdown = Tooltip(
              message:
                  '${material.formatFullDate(reset)} ${material.formatTimeOfDay(TimeOfDay.fromDateTime(reset), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}',
              child: countdown,
            );
          }
          if (compact) {
            // Each complete group wraps as a unit. The meter itself has the
            // same width for long provider names and missing reset dates.
            stacked.add(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: label),
                  const SizedBox(width: 8),
                  SizedBox(width: 80, child: bar),
                  const SizedBox(width: 8),
                  value,
                  if (reset != null) ...[
                    const SizedBox(width: 8),
                    Flexible(child: countdown),
                  ],
                ],
              ),
            );
          } else if (narrow) {
            stacked.add(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: label),
                      value,
                    ],
                  ),
                  const SizedBox(height: 4),
                  bar,
                  countdown,
                ],
              ),
            );
          } else {
            rows.add(
              TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: label,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: bar,
                  ),
                  value,
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: countdown,
                  ),
                ],
              ),
            );
          }
        }
        if (compact) {
          return Wrap(
            spacing: 24,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: stacked,
          );
        }
        return narrow
            ? Column(spacing: 6, children: stacked)
            : Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: IntrinsicColumnWidth(),
                  1: FlexColumnWidth(),
                  2: IntrinsicColumnWidth(),
                  3: IntrinsicColumnWidth(),
                },
                children: rows,
              );
      },
    );
  }

  String _duration(AppLocalizations l, Duration left) {
    final minutes = (left.inMicroseconds / Duration.microsecondsPerMinute)
        .ceil();
    if (minutes >= 1440) {
      return l.planQuotaDaysHours(minutes ~/ 1440, minutes ~/ 60 % 24);
    }
    if (minutes >= 60) {
      return l.planQuotaHoursMinutes(minutes ~/ 60, minutes % 60);
    }
    return l.createDurationMinutes(minutes);
  }
}
