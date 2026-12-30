import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../app_info.dart';
import '../util/runtime_diagnostics.dart';
import 'telemetry.dart';

enum GalleryTiming {
  historyLoad(200),
  canvasHistory(200),
  thumbnailBatch(150),
  temporaryZip(1000);

  const GalleryTiming(this.thresholdMs);
  final int thresholdMs;
}

/// Only fixed action names, catalog model names, counts and switches enter
/// this journal. In particular, canvas IDs and proposal contents stay private.
class SessionHistory {
  SessionHistory(this.directory, this.id, {this.maxBytes = 32 * 1024});
  static SessionHistory? current;
  static final validId = RegExp(r'^\d{18}-\d{1,10}$');
  final Directory directory;
  final String id;
  final int maxBytes;
  // Re-enabling history opens another writer for the same Windows process.
  static int _next = 0;
  int? _tabOperation;
  String? _tab;
  int? _buildingTab;
  bool _heartbeatPending = false;
  final _clock = Stopwatch()..start();
  int _tabStart = 0;
  int _decoding = 0, _decoded = 0, _decodeFailures = 0;
  int _queued = 0, _skipped = 0, _maxWaitMs = 0;
  Stopwatch? _decodeClock;
  File _file(String suffix) => File(p.join(directory.path, '$id.$suffix'));
  // Another live Plana instance can disable the shared preference.
  bool get _paused => File(
    p.join(directory.parent.path, 'session-history.disabled'),
  ).existsSync();

