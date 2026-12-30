import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/net/gen_abort.dart';
import '../domain/agent_event.dart';
import 'agy_account.dart';
import 'agy_quota.dart';

typedef AgyQuotaState = ({
  List<AgyQuotaWindow>? windows,
  bool loading,
  String? error,
});

const _empty = (windows: null, loading: false, error: null);
final agyQuotaMonitorProvider =
    NotifierProvider<AgyQuotaMonitor, AgyQuotaState>(AgyQuotaMonitor.new);

/// Event-driven only. Watching this provider does not launch the CLI.
/// A burst of completed tasks gets one trailing /usage in its own profile.
class AgyQuotaMonitor extends Notifier<AgyQuotaState> {
  AgyQuotaMonitor({DateTime Function()? now}) : _now = now ?? DateTime.now;
  final DateTime Function() _now;
  Timer? _timer;
  GenAbort? _reading;
  int _panels = 0;
  bool _pendingTurn = false;
  DateTime? _due;

  @override
  AgyQuotaState build() {
    final client = ref.read(agyClientProvider);
    client.onTurnCompleted = _afterTurn;
    client.onIdentityFailure = _clearIdentity;
    ref.onDispose(() {
      if (client.onTurnCompleted == _afterTurn) client.onTurnCompleted = null;
      if (client.onIdentityFailure == _clearIdentity) {
        client.onIdentityFailure = null;
      }
      _stop();
    });
    ref.listen(agyAccountProvider, (before, after) {
      if (before?.value?.id == after.value?.id &&
          before?.value?.enabled == after.value?.enabled &&
          before?.value?.tier == after.value?.tier) {
        return;
      }
      _stop();
      _due = null;
      state = _empty;
      if (_panels > 0 && _enabled) _schedule(Duration.zero);
    });
    return _empty;
  }

  bool get _enabled {
    final account = ref.read(agyAccountProvider).value;
    return account != null && account.connected && account.enabled;
  }

  void Function() panelOpened() {
    _panels++;
    // Same freshness window as the ChatGPT panel. Reopening checks the
    // deadline, it does not install a periodic task.
    final fresh = _due?.isAfter(_now()) ?? false;
    if (_enabled && !fresh && _reading == null && _timer == null) {
      _schedule(Duration.zero);
    }
    return () => _panels--;
  }

  void _clearIdentity(String reason) {
    if (!ref.mounted) return;
    // A previously authorized /usage may still be completing. Discard it
    // before clearing the visible quota so it cannot restore the old numbers.
    _stop();
    _due = null;
    state = (windows: const [], loading: false, error: reason);
  }

  void _afterTurn() {
    if (!ref.mounted || !_enabled) return;
    if (_reading != null) {
      _pendingTurn = true;
    } else {
      _schedule(const Duration(seconds: 2));
    }
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _pendingTurn = false;
    _reading?.abort();
    _reading = null;
  }

  void cancel() {
    _stop();
    state = (windows: state.windows, loading: false, error: null);
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      _timer = null;
      unawaited(refresh(automatic: true));
    });
  }

  Future<void> refresh({bool automatic = false}) async {
    if (!_enabled || _reading != null) return;
    final client = ref.read(agyClientProvider);
    // An active task will raise its own completion event. Never poll for it.
    if (automatic && client.busy) return;
    _timer?.cancel();
    _timer = null;
    final account = ref.read(agyAccountProvider).requireValue;
    final abort = _reading = GenAbort();
    state = (windows: state.windows, loading: true, error: null);
    List<AgyQuotaWindow> windows = const [];
    String? error;
    try {
      windows = await client.usage(
        accountId: account.id,
        expectedTier: account.tier,
        abort: abort,
      );
    } on AgentFailure catch (failure) {
      error = failure.message;
    } catch (_) {
      // Unknown errors have no user-visible raw output.
    }
    if (!ref.mounted || _reading != abort) return;
    _reading = null;
    if (abort.aborted || !_enabled) {
      state = _empty;
      return;
    }
    final now = _now();
    var due = now.add(const Duration(minutes: 5));
    for (final window in windows) {
      final reset = window.resetsAt;
      if (reset != null && reset.isAfter(now) && reset.isBefore(due)) {
        due = reset;
      }
    }
    // Only a successful read is fresh. Reopening after an empty response or a
    // network error can retry immediately. No timer runs while the app is idle.
    _due = windows.isNotEmpty && error == null ? due : null;
    state = (windows: windows, loading: false, error: error);
    if (_pendingTurn) {
      _pendingTurn = false;
      _afterTurn();
    }
  }
}
