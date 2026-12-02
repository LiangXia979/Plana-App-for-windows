import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../util/runtime_diagnostics.dart';
import 'session_history.dart';
import 'windows_incident_report.dart';

final windowsDiagnostics = WindowsDiagnostics();
final windowsDiagnosticsProvider = Provider((ref) => windowsDiagnostics);

/// The runner owns the preference so it can record a startup failure before
/// Dart starts. Both writers use the directory returned by that same runner.
class WindowsDiagnostics extends ChangeNotifier {
  static const _channel = MethodChannel('plana/diagnostics');
  Directory? _directory;
  bool _enabled = false;
  bool _busy = false;
  bool _dumpEnabled = false;
  bool get dumpEnabled => _dumpEnabled;
  bool _recentEnabled = false;
  String? _session;
  SessionHistory? _history;
  Timer? _heartbeat;
  bool get enabled => _enabled;
  bool get recentEnabled => _recentEnabled;
  bool get busy => _busy;

  Future<void> _readStatus() async {
    final status = await _channel.invokeMapMethod<String, Object?>('status');
    final path = status?['directory'];
    if (path is! String || path.isEmpty) {
      throw const FileSystemException('Diagnostic directory unavailable');
    }
    _directory = Directory(path);
    _enabled = status?['enabled'] == true;
    _dumpEnabled = status?['dumpEnabled'] == true;
    _recentEnabled = status?['recentEnabled'] == true;
    final id = status?['session'];
    _session = id is String && SessionHistory.validId.hasMatch(id) ? id : null;
  }

  void _startHistory() {
    _stopHistory();
    final id = _session;
    if (!_recentEnabled || id == null) return;
    final journal = SessionHistory(
      Directory(p.join(_directory!.parent.path, 'recent-sessions')),
      id,
    );
    _history = SessionHistory.current = journal;
    WidgetsBinding.instance.addSemanticsEnabledListener(
      journal.semanticsChanged,
    );
    journal.semanticsChanged();
    unawaited(journal.recordHeartbeat());
    _heartbeat = Timer.periodic(const Duration(seconds: 15), (_) {
      unawaited(journal.recordHeartbeat());
    });
    unawaited(journal.identify(Platform.resolvedExecutable));
  }

  void _stopHistory() {
    _heartbeat?.cancel();
    _heartbeat = null;
    final history = _history;
    if (history == null) return;
    WidgetsBinding.instance.removeSemanticsEnabledListener(
      history.semanticsChanged,
    );
    if (identical(history, SessionHistory.current)) {
      SessionHistory.current = null;
    }
    _history = null;
  }

  @override
  void dispose() {
    _stopHistory();
    super.dispose();
  }

  Future<void> initialize() async {
    try {
      await _readStatus();
      _startHistory();
      if (_enabled) {
        RuntimeDiagnostics.initialize(
          directory: _directory,
          shareable: true,
          windowsSession: _session,
        );
      }
    } on Exception {
      // Even a missing channel or inaccessible profile must allow startup.
    }
  }

  Future<Directory> logDirectory() async {
    if (_directory == null) await _readStatus();
    return _directory!;
  }

  Future<void> setEnabled(bool value) async {
    if (_busy) return;
    _busy = true;
    notifyListeners();
    try {
      final directory = await logDirectory();
      if (value == _enabled) return;
      if (value) {
        await _channel.invokeMethod<void>('setEnabled', true);
        _enabled = true;
        final log = RuntimeDiagnostics.initialize(
          directory: directory,
          shareable: true,
          windowsSession: _session,
        );
        if (log == null) {
          // Keep the switch aligned with the runner even if rolling back also
          // fails. The user can still turn off the native writer in that case.
          await _channel.invokeMethod<void>('setEnabled', false);
          _enabled = false;
          throw const FileSystemException('Cannot write diagnostic log');
        }
      } else {
        await _channel.invokeMethod<void>('setEnabled', false);
        _enabled = false;
        RuntimeDiagnostics.current?.event('recording-stopped');
        RuntimeDiagnostics.current?.dispose();
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> setRecentEnabled(bool value) async {
    if (_busy) return;
    _busy = true;
    notifyListeners();
    try {
      await logDirectory();
      await _channel.invokeMethod<void>('setRecentEnabled', value);
      _recentEnabled = value;
      if (value) {
        _startHistory();
      } else {
        _stopHistory();
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> setDumpEnabled(bool value) async {
    if (_busy) return;
    _busy = true;
    notifyListeners();
    try {
      await _channel.invokeMethod<void>('setDumpEnabled', value);
      _dumpEnabled = value;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<WindowsIncidentReport?> claimInterruptedSession() async {
    if (!_recentEnabled || _directory == null) return null;
    final id = await _channel.invokeMethod<String>('claimInterruptedSession');
    if (id == null || !SessionHistory.validId.hasMatch(id) || id == _session) {
      return null;
    }
    return WindowsIncidentReport(_directory!, id);
  }

  Future<({int total, int cleanable, int failed})> storageUsage({
    bool clean = false,
  }) async {
    final usage = await _channel.invokeMapMethod<String, int>(
      clean ? 'cleanDiagnosticStorage' : 'diagnosticStorage',
    );
    return (
      total: usage?['total'] ?? 0,
      cleanable: usage?['cleanable'] ?? 0,
      failed: usage?['failed'] ?? 0,
    );
  }

  Future<WindowsIncidentReport?> currentReport() async {
    await _readStatus();
    final id = _session;
    return id == null
        ? null
        : WindowsIncidentReport(_directory!, id, isCurrent: true);
  }

  Future<WindowsIncidentReport?> previousReport() async {
    final logs = await logDirectory();
    final id = await _channel.invokeMethod<String>('previousSession');
    if (id == null || !SessionHistory.validId.hasMatch(id) || id == _session) {
      return null;
    }
    return WindowsIncidentReport(logs, id);
  }

  Future<List<WindowsIncidentReport>> previousReports() async {
    final logs = await logDirectory();
    final ids = await _channel.invokeListMethod<String>('previousSessions');
    return [
      for (final id in ids ?? const <String>[])
        if (id != _session && SessionHistory.validId.hasMatch(id))
          WindowsIncidentReport(logs, id),
    ];
  }

  Future<List<String>> displayAdapters() async {
    try {
      return await _channel.invokeListMethod<String>('displayAdapters') ?? [];
    } on Exception {
      return [];
    }
  }
}
