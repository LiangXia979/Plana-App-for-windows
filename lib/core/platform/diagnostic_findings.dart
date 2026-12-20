import 'dart:convert';

import 'diagnostic_operation.dart';
import 'session_history.dart';

final _kinds = DiagnosticKind.values.map((k) => k.name).toSet();
final _phases = DiagnosticPhase.values.map((p) => p.name).toSet();
final _routes = DiagnosticRoute.values.map((r) => r.name).toSet();
final _outcomes = DiagnosticOutcome.values.map((o) => o.name).toSet();
final _gallery = GalleryTiming.values.map((g) => g.name).toSet();

/// Input files have already been matched to one process and creation time.
/// Never lift an error string, URL, unknown enum or model reply into a finding.
List<Map<String, Object>> recentDiagnosticFindings(
  List<Map<String, dynamic>> brief,
  Map<String, String> snapshot,
) {
  final records = <Object, ({DateTime time, Map<String, Object> fields})>{};
  final unmatched = <String, List<DateTime>>{};
  void collect(Map<String, dynamic> row, {required bool detailed}) {
    final at = row['at'];
    if (at is! String) return;
    final time = DateTime.tryParse(at);
    if (time == null || !time.isUtc) return;
    final fields = _finding(row, detailed);
    if (fields == null) return;
    final stamp = time.toIso8601String();
    final op = fields['op'];
    // Error handlers mirror a single exception without an operation ID.
    // Pair across channels only, consuming each brief event at most once.
    final event = fields['event'] as String;
    if (op == null &&
        const {
          'startup-error',
          'flutter-error',
          'unhandled-error',
        }.contains(event)) {
      final pending = unmatched.putIfAbsent(event, () => []);
      if (detailed) {
        final i = pending.indexWhere(
          (other) => time.difference(other).abs() < const Duration(seconds: 1),
        );
        if (i >= 0) {
          pending.removeAt(i);
          return;
        }
      } else {
        pending.add(time);
      }
    }
    // Typed operations are mirrored to both journals with slightly different
    // timestamps. Keep separate failures and recoveries. Repeated samples of
    // the same Bot outage retain their most recent retry counter.
    final key = (
      fields['event'],
      fields['operation'],
      op ?? stamp,
      fields['phase'],
      fields['outcome'],
      fields['reason'],
      fields['type'],
    );
    if (records[key]?.time.isAfter(time) ?? false) return;
    records[key] = (time: time, fields: {'at': stamp, ...fields});
  }

  for (final row in brief) {
    collect(row, detailed: false);
  }
  for (final entry in snapshot.entries) {
    if (!entry.key.startsWith('details/dart-')) continue;
    for (final line in const LineSplitter().convert(entry.value)) {
      try {
        final row = jsonDecode(line);
        if (row is Map<String, dynamic>) collect(row, detailed: true);
      } on FormatException {
        // A partial log line or nested diagnostic must not hide older failures.
      }
    }
  }
  final sorted = records.values.toList()
    ..sort((a, b) => b.time.compareTo(a.time));
  return sorted.take(8).map((entry) => entry.fields).toList();
}

Map<String, Object>? _finding(Map<String, dynamic> row, bool detailed) {
  final event = row['event'];
  if (event is! String) return null;
  final result = <String, Object>{'event': event};
  final detail = row['detail'];
  var fields = row;
  switch (event) {
    case 'diagnostic-failure' || 'diagnostic-end':
      if (detailed) {
        if (detail is! String) return null;
        final parsed = jsonDecode(detail);
        if (parsed is! Map<String, dynamic>) return null;
        fields = parsed;
      }
      final outcome = fields['outcome'];
      if (!_kinds.contains(fields['operation'])) return null;
      if (event == 'diagnostic-end' &&
          (!_outcomes.contains(outcome) ||
              outcome == 'ok' ||
              outcome == 'cancelled')) {
        return null;
      }
      result['operation'] = fields['operation'];
      if (_phases.contains(fields['phase'])) result['phase'] = fields['phase'];
      if (_routes.contains(fields['route'])) result['route'] = fields['route'];
      result['outcome'] = _outcomes.contains(outcome) ? outcome : 'failed';
      if (const {
        'SocketException',
        'HandshakeException',
        'TlsException',
        'TimeoutException',
        'ClientException',
        'HttpException',
        'WebSocketException',
        'FormatException',
        'StateError',
        'FileSystemException',
        'PathAccessException',
        'PathNotFoundException',
        'AgentFailure',
      }.contains(fields['type'])) {
        result['type'] = fields['type'];
      }
    case 'bot-connection-failed' ||
        'bot-heartbeat-timeout' ||
        'bot-subscription-timeout':
      // Older installations only recorded the event name.
      result['operation'] = 'botConnection';
      result['phase'] = switch (event) {
        'bot-heartbeat-timeout' => 'heartbeat',
        'bot-subscription-timeout' => 'subscription',
        _ => 'connect',
      };
      result['outcome'] = event.endsWith('-timeout') ? 'timeout' : 'failed';
    case 'external-oc':
      if (detail is! String) return null;
      final codes = <String, String>{};
      for (final token in detail.split(' ')) {
        final parts = token.split('=');
        if (parts.length == 2) codes[parts.first] = parts.last;
      }
      if (codes['result'] != 'failed') return null;
      result['operation'] = 'external-oc';
      result['outcome'] = 'failed';
      if (const {
        'address',
        'readCache',
        'readFile',
        'landing',
        'readPassword',
        'session',
        'guestLogin',
        'catalog',
        'parseCatalog',
        'saveCredentials',
        'saveCache',
      }.contains(codes['stage'])) {
        result['phase'] = codes['stage']!;
      }
      if (const {
        'dns',
        'refused',
        'timeout',
        'tls',
        'network',
        'protocol',
        'format',
        'file',
        'credentials',
        'unexpected',
        'http',
        'access',
      }.contains(codes['reason'])) {
        result['reason'] = codes['reason']!;
      }
      if (const {
        'app-proxy',
        'environment',
        'local-bypass',
      }.contains(codes['route'])) {
        result['route'] = codes['route']!;
      }
      fields = {
        'http': int.tryParse(codes['http'] ?? ''),
        'osCode': int.tryParse(codes['os'] ?? ''),
      };
    case 'gallery-slow' || 'gallery-batch':
      if (!_gallery.contains(fields['operation']) ||
          !const {'failed', 'index-rebuilt'}.contains(fields['outcome'])) {
        return null;
      }
      result['operation'] = fields['operation'];
      result['outcome'] = fields['outcome'];
    case 'generation-end':
      if (!const {
        'error',
        'notCharged',
        'maybeCharged',
        'rejected',
      }.contains(fields['outcome'])) {
        return null;
      }
      result['outcome'] = fields['outcome'];
    case 'generation-storage-warning' ||
        'flutter-error' ||
        'unhandled-error' ||
        'startup-error' ||
        'exit-storage-failed':
      result['outcome'] = 'failed';
    default:
      return null;
  }
  for (final key in const [
    'op',
    'parentOp',
    'ms',
    'http',
    'osCode',
    'count',
    'attemptMs',
    'retries',
    'queued',
    'maxWaitMs',
    'skipped',
    'failures',
    'malformedFrames',
  ]) {
    if (fields[key] case final int value) result[key] = value;
  }
  return result;
}
