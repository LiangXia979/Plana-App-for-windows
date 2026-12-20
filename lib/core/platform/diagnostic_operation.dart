import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' show ClientException;

import '../util/runtime_diagnostics.dart';
import 'session_history.dart';

enum DiagnosticKind {
  assistantChannel,
  assistantLegacy,
  assistantCustom,
  assistantSubscription,
  proxyProbe,
  accountLogin,
  botAuthorization,
  botConnection,
  storeStartup,
  tokenProbe,
  upscale,
  vibeEncode,
  workspaceRead,
  workspaceWrite,
  workshopStart,
  workshopLibrary,
  workshopManual,
  workshopPlan,
  workshopExplore,
  workshopPreview,
  workshopWrite,
  workshopDraw,
  workshopEdit,
  workshopPlanner,
  workshopWriter,
  workshopCanvas,
  workshopWorker,
}

enum DiagnosticRoute {
  direct,
  localBypass,
  configuredProxy,
  environmentProxy,
  unknown,
}

enum DiagnosticPhase {
  connect,
  heartbeat,
  subscription,
  prepare,
  headers,
  stream,
  decode,
  access,
  request,
  save,
  cache,
  primary,
  backup,
}

enum DiagnosticOutcome {
  ok,
  cancelled,
  failed,
  timeout,
  tls,
  socket,
  http,
  proxyAuth,
  rejected,
  malformed,
  interrupted,
  empty,
  remoteError,
  modelError,
  workerExit,
  webSocket,
  recovered,
  endedWithoutMarker,
  backupRestored,
  startedEmpty,
  retrySaved,
  skippedCanvas,
  recoveredWrites,
  temporaryStorage,
}

/// Only fixed vocabulary, numbers and exception types cross into a report.
class DiagnosticOperation {
  DiagnosticOperation(this.kind, {this.route, DiagnosticOperation? parent})
    : _parent =
          parent ??
          switch (kind) {
            DiagnosticKind.assistantCustom ||
            DiagnosticKind.assistantLegacy ||
            DiagnosticKind.assistantChannel ||
            DiagnosticKind.assistantSubscription =>
              Zone.current[DiagnosticOperation] as DiagnosticOperation?,
            _ => null,
          },
      _history = SessionHistory.current,
      _detail = RuntimeDiagnostics.current {
    _op = SessionHistory.nextOperation();
    final owner = _parent;
    if (owner != null) {
      if (owner._ended) {
        _ended = true;
      } else {
        (owner._children ??= {}).add(this);
      }
    }
  }
  final DiagnosticKind kind;
  final DiagnosticRoute? route;
  final SessionHistory? _history;
  final RuntimeDiagnostics? _detail;
  bool get recordersCurrent =>
      identical(_history, SessionHistory.current) &&
      identical(_detail, RuntimeDiagnostics.current);
  final DiagnosticOperation? _parent;
  Set<DiagnosticOperation>? _children;
  DiagnosticOutcome? _childOutcome;
  DiagnosticOutcome? get childOutcome => _childOutcome;
  // In-process only. The identifier is never added to model requests.
  Future<T> withChildren<T>(Future<T> Function() action) =>
      runZoned(action, zoneValues: {DiagnosticOperation: this});
  late final int _op;
  final _clock = Stopwatch()..start();
  DiagnosticPhase phase = DiagnosticPhase.prepare;
  bool _first = false, _ended = false;
  int? _status;
  int malformedFrames = 0;

  void _write(String stage, [Map<String, Object> extra = const {}]) {
    if (_ended || (_history == null && _detail == null)) return;
    final fields = <String, Object>{
      'operation': kind.name,
      'parentOp': ?_parent?._op,
      'phase': phase.name,
      'route': ?route?.name,
      'ms': _clock.elapsedMilliseconds,
      'http': ?_status,
      ...extra,
    };
    _history?.diagnostic(_op, stage, fields);
    if (_detail != null && identical(_detail, RuntimeDiagnostics.current)) {
      _detail.event('diagnostic-$stage', jsonEncode({'op': _op, ...fields}));
    }
  }

  void start(DiagnosticPhase value) {
    phase = value;
    _write('start');
  }

  void headers(int status) {
    if (status >= 100 && status <= 599) _status = status;
    phase = DiagnosticPhase.headers;
    _write('headers');
    phase = DiagnosticPhase.stream;
  }

  void firstEvent() {
    if (_first) return;
    _first = true;
    _write('first-event');
  }

  void end(
    DiagnosticOutcome result, {
    Object? error,
    int? status,
    int? count,
    int? retries,
    bool userStopped = false,
  }) {
    if (_ended) return;
    // A stopped worker may still receive a late model or HTTP response.
    // Close its children now so no completion can leak into the next job.
    for (final child in _children?.toList() ?? const <DiagnosticOperation>[]) {
      child.end(
        result == DiagnosticOutcome.ok ? DiagnosticOutcome.interrupted : result,
        userStopped: userStopped,
      );
    }
    _parent?._children?.remove(this);
    _parent?._childOutcome = result;
    if (status != null && status >= 100 && status <= 599) _status = status;
    _write('end', {
      'outcome': result.name,
      'count': ?count,
      'retries': ?retries,
      if (userStopped) 'userStopped': true,
      if (malformedFrames > 0) 'malformedFrames': malformedFrames,
      if (error != null) ...RuntimeDiagnostics.errorCodes(error),
    });
    _ended = true;
  }

  void problem(Object error) =>
      _write('failure', RuntimeDiagnostics.errorCodes(error));

  void connectionFailure(
    DiagnosticOutcome outcome, {
    Object? error,
    required int retries,
    required int attemptMs,
  }) {
    _write('failure', {
      'outcome': outcome.name,
      'retries': retries,
      'attemptMs': attemptMs,
      if (error != null) ...RuntimeDiagnostics.errorCodes(error),
      if (error case WebSocketException(
        httpStatusCode: final int code,
      ) when code >= 100 && code <= 599)
        'http': code,
    });
  }

  static DiagnosticOutcome failureFor(Object error) => switch (error) {
    TimeoutException() => DiagnosticOutcome.timeout,
    TlsException() => DiagnosticOutcome.tls,
    SocketException() => DiagnosticOutcome.socket,
    WebSocketException(httpStatusCode: 407) => DiagnosticOutcome.proxyAuth,
    WebSocketException(httpStatusCode: 401 || 403) =>
      DiagnosticOutcome.rejected,
    WebSocketException(httpStatusCode: int()) => DiagnosticOutcome.http,
    WebSocketException() => DiagnosticOutcome.webSocket,
    ClientException() || HttpException() => DiagnosticOutcome.interrupted,
    FormatException() => DiagnosticOutcome.malformed,
    DiagnosticHttpError(status: 407) => DiagnosticOutcome.proxyAuth,
    DiagnosticHttpError(status: 401 || 403) => DiagnosticOutcome.rejected,
    DiagnosticHttpError(status: int()) => DiagnosticOutcome.http,
    _ => DiagnosticOutcome.failed,
  };

  void fail(Object error) => end(failureFor(error), error: error);

  Stream<T> trackStream<T>(Stream<T> Function() read) async* {
    start(DiagnosticPhase.headers);
    try {
      // Stream.last cancels its subscription on error. Classify the error
      // before forwarding it, while genuine early unsubscription stays cancelled.
      yield* read().handleError((Object error, StackTrace stack) {
        fail(error);
        Error.throwWithStackTrace(error, stack);
      });
      end(DiagnosticOutcome.ok);
    } catch (e) {
      fail(e);
      rethrow;
    } finally {
      end(DiagnosticOutcome.cancelled);
    }
  }
}
