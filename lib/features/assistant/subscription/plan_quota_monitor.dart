import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'codex_quota.dart';
import 'plan_accounts.dart';

final codexQuotaReaderProvider = Provider<Future<CodexQuota> Function()>(
  (_) => readLocalCodexQuota,
);

typedef QuotaRefreshState = ({bool loading, CodexQuotaIssue? issue});

final planQuotaMonitorProvider =
    NotifierProvider.family<PlanQuotaMonitor, QuotaRefreshState, QuotaBinding>(
      PlanQuotaMonitor.new,
    );

/// Both subscription views share one refresh schedule per verified binding.
class PlanQuotaMonitor extends Notifier<QuotaRefreshState> {
  PlanQuotaMonitor(this.binding);
  final QuotaBinding binding;
  Timer? _timer;
  DateTime? _due;
  int _generation = 0;

  @override
  QuotaRefreshState build() {
    ref.onDispose(() => _timer?.cancel());
    ref.listen(planAccountsProvider, (_, next) {
      if (next.hasValue &&
          !next.isLoading &&
          next.value?.active?.quotaBinding != binding) {
        _timer?.cancel();
        _timer = null;
        _generation++;
        if (state.loading || state.issue != null) {
          state = (loading: false, issue: null);
        }
      }
    });
    return (loading: false, issue: null);
  }

  bool get _current =>
      ref.read(planAccountsProvider).value?.active?.quotaBinding == binding;

  void open() {
    if (_timer != null || state.loading || !_current) return;
    final wait = _due?.difference(DateTime.now());
    if (wait != null && wait > Duration.zero) {
      _timer = Timer(wait, refresh);
    } else {
      unawaited(refresh());
    }
  }

  void _schedule(CodexQuota? quota) {
    _timer?.cancel();
    final now = DateTime.now();
    var due = now.add(const Duration(minutes: 5));
    for (final reset in [quota?.fiveHour?.resetsAt, quota?.weekly?.resetsAt]) {
      if (reset != null && reset.isAfter(now) && reset.isBefore(due)) {
        due = reset;
      }
    }
    _due = due;
    _timer = Timer(due.difference(now), refresh);
  }

  Future<bool> link(CodexQuota quota, DateTime checkedAt) async {
    final saved = await ref
        .read(planStoreProvider)
        .saveCodexQuota(binding, quota, checkedAt: checkedAt, link: true);
    if (ref.mounted && saved) {
      _schedule(quota);
      state = (loading: false, issue: null);
      ref.invalidate(planAccountsProvider);
    }
    return saved;
  }

  Future<void> refresh() async {
    _timer?.cancel();
    _timer = null;
    if (state.loading || !_current) return;
    final generation = _generation;
    final store = ref.read(planStoreProvider);
    final read = ref.read(codexQuotaReaderProvider);
    final checkedAt = DateTime.now();
    CodexQuotaIssue? issue;
    CodexQuota? verified;
    state = (loading: true, issue: state.issue);
    try {
      final quota = await read();
      if (!ref.mounted || generation != _generation || !_current) return;
      if (quota.accountId != binding.workspaceId ||
          !quota.matchesEmail(binding.email)) {
        throw CodexQuotaIssue.wrongWorkspace;
      }
      if (await store.saveCodexQuota(binding, quota, checkedAt: checkedAt)) {
        verified = quota;
      }
    } catch (error) {
      if (!ref.mounted || generation != _generation || !_current) return;
      issue = error is CodexQuotaIssue ? error : CodexQuotaIssue.unavailable;
      if (issue.invalidatesCache) {
        // Never present a previous workspace's figures after an identity failure.
        try {
          await store.saveCodexQuota(binding, null, checkedAt: checkedAt);
        } on Exception {
          // The issue also hides the snapshot in memory if the disk is unavailable.
        }
      }
    } finally {
      if (ref.mounted && generation == _generation) {
        state = (loading: false, issue: issue);
        if (_current) {
          _schedule(verified);
          ref.invalidate(planAccountsProvider);
        }
      }
    }
  }
}
