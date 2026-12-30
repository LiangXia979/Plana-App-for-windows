import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../subscription/codex_quota.dart';
import '../subscription/plan_accounts.dart';
import '../subscription/plan_quota_monitor.dart';
import 'subscription_quota_strip.dart';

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
  bool _visible = false;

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
      _visible = false;
    }
    _syncVisibility();
  }

  void _syncVisibility() {
    final binding = widget.profile.quotaBinding;
    final visible =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (!visible || binding == null) {
      _visible = false;
      return;
    }
    if (_visible) return;
    _visible = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _visible && widget.profile.quotaBinding == binding) {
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
  Widget build(BuildContext context) {
    final l = context.l10n;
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
        (
          name: l.planQuotaFiveHours,
          remaining: window.remaining,
          resetsAt: window.resetsAt,
        ),
      if (quota?.weekly case final window?)
        (
          name: l.planQuotaWeekly,
          remaining: window.remaining,
          resetsAt: window.resetsAt,
        ),
    ];
    final loading = _linking || status?.loading == true;
    return SubscriptionQuotaStrip(
      windows: windows,
      embedded: widget.embedded,
      message: message,
      openUsage: widget.openUsage,
      link: binding == null,
      loading: loading && _visible,
      refreshKey: ValueKey(
        binding == null ? 'link-codex-quota' : 'refresh-codex-quota',
      ),
      onRefresh: loading
          ? null
          : binding == null
          ? _link
          : ref.read(planQuotaMonitorProvider(binding).notifier).refresh,
    );
  }
}
