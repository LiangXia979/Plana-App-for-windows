import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../app_info.dart';
import 'diagnostic_service.dart';

/// Device-local consent. Never part of account preferences or cloud backups.
enum TelemetryKind { crash, performance, help }

enum QueryOutcome { hit, partial, clarify, miss, failed }

enum QueryFault { limit, timeout, network, other }

final windowsTelemetry = Telemetry();
final telemetryProvider = Provider<Telemetry>((ref) => windowsTelemetry);
final _build = int.parse(kAppBuild);
typedef _Batch = ({TelemetryKind kind, int build});

/// Only accepts a fixed set of counters. There is no event, message, error,
/// log, device ID or custom metadata field in the API or on the wire.
class Telemetry extends ChangeNotifier {
  Telemetry({TelemetryUpload Function()? createUpload})
    : _createUpload = createUpload ?? _WorkerUpload.new;

  static const endpoint = telemetryUrl;
  final TelemetryUpload Function() _createUpload;
  final _enabled = <TelemetryKind>{};
  final _pending = <_Batch, Map<String, int>>{};
  Directory? _directory;
  bool _ready = false;
  bool _saving = false;
  bool _disposed = false;
  bool _sending = false;
  bool _first = true;
  bool Function()? _busy;
  Timer? _timer;
  TelemetryUpload? _active;
  TelemetryKind? _activeKind;
  int _helpEpoch = 0;

  bool get ready => _ready && !_saving && !_disposed;
  bool enabled(TelemetryKind kind) => _enabled.contains(kind);
  File _flag(TelemetryKind kind) => File(p.join(_directory!.path, kind.name));
  String _marker(TelemetryKind kind) =>
      kind == TelemetryKind.crash ? '1:v1:$_build' : '1:v1';

