import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

enum CodexQuotaIssue implements Exception {
  notInstalled,
  signedOut,
  unverified,
  wrongWorkspace,
  unavailable;

  bool get invalidatesCache =>
      this == signedOut || this == unverified || this == wrongWorkspace;
}

class CodexQuotaWindow {
  const CodexQuotaWindow(this.remaining, this.resetsAt);
  final double remaining;
  final DateTime? resetsAt;

  Map<String, Object> toCache() => {
    'remaining': remaining,
    if (resetsAt != null) 'resetMs': resetsAt!.millisecondsSinceEpoch,
  };

  static CodexQuotaWindow? fromCache(Object? data) {
    if (data is! Map) return null;
    final percent = data['remaining'], ms = data['resetMs'];
    if (percent is! num ||
        !percent.isFinite ||
        percent < 0 ||
        percent > 100 ||
        (ms != null && (ms is! int || ms <= 0 || ms > 253402300799999))) {
      return null;
    }
    return CodexQuotaWindow(
      percent.toDouble(),
      ms is int ? DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true) : null,
    );
  }
}

typedef QuotaBinding = ({String profileId, String email, String workspaceId});

class CodexQuota {
  const CodexQuota({
    required this.accountId,
    required this.email,
    required this.workspace,
    required this.plan,
    this.weekly,
    this.fiveHour,
  });

  final String accountId, email, workspace, plan;
  final CodexQuotaWindow? weekly, fiveHour;

  bool matchesEmail(String other) =>
      other.trim().isNotEmpty &&
      email.trim().toLowerCase() == other.trim().toLowerCase();

  Map<String, Object> toCache() => {
    'accountId': accountId,
    'email': email,
    if (fiveHour != null) 'fiveHour': fiveHour!.toCache(),
    if (weekly != null) 'weekly': weekly!.toCache(),
  };

  static CodexQuota? fromCache(Object? data, QuotaBinding? binding) {
    if (binding == null ||
        data is! Map ||
        data['accountId'] != binding.workspaceId ||
        data['email'] is! String) {
      return null;
    }
    final fiveHour = CodexQuotaWindow.fromCache(data['fiveHour']);
    final weekly = CodexQuotaWindow.fromCache(data['weekly']);
    if (fiveHour == null && weekly == null) return null;
    final quota = CodexQuota(
      accountId: binding.workspaceId,
      email: data['email'] as String,
      workspace: '',
      plan: '',
      fiveHour: fiveHour,
      weekly: weekly,
    );
    return quota.matchesEmail(binding.email) ? quota : null;
  }

  factory CodexQuota.fromReplies(Map account, Map usage) {
    final id = usage['accountId'];
    if (id is! String || id.trim().isEmpty) throw CodexQuotaIssue.unverified;
    final buckets = usage['rateLimitsByLimitId'];
    final legacy = usage['rateLimits'];
    final bucket = buckets is Map && buckets.isNotEmpty
        ? buckets['codex']
        : legacy is Map &&
              (legacy['limitId'] == null || legacy['limitId'] == 'codex')
        ? legacy
        : null;
    if (bucket is! Map) throw CodexQuotaIssue.unavailable;
    final windows = <int, CodexQuotaWindow>{};
    for (final w in [bucket['primary'], bucket['secondary']]) {
      if (w is! Map) continue;
      final minutes = w['windowDurationMins'], used = w['usedPercent'];
      if (minutes is! int ||
          (minutes != 300 && minutes != 10080) ||
          used is! num ||
          !used.isFinite ||
          used < 0 ||
          used > 100) {
        continue;
      }
      final seconds = w['resetsAt'];
      final reset = seconds is int && seconds > 0 && seconds <= 253402300799
          ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)
          : null;
      windows[minutes] = CodexQuotaWindow(100 - used.toDouble(), reset);
    }
    if (windows.isEmpty) throw CodexQuotaIssue.unavailable;
    return CodexQuota(
      accountId: id,
      email: account['email'] as String? ?? '',
      workspace: account['workspaceName'] as String? ?? '',
      plan: account['planType'] as String? ?? '',
      weekly: windows[10080],
      fiveHour: windows[300],
    );
  }
}

