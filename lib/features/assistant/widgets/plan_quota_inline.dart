import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../l10n/l10n.dart';
import '../subscription/codex_quota.dart';
import '../subscription/plan_accounts.dart';
import '../subscription/plan_quota_monitor.dart';

class PlanQuotaPanel extends ConsumerStatefulWidget {
  const PlanQuotaPanel({
    super.key,
    required this.profile,
    required this.embedded,
    required this.openUsage,
  });
  final PlanProfile profile;
  final bool embedded;
  final VoidCallback openUsage;

  @override
  ConsumerState<PlanQuotaPanel> createState() => _PlanQuotaPanelState();
}

class _PlanQuotaPanelState extends ConsumerState<PlanQuotaPanel> {
  bool _linking = false;
  CodexQuotaIssue? _linkIssue;
  Timer? _countdown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncVisibility();
  }

  @override
  void didUpdateWidget(PlanQuotaPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.quotaBinding != widget.profile.quotaBinding) {
      _linkIssue = null;
      _countdown?.cancel();
      _countdown = null;
    }
    _syncVisibility();
  }

  void _syncVisibility() {
    final binding = widget.profile.quotaBinding;
    final visible =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (!visible || binding == null) {
      _countdown?.cancel();
      _countdown = null;
      return;
    }
    if (_countdown != null) return;
    _countdown = Timer.periodic(
      const Duration(minutes: 1),
      (_) => setState(() {}),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _countdown != null &&
          widget.profile.quotaBinding == binding) {
        ref.read(planQuotaMonitorProvider(binding).notifier).open();
      }
    });
  }

  Future<void> _link() async {
    if (_linking) return;
    final profile = widget.profile;
    final checkedAt = DateTime.now();
    setState(() {
      _linking = true;
      _linkIssue = null;
    });
    try {
      final quota = await ref.read(codexQuotaReaderProvider)();
      if (!mounted || widget.profile.codexWorkspaceId != null) return;
      if (!quota.matchesEmail(profile.email)) {
        throw CodexQuotaIssue.wrongWorkspace;
      }
      final l = context.l10n;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l.planQuotaLink),
          scrollable: true,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l.planQuotaConfirm(
                  '${profile.displayLabel} · ${profile.shortId}',
                ),
              ),
              const SizedBox(height: 12),
              Text(quota.email),
              if (quota.workspace.isNotEmpty || quota.plan.isNotEmpty)
                Text(
                  [
                    if (quota.workspace.isNotEmpty) quota.workspace,
                    if (quota.plan.isNotEmpty) quota.plan,
                  ].join(' · '),
                ),
              SelectableText(
                quota.accountId,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l.confirm),
            ),
          ],
        ),
      );
      if (!mounted ||
          confirmed != true ||
          widget.profile.codexWorkspaceId != null) {
        return;
      }
      final binding = (
        profileId: profile.id,
        email: profile.email.trim().toLowerCase(),
        workspaceId: quota.accountId,
      );
      final saved = await ref
          .read(planQuotaMonitorProvider(binding).notifier)
          .link(quota, checkedAt);
      if (!saved) throw CodexQuotaIssue.wrongWorkspace;
    } catch (e) {
      if (mounted) {
        _linkIssue = e is CodexQuotaIssue ? e : CodexQuotaIssue.unavailable;
      }
    } finally {
      if (mounted) setState(() => _linking = false);
    }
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
    final binding = widget.profile.quotaBinding;
    final status = binding == null
        ? null
        : ref.watch(planQuotaMonitorProvider(binding));
    final issue = status?.issue ?? _linkIssue;
    final message = switch (issue) {
      CodexQuotaIssue.notInstalled => l.planQuotaNotInstalled,
      CodexQuotaIssue.signedOut => l.planQuotaSignedOut,
      CodexQuotaIssue.unverified => l.planQuotaUnverified,
      CodexQuotaIssue.wrongWorkspace => l.planQuotaWrongWorkspace,
      CodexQuotaIssue.unavailable => l.planQuotaUnavailable,
      null => null,
    };
    final quota = issue?.invalidatesCache == true
        ? null
        : widget.profile.cachedQuota;
    final windows = [
      if (quota?.fiveHour case final window?)
        (name: l.planQuotaFiveHours, window: window),
      if (quota?.weekly case final window?)
        (name: l.planQuotaWeekly, window: window),
    ];
    final loading = _linking || status?.loading == true;
    final refresh = OutlinedButton.icon(
      key: ValueKey(
        binding == null ? 'link-codex-quota' : 'refresh-codex-quota',
      ),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        side: widget.embedded || binding == null ? null : BorderSide.none,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: Theme.of(context).textTheme.labelMedium,
      ),
      onPressed: loading
          ? null
          : binding == null
          ? _link
          : ref.read(planQuotaMonitorProvider(binding).notifier).refresh,
      icon: loading && windows.isEmpty && _countdown != null
          ? const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(binding == null ? Icons.link : Icons.refresh, size: 15),
      label: Text(binding == null ? l.planQuotaLink : l.planQuotaRefresh),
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
          final horizontal = widget.embedded && room >= 680;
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
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth:
                                  (windows.length * 285 +
                                      (windows.length - 1) * 25) *
                                  scale,
                            ),
                            child: Row(
                              children: [
                                for (final (index, entry)
                                    in windows.indexed) ...[
                                  if (index != 0)
                                    Container(
                                      width: 1,
                                      height: 16,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      color: colors.outlineVariant,
                                    ),
                                  Expanded(
                                    child: _QuotaMeters(windows: [entry]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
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

typedef _NamedWindow = ({String name, CodexQuotaWindow window});

class _QuotaMeters extends StatelessWidget {
  const _QuotaMeters({required this.windows});
  final List<_NamedWindow> windows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final locale = Localizations.localeOf(context).toLanguageTag();
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow =
            constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(14) * 15;
        final rows = <TableRow>[];
        final stacked = <Widget>[];
        for (final entry in windows) {
          final remaining = entry.window.remaining;
          final reset = entry.window.resetsAt?.toLocal();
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
          if (narrow) {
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