  Future<String?> _read(TelemetryKind kind) async {
    final file = _flag(kind);
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.length() > 9) {
        return null;
      }
      return await file.readAsString();
    } on FileSystemException {
      // An unreadable flag revokes this kind without blocking other batches.
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> initialize(
    Directory profile, {
    required Duration startup,
    bool Function()? busy,
  }) async {
    if (_disposed || _directory != null) return;
    _directory = Directory(p.join(profile.path, 'telemetry-v1'));
    _busy = busy;
    for (final kind in TelemetryKind.values) {
      try {
        final flag = await _read(kind);
        if (_disposed) return;
        if (flag == null) continue;
        if (kind == TelemetryKind.crash) {
          final match = RegExp(
            r'^([1ASMO]):v1:([1-9][0-9]{0,3})$',
          ).firstMatch(flag);
          if (match == null) continue;
          if (flag != _marker(kind)) {
            // Consume one native fault at most once, even across an update.
            await _flag(kind).writeAsString(_marker(kind), flush: true);
            if (_disposed) return;
          }
          _enable(kind);
          const categories = {
            'A': 'access',
            'S': 'stack',
            'M': 'memory',
            'O': 'other',
          };
          final metric = categories[match[1]];
          if (metric != null) _count(kind, metric, build: int.parse(match[2]!));
        } else if (flag == _marker(kind)) {
          _enable(kind);
          if (kind == TelemetryKind.performance) {
            final ms = startup.inMilliseconds;
            _count(
              kind,
              ms < 1000
                  ? 'start_lt1s'
                  : ms < 3000
                  ? 'start_lt3s'
                  : ms < 8000
                  ? 'start_lt8s'
                  : 'start_slow',
            );
          }
        }
      } catch (_) {
        // A missing, corrupt or unreadable opt-in never enables reporting.
        _disable(kind);
      }
    }
    if (!_disposed) {
      _ready = true;
      notifyListeners();
    }
  }

  void _enable(TelemetryKind kind) {
    if (_enabled.add(kind) && kind == TelemetryKind.performance) {
      SchedulerBinding.instance.addTimingsCallback(_frames);
    }
  }

  void _disable(TelemetryKind kind) {
    if (_enabled.remove(kind) && kind == TelemetryKind.performance) {
      SchedulerBinding.instance.removeTimingsCallback(_frames);
    }
    if (kind == TelemetryKind.help) _helpEpoch++;
    _pending.removeWhere((batch, _) => batch.kind == kind);
    if (_activeKind == kind) _active?.cancel();
    if (_enabled.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> setEnabled(TelemetryKind kind, bool value) async {
    if (!ready || enabled(kind) == value) return;
    _saving = true;
    if (!value) _disable(kind);
    notifyListeners();
    try {
      final file = _flag(kind);
      if (value) {
        await _directory!.create(recursive: true);
        await file.writeAsString(_marker(kind), flush: true);
        if (!_disposed) _enable(kind);
      } else if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Always stop sending in this process if a preference write fails.
      _disable(kind);
      rethrow;
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  void frameworkError({required bool unhandled}) {
    _count(TelemetryKind.crash, unhandled ? 'unhandled' : 'flutter');
  }

  void _frames(List<FrameTiming> frames) {
    for (final frame in frames) {
      final us = math.max(
        frame.buildDuration.inMicroseconds,
        frame.rasterDuration.inMicroseconds,
      );
      _count(
        TelemetryKind.performance,
        us < 16667
            ? 'frame_ok'
            : us < 100000
            ? 'frame_slow'
            : 'frame_stall',
      );
    }
  }

  /// Captures consent at the start of a turn. Cancelling, disabling, or
  /// completing a turn twice cannot count a stale result.
  HelpSample? beginHelp() =>
      enabled(TelemetryKind.help) ? HelpSample._(this, _helpEpoch) : null;

  void _count(TelemetryKind kind, String metric, {int? build}) {
    if (!enabled(kind)) return;
    final totals = _pending[(kind: kind, build: build ?? _build)] ??= {};
    final n = totals[metric] ?? 0;
    if (n < (metric.startsWith('frame_') ? 1000000 : 1000)) {
      totals[metric] = n + 1;
    }
    _schedule();
  }

  void _schedule() {
    if (_timer != null || _sending || _pending.isEmpty || _disposed) return;
    _timer = Timer(Duration(minutes: _first ? 1 : 15), () {
      _timer = null;
      unawaited(flush());
    });
  }

  String _payload(_Batch batch) => jsonEncode({
    'v': 1,
    'build': batch.build,
    'kind': batch.kind.name,
    'counts': _pending[batch],
  });

  List<String> get preview =>
      _pending.keys.map(_payload).toList(growable: false);

  /// Bounded, best-effort delivery. Never retry an ambiguous response: the
  /// server does not track installations or use request IDs for deduplication.
  Future<void> flush() async {
    if (_disposed || _sending || _pending.isEmpty) return;
    _sending = true;
    try {
      for (final batch in _pending.keys.toList()) {
        if (_disposed || (_busy?.call() ?? false)) return;
        final kind = batch.kind;
        final totals = _pending[batch];
        if (totals == null) continue;
        // Re-check the disk flag in case another window revoked consent.
        final flag = await _read(kind);
        if (_disposed ||
            !enabled(kind) ||
            !identical(totals, _pending[batch])) {
          continue;
        }
        if (flag != _marker(kind)) {
          _disable(kind);
          notifyListeners();
          continue;
        }
        if (_busy?.call() ?? false) return;
        _first = false;
        final body = _payload(batch);
        _pending.remove(batch);
        _activeKind = kind;
        try {
          final upload = _active = _createUpload();
          final sent = await upload
              .send(body)
              .timeout(const Duration(seconds: 5));
          if (!sent) break;
        } finally {
          _active?.cancel();
          _active = null;
          _activeKind = null;
        }
      }
    } catch (_) {
      // No error propagation, retries, diagnostics or raw network logs.
      _first = false;
    } finally {
      _sending = false;
      _schedule();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final kind in TelemetryKind.values) {
      _disable(kind);
    }
    super.dispose();
  }
}

class HelpSample {
  HelpSample._(this._owner, this._epoch);
  final Telemetry _owner;
  final int _epoch;
  final _clock = Stopwatch()..start();

  void finish(
    QueryOutcome outcome, {
    required bool assisted,
    QueryFault? fault,
  }) {
    const kind = TelemetryKind.help;
    if (!_clock.isRunning ||
        _epoch != _owner._helpEpoch ||
        !_owner.enabled(kind)) {
      return;
    }
    _clock.stop();
    final counts = _owner._pending[(kind: kind, build: _build)];
    if (counts != null &&
        counts.entries
                .where((e) => e.key.startsWith('t_'))
                .fold<int>(0, (n, e) => n + e.value) >=
            1000) {
      return;
    }
    final ms = _clock.elapsedMilliseconds;
    _owner._count(kind, '${assisted ? "assist" : "local"}_${outcome.name}');
    _owner._count(
      kind,
      ms < 1000
          ? 't_lt1s'
          : ms < 5000
          ? 't_lt5s'
          : ms < 15000
          ? 't_lt15s'
          : 't_slow',
    );
    if (fault != null) _owner._count(kind, 'err_${fault.name}');
  }
}

abstract interface class TelemetryUpload {
  Future<bool> send(String body);
  void cancel();
}

class _WorkerUpload implements TelemetryUpload {
  // Isolated client: never inherits an upstream API session or authorization.
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    ..userAgent = 'Plana-Windows';
  @override
  Future<bool> send(String body) async {
    final bytes = utf8.encode(body);
    final request = await _client.postUrl(Uri.parse(Telemetry.endpoint));
    request
      ..followRedirects = false
      ..persistentConnection = false
      ..contentLength = bytes.length
      ..headers.contentType = ContentType.json
      ..add(bytes);
    final response = await request.close();
    return response.statusCode == 204;
  }

  @override
  void cancel() => _client.close(force: true);
}