  // Keep a single wrapper installed across preference changes. The opt-in
  // verbose handler chains to this one when both recorders are enabled.
  static void installErrorHandlers() {
    final flutter = FlutterError.onError;
    final platform = WidgetsBinding.instance.platformDispatcher.onError;
    FlutterError.onError = (details) {
      windowsTelemetry.frameworkError(unhandled: false);
      current?.error(
        'flutter-error',
        details.exception,
        details.stack ?? StackTrace.empty,
      );
      flutter?.call(details);
    };
    WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
      windowsTelemetry.frameworkError(unhandled: true);
      current?.error('unhandled-error', error, stack);
      return platform?.call(error, stack) ?? false;
    };
  }

  void error(String stage, Object error, StackTrace stack) {
    _append({
      'event': stage,
      'error': RuntimeDiagnostics.safeError(error, stack),
    });
  }

  void milestone(String stage) => _append({'event': stage});

  // One namespace even if brief history is toggled during a detailed session.
  static int nextOperation() => ++_next;
  int newOperation() => nextOperation();

  void diagnostic(int op, String stage, Map<String, Object> fields) {
    if (identical(current, this)) {
      _append({'event': 'diagnostic-$stage', 'op': op, ...fields});
    }
  }

  void generation(int op, String stage, Map<String, Object> fields) {
    if (identical(current, this)) {
      _append({'event': 'generation-$stage', 'op': op, ...fields});
    }
  }

  void semanticsChanged() => _append({
    'event': 'accessibility',
    'enabled': WidgetsBinding.instance.semanticsEnabled,
  });

  void recordEnvironment(Map<String, Object?> environment) {
    if (!identical(current, this) || _paused) return;
    try {
      final pending = _file('environment.tmp');
      pending.writeAsStringSync(jsonEncode(environment), flush: true);
      pending.renameSync(_file('environment').path);
    } on FileSystemException {
      // The last complete snapshot remains available.
    }
  }

  void finishTiming(
    GalleryTiming operation,
    Duration elapsed,
    int count, {
    String outcome = 'ok',
  }) {
    if (!identical(current, this)) return;
    final slow = elapsed.inMilliseconds >= operation.thresholdMs;
    final thumbs = operation == GalleryTiming.thumbnailBatch;
    if (!slow &&
        outcome != 'failed' &&
        !(thumbs && (_queued > 0 || _skipped > 0))) {
      return;
    }
    _append({
      'event': slow ? 'gallery-slow' : 'gallery-batch',
      'operation': operation.name,
      'ms': elapsed.inMilliseconds,
      'count': count,
      'outcome': outcome,
      if (thumbs) ...{
        'queued': _queued,
        'maxWaitMs': _maxWaitMs,
        'skipped': _skipped,
        'failures': _decodeFailures,
      },
    }, flush: outcome != 'ok');
  }

  // Many decoded thumbnails in a scrolling grid share one timed batch.
  void beginThumbnail() {
    if (_decoding++ == 0) _decodeClock = Stopwatch()..start();
  }

  void endThumbnail({
    required bool failed,
    bool skipped = false,
    bool cached = false,
    Duration? waited,
  }) {
    final elapsed = _decodeClock!.elapsed;
    if (failed) _decodeFailures++;
    if (skipped) _skipped++;
    if (waited != null) {
      _queued++;
      if (waited.inMilliseconds > _maxWaitMs) {
        _maxWaitMs = waited.inMilliseconds;
      }
    }
    if (!cached || failed || skipped || waited != null) _decoded++;
    if (--_decoding > 0 && elapsed.inSeconds < 2) return;
    if (_decoded > 0) {
      finishTiming(
        GalleryTiming.thumbnailBatch,
        elapsed,
        _decoded,
        outcome: _decodeFailures == 0 ? 'ok' : 'failed',
      );
    }
    _queued = _skipped = _maxWaitMs = 0;
    _decoded = _decodeFailures = 0;
    _decodeClock = _decoding == 0 ? null : (Stopwatch()..start());
  }

  Future<void> recordHeartbeat() async {
    if (_heartbeatPending || !identical(current, this)) return;
    _heartbeatPending = true;
    try {
      if (!_paused) {
        await _file(
          'heartbeat',
        ).writeAsString(DateTime.now().toUtc().toIso8601String());
      }
    } on FileSystemException {
      // An inaccessible profile must not interrupt the UI isolate.
    } finally {
      _heartbeatPending = false;
    }
  }

  void pointerTab(String from, String to) =>
      _append({'event': 'tab-pointer', 'from': from, 'tab': to}, flush: false);

  void requestTab(String tab, {String? from}) {
    if (_tabOperation != null) {
      _append({'event': 'tab-superseded', 'op': _tabOperation, 'tab': _tab});
    }
    _tab = tab;
    _tabStart = _clock.elapsedMilliseconds;
    _tabOperation = newOperation();
    _append({
      'event': 'tab-request',
      'from': ?from,
      'op': _tabOperation,
      'tab': tab,
      'semanticsEnabled': WidgetsBinding.instance.semanticsEnabled,
    });
  }

  void observeBuiltTab(String tab) {
    if (_tab == null) {
      _tab = tab;
      _tabStart = _clock.elapsedMilliseconds;
      _tabOperation = newOperation();
      _append({
        'event': 'tab-initial',
        'op': _tabOperation,
        'tab': tab,
      }, flush: false);
    }
    final op = _tabOperation;
    if (op == null || tab != _tab || _buildingTab == op) return;
    _buildingTab = op;
    _append({'event': 'tab-build', 'op': op, 'tab': tab}, flush: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!identical(current, this) || _tabOperation != op) return;
      _append({
        'event': 'tab-frame',
        'op': op,
        'tab': tab,
        'ms': _clock.elapsedMilliseconds - _tabStart,
      });
      _tabOperation = null;
    });
  }

  int beginAssistant(
    String action,
    bool automatic,
    Map<String, Object> references,
  ) {
    final op = newOperation();
    _append({
      'event': '$action-start',
      'op': op,
      'automatic': automatic,
      ...references,
    });
    return op;
  }

  void finishAssistant(
    int op,
    String action,
    String outcome,
    Map<String, Object> references,
  ) {
    if (identical(current, this)) {
      _append({
        'event': '$action-end',
        'op': op,
        'outcome': outcome,
        ...references,
      });
    }
  }

  void _append(Map<String, Object?> event, {bool flush = true}) {
    try {
      if (_paused) return;
      final file = _file('events');
      final line = jsonEncode({
        'at': DateTime.now().toUtc().toIso8601String(),
        ...event,
      });
      if (file.existsSync() &&
          file.lengthSync() + utf8.encode(line).length + 1 > maxBytes) {
        file.renameSync(_file('events.1').path);
      }
      file.writeAsStringSync('$line\n', mode: FileMode.append, flush: flush);
    } on FileSystemException {
      // A full profile must never interrupt navigation or an import.
    }
  }

  Future<void> identify(String executable) async {
    final identity = _file('identity');
    try {
      if (_paused) return;
      identity.writeAsStringSync(
        '${jsonEncode({'version': kAppVersion, 'build': kAppBuild, 'os': Platform.operatingSystemVersion, 'abi': Abi.current().toString()})}\n',
        flush: true,
      );
      final hashes = await Isolate.run(() => _binaryHashes(executable));
      if (identical(current, this) && !_paused) {
        identity.writeAsStringSync(
          '${jsonEncode(hashes)}\n',
          mode: FileMode.append,
          flush: true,
        );
      }
    } on Exception {
      // The runner's mapped-image identifiers are available before Dart starts.
    }
  }

  static Future<Map<String, String>> _binaryHashes(String executable) async {
    final base = p.dirname(executable);
    final hashes = <String, String>{};
    for (final entry in {
      'runner': executable,
      'flutter_windows.dll': p.join(base, 'flutter_windows.dll'),
      'data/app.so': p.join(base, 'data', 'app.so'),
    }.entries) {
      try {
        hashes[entry.key] =
            (await sha256.bind(File(entry.value).openRead()).first).toString();
      } on FileSystemException {
        hashes[entry.key] = 'unavailable';
      }
    }
    return hashes;
  }
}
