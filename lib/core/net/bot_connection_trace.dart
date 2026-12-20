import '../platform/diagnostic_operation.dart';
import 'network_proxy.dart';

/// One transport outage, scoped to the current Bot session. Never retain
/// exception objects, endpoint URLs, task identifiers or server close reasons.
class BotConnectionTrace {
  DiagnosticOperation? _incident;
  int _failures = 0;
  bool _needsSubscription = false;
  bool _needsReply = false;
  (DiagnosticPhase, DiagnosticOutcome)? _last;

  void failed(
    String base,
    DiagnosticPhase phase, {
    Object? error,
    DiagnosticOutcome? outcome,
    required Duration elapsed,
  }) {
    if (_incident?.recordersCurrent == false) reset();
    if (phase == DiagnosticPhase.subscription) _needsSubscription = true;
    if (phase == DiagnosticPhase.heartbeat) _needsReply = true;
    final reason =
        outcome ??
        (error == null
            ? DiagnosticOutcome.interrupted
            : DiagnosticOperation.failureFor(error));
    final uri = Uri.tryParse(base);
    final incident = _incident ??= DiagnosticOperation(
      DiagnosticKind.botConnection,
      route: uri == null ? DiagnosticRoute.unknown : diagnosticRouteFor(uri),
    );
    incident.phase = phase;
    _failures++;
    // Log changes immediately. Sample a persistent outage at 1, 2, 4, 8...
    // attempts, retaining the exact retry count for the recovery record.
    if (_last != (phase, reason) || (_failures & (_failures - 1)) == 0) {
      incident.connectionFailure(
        reason,
        error: error,
        retries: _failures - 1,
        attemptMs: elapsed.inMilliseconds,
      );
    }
    _last = (phase, reason);
  }

  // A successful upgrade alone says nothing about missed acknowledgements.
  void connected({bool hasSubscriptions = false}) {
    if (_needsReply || (_needsSubscription && hasSubscriptions)) return;
    _recovered();
  }

  void received({bool subscribed = false}) {
    if (_incident == null) return;
    if (_needsSubscription && !subscribed) return;
    _recovered();
  }

  void _recovered() {
    _incident?.end(DiagnosticOutcome.recovered, retries: _failures);
    reset();
  }

  void reset() {
    _incident = null;
    _needsSubscription = _needsReply = false;
    _failures = 0;
    _last = null;
  }
}
