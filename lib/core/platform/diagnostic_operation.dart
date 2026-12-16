import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
  DiagnosticOperation(this.kind, {this.route})
    : _history = SessionHistory.current,
      _detail = RuntimeDiagnostics.current {
    _op = _history?.newOperation() ?? ++_serial;
  }
  final DiagnosticKind kind;
  final DiagnosticRoute? route;
  final SessionHistory? _history;
  final RuntimeDiagnostics? _detail;
  static int _serial = 0;
  late final int _op;
  final _clock = Stopwatch()..start();
  DiagnosticPhase phase = DiagnosticPhase.prepare;
  bool _first = false, _ended = false;
  int? _status;
  int malformedFrames = 0;

  void _write(String stage, [Map<String, Object> extra = const {}]) {
    if (_history == null && _detail == null) return;
    final fields = <String, Object>{
      'operation': kind.name,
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

  void end(DiagnosticOutcome result, {Object? error, int? status, int? count}) {
    if (_ended) return;
    _ended = true;
    if (status != null && status >= 100 && status <= 599) _status = status;
    _write('end', {
      'outcome': result.name,
      'count': ?count,
      if (malformedFrames > 0) 'malformedFrames': malformedFrames,
      if (error != null) ...RuntimeDiagnostics.errorCodes(error),
    });
  }

  void problem(Object error) =>
      _write('failure', RuntimeDiagnostics.errorCodes(error));

  void fail(Object error) {
    end(switch (error) {
      TimeoutException() => DiagnosticOutcome.timeout,
      TlsException() => DiagnosticOutcome.tls,
      SocketException() => DiagnosticOutcome.socket,
      FormatException() => DiagnosticOutcome.malformed,
      DiagnosticHttpError(status: 407) => DiagnosticOutcome.proxyAuth,
      DiagnosticHttpError(status: 401 || 403) => DiagnosticOutcome.rejected,
      DiagnosticHttpError(status: int()) => DiagnosticOutcome.http,
      _ => DiagnosticOutcome.failed,
    }, error: error);
  }

  Stream<T> trackStream<T>(Stream<T> Function() read) async* {
    start(DiagnosticPhase.headers);
    try {
      yield* read();
      end(DiagnosticOutcome.ok);
    } catch (e) {
      fail(e);
      rethrow;
    } finally {
      end(DiagnosticOutcome.cancelled);
    }
  }
}