Future<String> _codexExecutable() async {
  final env = Platform.environment;
  final windows = Platform.isWindows;
  final path = (env['PATH'] ?? '').split(windows ? ';' : ':');
  for (final entry in path) {
    final dir = entry.replaceAll('"', '');
    if (!p.isAbsolute(dir)) continue;
    final native = File(p.join(dir, windows ? 'codex.exe' : 'codex'));
    if (await native.exists()) return native.path;
    if (windows && await File(p.join(dir, 'codex.cmd')).exists()) {
      for (final arch in ['x86_64', 'aarch64']) {
        final vendor = p.join(
          'vendor',
          '$arch-pc-windows-msvc',
          'codex',
          'codex.exe',
        );
        final npm = p.join(dir, 'node_modules', '@openai', 'codex');
        for (final exe in [
          p.join(npm, vendor),
          p.join(
            npm,
            'node_modules',
            '@openai',
            'codex-win32-${arch == 'aarch64' ? 'arm64' : 'x64'}',
            vendor,
          ),
        ]) {
          if (await File(exe).exists()) return exe;
        }
      }
    }
  }
  // An Explorer-launched Plana doesn't inherit the Store app's private PATH.
  final system = env['SystemRoot'];
  if (windows && system != null) {
    final lookup = await Process.start(
      p.join(system, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
      const [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        "(Get-AppxPackage -Name OpenAI.Codex | Where-Object PackageFamilyName -eq 'OpenAI.Codex_2p2nqsd0c76g0' | Select-Object -First 1).InstallLocation",
      ],
    );
    unawaited(lookup.stderr.drain<void>());
    try {
      final location =
          (await lookup.stdout
                  .transform(systemEncoding.decoder)
                  .join()
                  .timeout(const Duration(seconds: 6)))
              .trim();
      if (p.isAbsolute(location)) {
        final exe = File(p.join(location, 'app', 'resources', 'codex.exe'));
        if (await exe.exists()) return exe.path;
      }
    } finally {
      lookup.kill();
    }
  }
  throw CodexQuotaIssue.notInstalled;
}

Future<CodexQuota> readLocalCodexQuota() async {
  final exe = await _codexExecutable();
  final process = await Process.start(exe, const [
    'app-server',
    '--listen',
    'stdio://',
  ], workingDirectory: Directory.systemTemp.path);
  unawaited(process.stderr.drain<void>());
  final lines = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  final deadline = DateTime.now().add(const Duration(seconds: 18));
  Future<Map> request(int id, String method, Map params) async {
    process.stdin.writeln(
      jsonEncode({'id': id, 'method': method, 'params': params}),
    );
    await process.stdin.flush();
    while (await lines.moveNext().timeout(
      deadline.difference(DateTime.now()),
    )) {
      final reply = jsonDecode(lines.current);
      if (reply is! Map || reply['id'] != id) continue;
      if (reply['result'] case final Map result) return result;
      throw CodexQuotaIssue.unavailable;
    }
    throw CodexQuotaIssue.unavailable;
  }

  try {
    await request(1, 'initialize', {
      'clientInfo': {
        'name': 'plana_windows',
        'title': 'Plana Windows',
        'version': '1',
      },
      'capabilities': <String, dynamic>{},
    });
    process.stdin.writeln('{"method":"initialized","params":{}}');
    const accountParams = {'refreshToken': false};
    final before = await request(2, 'account/read', accountParams);
    final account = before['account'];
    if (account is! Map || account['type'] != 'chatgpt') {
      throw CodexQuotaIssue.signedOut;
    }
    final usage = await request(3, 'account/rateLimits/read', {
      'excludeResetCreditDetails': true,
    });
    final after = await request(4, 'account/read', accountParams);
    final current = after['account'];
    if (current is! Map ||
        current['type'] != 'chatgpt' ||
        after['userId'] != before['userId'] ||
        current['email'] != account['email'] ||
        current['workspaceName'] != account['workspaceName'] ||
        current['planType'] != account['planType']) {
      throw CodexQuotaIssue.wrongWorkspace;
    }
    return CodexQuota.fromReplies(account, usage);
  } finally {
    // Only the stdio child started for this read is owned by Plana.
    try {
      await process.stdin.close().timeout(const Duration(seconds: 1));
      await process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      process.kill();
    } on IOException {
      process.kill();
    } finally {
      await lines.cancel();
    }
  }
}
