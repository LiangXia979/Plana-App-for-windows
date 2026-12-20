import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'diagnostic_findings.dart';
import 'session_history.dart';

/// A runner-issued process creation FILETIME and PID identify one launch,
/// including when two Plana windows run different builds at the same time.
class WindowsIncidentReport {
  WindowsIncidentReport(this.logs, this.id, {this.isCurrent = false}) {
    if (!SessionHistory.validId.hasMatch(id)) {
      throw const FormatException('session');
    }
  }
  final Directory logs;
  final String id;
  final bool isCurrent;
  bool get incomplete => !isCurrent && !_regular(_sessionFile('end'));
  int get creation => int.parse(id.split('-').first);
  int get processId => int.parse(id.split('-').last);
  DateTime get start => DateTime.fromMicrosecondsSinceEpoch(
    creation ~/ 10 - 11644473600000000,
    isUtc: true,
  );
  File _sessionFile(String suffix) =>
      File(p.join(logs.parent.path, 'recent-sessions', '$id.$suffix'));
  String get _nativeStem {
    final s = start.toIso8601String();
    final stamp = s.substring(0, 10).replaceAll('-', '');
    final time = s.substring(11, 19).replaceAll(':', '');
    return 'native-$stamp-$time-${s.substring(20, 23)}-$processId';
  }

  File get _dump =>
      File(p.join(logs.parent.path, 'diagnostics', '$_nativeStem.dmp'));
  bool get hasDump => _dumpStatus == 'available';

  // Check just the MINIDUMP_HEADER and directory bounds. A crash during
  // MiniDumpWriteDump can leave a zero-length or truncated file behind.
  String get _dumpStatus {
    if (isCurrent) return 'unavailable';
    try {
      if (!_regular(_dump)) return 'missing';
      final file = _dump.openSync();
      try {
        final bytes = file.readSync(32);
        if (bytes.length < 32) return 'invalid';
        final header = ByteData.sublistView(bytes);
        final streams = header.getUint32(8, Endian.little);
        final offset = header.getUint32(12, Endian.little);
        if (header.getUint32(0, Endian.little) != 0x504d444d ||
            header.getUint16(4, Endian.little) != 0xa793 ||
            streams == 0 ||
            offset < 32 ||
            offset + 12 * streams > file.lengthSync()) {
          return 'invalid';
        }
        return 'available';
      } finally {
        file.closeSync();
      }
    } on FileSystemException {
      return 'unavailable';
    }
  }

  static bool _regular(File f) =>
      FileSystemEntity.typeSync(f.path, followLinks: false) ==
      FileSystemEntityType.file;

  static Map<String, Object?> matchWindowsEvents(
    String xml,
    int creation,
    int pid,
  ) {
    const executable = 'plana_app_for_windows.exe';
    final matches = <Map<String, Object?>>[];
    final confirmedIds = <String>{};
    final wer = <({String id, Map<String, Object?> evidence})>[];
    final guid = RegExp(r'^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$');
    final hex = RegExp(r'^(?:0x)?[a-f0-9]{1,16}$', caseSensitive: false);
    for (final event in XmlDocument.parse(xml).findAllElements('Event')) {
      final system = event.getElement('System');
      final id = int.tryParse(system?.getElement('EventID')?.innerText ?? '');
      final provider = system?.getElement('Provider')?.getAttribute('Name');
      final fields = {
        for (final node in event.findAllElements('Data'))
          node.getAttribute('Name'): node.innerText.trim(),
      };
      final at = DateTime.tryParse(
        system?.getElement('TimeCreated')?.getAttribute('SystemTime') ?? '',
      )?.toUtc().toIso8601String();
      final reportId =
          (fields['ReportId'] ?? fields['IntegratorReportId'] ?? '')
              .toLowerCase()
              .replaceAll(RegExp(r'^\{|\}$'), '');
      final hasId =
          guid.hasMatch(reportId) &&
          reportId != '00000000-0000-0000-0000-000000000000';
      if (id == 1001 && provider == 'Windows Error Reporting') {
        if (hasId && fields['P1']?.toLowerCase() == executable) {
          wer.add((id: reportId, evidence: {'eventId': id, 'at': at}));
        }
        continue;
      }
      if (!(id == 1000 && provider == 'Application Error' ||
          id == 1002 && provider == 'Application Hang')) {
        continue;
      }
      if (fields['AppName']?.toLowerCase() != executable) continue;

      final rawPid = (fields['ProcessId'] ?? '').toLowerCase();
      final started =
          (fields['ProcessCreationTime'] ?? fields['StartTime'] ?? '')
              .toLowerCase()
              .replaceFirst(RegExp('^0x'), '');
      if ((int.tryParse(rawPid) != pid &&
              int.tryParse(rawPid.replaceFirst(RegExp('^0x'), ''), radix: 16) !=
                  pid) ||
          int.tryParse(started, radix: 16) != creation) {
        continue;
      }
      if (hasId) confirmedIds.add(reportId);
      final module = fields['ModuleName'] ?? '';
      matches.add({
        'eventId': id,
        'at': at,
        if (id == 1000) ...{
          'module':
              RegExp(
                r'^[a-z\d._-]+\.(dll|exe)$',
                caseSensitive: false,
              ).hasMatch(module)
              ? module
              : 'unknown',
          for (final (key, field) in const [
            ('exceptionCode', 'ExceptionCode'),
            ('offset', 'FaultingOffset'),
          ])
            key: hex.hasMatch(fields[field] ?? '') ? fields[field] : null,
        },
      });
    }
    // WER often has no target PID or creation time. The provider's own PID
    // belongs to the reporter. Join only through an already verified report.
    matches.addAll(
      wer
          .where((item) => confirmedIds.contains(item.id))
          .map((item) => item.evidence),
    );
    return {
      'status': matches.isEmpty ? 'no-match' : 'matched',
      'events': matches,
    };
  }

  Future<Map<String, Object?>> windowsEvents() async {
    Process? query;
    try {
      final system = Platform.environment['SystemRoot'];
      if (system == null) return {'status': 'unavailable'};
      final since = start.toIso8601String().substring(0, 23);
      final filter =
          "*[System[(EventID=1000 or EventID=1002 or EventID=1001) and "
          "TimeCreated[@SystemTime>='${since}Z']] and "
          "EventData[Data[@Name='AppName']='plana_app_for_windows.exe' or "
          "Data[@Name='P1']='plana_app_for_windows.exe']]";
      query = await Process.start(p.join(system, 'System32', 'wevtutil.exe'), [
        'qe',
        'Application',
        '/q:$filter',
        '/rd:true',
        '/c:128',
        '/f:xml',
        '/e:Events',
        '/uni:true',
      ]);
      final output = BytesBuilder(copy: false);
      var code = -1;
      await Future.wait<void>([
        query.stdout.forEach(output.add),
        query.stderr.drain<void>(),
        query.exitCode.then((value) {
          code = value;
        }),
      ]).timeout(const Duration(seconds: 8));
      if (code != 0) return {'status': 'unavailable'};
      final bytes = output.takeBytes();
      if (bytes.isEmpty) return {'status': 'no-match', 'events': []};
      final data = ByteData.sublistView(bytes);
      final xml = String.fromCharCodes([
        for (var i = 0; i + 1 < bytes.length; i += 2)
          data.getUint16(i, Endian.little),
      ]).replaceFirst('\uFEFF', '').trim();
      return matchWindowsEvents(xml, creation, processId);
    } on TimeoutException {
      query?.kill();
      return {'status': 'timeout'};
    } on Exception {
      return {'status': 'unavailable'};
    }
  }

  Map<String, String> _snapshot() {
    final files = <String, String>{};
    void read(String key, File file) {
      if (!_regular(file)) return;
      try {
        files[key] = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
      } on PathNotFoundException {
        // A different instance can expire an optional detailed log.
      }
    }

    for (final name in [
      'run',
      'end',
      'identity',
      'events.1',
      'events',
      'environment',
      'heartbeat',
      'exit',
      'window.1',
      'window',
    ]) {
      read(name, _sessionFile(name));
    }
    read('details/native.log', File(p.join(logs.path, '$_nativeStem.log')));
    if (logs.existsSync()) {
      final names = RegExp(
        '^dart-[0-9]+-$processId-[0-9]+-s$id\\.log(?:\\.1)?\$',
      );
      for (final file in logs.listSync(followLinks: false).whereType<File>()) {
        final name = p.basename(file.path);
        if (names.hasMatch(name)) read('details/$name', file);
      }
    }
    return files;
  }

  Future<void> export(
    File destination, {
    required bool includeDump,
    Map<String, Object?>? currentEnvironment,
  }) async {
    if (isCurrent) {
      // Capture the Dart journal and its rotation on the owning isolate in one
      // turn. Compression cannot race active appends or hold the writer open.
      final snapshot = _snapshot();
      if (currentEnvironment != null) {
        snapshot['environment'] = jsonEncode(currentEnvironment);
      }
      final at = DateTime.now().toUtc().toIso8601String();
      await Isolate.run(
        () => _writeArchive(
          destination,
          {'status': 'live-session'},
          snapshot,
          capturedUtc: at,
          includeDump: false,
        ),
      );
      return;
    }
    final system = await windowsEvents();
    await Isolate.run(
      () => writeArchive(destination, system, includeDump: includeDump),
    );
  }

  void writeArchive(
    File destination,
    Map<String, Object?> system, {
    required bool includeDump,
  }) => _writeArchive(
    destination,
    system,
    _snapshot(),
    includeDump: includeDump && !isCurrent,
  );

  // The brief journal and the detailed Dart logs cover different events. Only
  // promote the event name and timestamp. Free-form details stay in their log.
  static Map<String, String>? _lastDartEvent(Map<String, String> snapshot) {
    DateTime? latest;
    Map<String, String>? result;
    final eventName = RegExp(r'^[a-z][a-z0-9-]{0,63}$');
    for (final file in snapshot.entries) {
      if (!file.key.startsWith('details/dart-')) continue;
      for (final line in const LineSplitter().convert(file.value).reversed) {
        try {
          if (jsonDecode(line) case {'at': String at, 'event': String event}) {
            final time = DateTime.tryParse(at);
            if (time == null || !time.isUtc || !eventName.hasMatch(event)) {
              continue;
            }
            if (latest == null || time.isAfter(latest)) {
              latest = time;
              result = {'at': time.toIso8601String(), 'event': event};
            }
            break;
          }
        } on FormatException {
          // The process may have stopped while writing the final line.
        }
      }
    }
    return result;
  }

  void _writeArchive(
    File destination,
    Map<String, Object?> system,
    Map<String, String> snapshot, {
    String? capturedUtc,
    required bool includeDump,
  }) {
    final runner = _sessionFile('run');
    if (!isCurrent && !snapshot.containsKey('run')) {
      throw const FileSystemException('Session expired');
    }
    final exit = isCurrent
        ? 'running'
        : (snapshot['end']?.trim() ?? 'incomplete');
    final runnerText = snapshot['run'] ?? '';
    final window = [
      snapshot['window.1'],
      snapshot['window'],
    ].whereType<String>().join();
    final lastWindow = const LineSplitter().convert(window).lastOrNull;
    final lastRunnerEvent = const LineSplitter()
        .convert(runnerText)
        .where(
          (line) => RegExp(r'^\d{4}-\d\d-\d\dT|^native-crash ').hasMatch(line),
        )
        .lastOrNull;
    final events = <Map<String, dynamic>>[];
    for (final suffix in ['events.1', 'events']) {
      for (final line in const LineSplitter().convert(snapshot[suffix] ?? '')) {
        try {
          final parsed = jsonDecode(line);
          if (parsed is Map<String, dynamic> && parsed['event'] is String) {
            events.add(parsed);
          }
        } on FormatException {
          /* A forced exit can leave a partial last line. */
        }
      }
    }
    final completed = events
        .where(
          (e) =>
              e['event'] == 'tab-frame' ||
              (e['event'] as String? ?? '').endsWith('-end'),
        )
        .lastOrNull;
    final observed = RegExp(
      r'^(\S+Z) (0x[0-9A-F]{8})$',
    ).firstMatch(snapshot['exit']?.trim() ?? '');
    final exitedAt = DateTime.tryParse(observed?.group(1) ?? '')?.toUtc();
    final exitCode = exitedAt == null ? null : observed?.group(2);
    final observer = RegExp(
      r'^\S+Z exit-observer-(started|start-failed) error=(\d+)\r?$',
      multiLine: true,
    ).allMatches(runnerText).lastOrNull;
    final observerStatus = exitCode != null
        ? 'exit-recorded'
        : (observer?.group(1) ?? 'no-record');
    final observerError = observerStatus == 'start-failed'
        ? int.tryParse(observer!.group(2)!)
        : null;
    final lastDart = _lastDartEvent(snapshot);
    final lastNavigation = events
        .where((e) => (e['event'] as String? ?? '').startsWith('tab-'))
        .lastOrNull;
    final lastRendered = events
        .where((e) => e['event'] == 'tab-frame')
        .lastOrNull;
    final lastResponsive = DateTime.tryParse(
      snapshot['heartbeat']?.trim() ?? '',
    )?.toUtc().toIso8601String();
    final generationEvents = events
        .where((e) => (e['event'] as String? ?? '').startsWith('generation-'))
        .toList();
    final latestOp = generationEvents.lastOrNull?['op'];
    final latest = generationEvents.where((e) => e['op'] == latestOp).toList();
    final recentProblems = recentDiagnosticFindings(events, snapshot);
    final temp = destination.parent.createTempSync('.plana-report-');
    final pending = File(p.join(temp.path, 'report.zip'));
    try {
      final zip = ZipFileEncoder()..create(pending.path);
      void addText(String name, String text) =>
          zip.addArchiveFile(ArchiveFile.string(name, text));
      try {
        final state = switch (exit) {
          'running' => '本次运行中 · 现场快照',
          'normal-exit' => '正常退出',
          'recording-paused' => '本次会话已关闭简要记录',
          _ => '上次未完整退出',
        };
        final hasNativeFault = runnerText.contains('native-crash code=');
        final evidence = system['status'] == 'matched' || hasNativeFault;
        // Re-check after the file picker, before publishing attachment metadata.
        final dumpStatus = _dumpStatus;
        final attachDump = includeDump && dumpStatus == 'available';
        if (attachDump) zip.addFileSync(_dump, 'private/process.dmp');
        final summary = {
          'session': id,
          'startedUtc': start.toIso8601String(),
          'pid': processId,
          'exit': exit,
          'capturedUtc': ?capturedUtc,
          'processExitUtc': ?exitedAt?.toIso8601String(),
          'processExitCode': ?exitCode,
          'exitObserverStatus': observerStatus,
          'exitObserverError': ?observerError,
          'briefHistoryAvailable': snapshot.containsKey('run'),
          'lastWindowState': lastWindow,
          'lastGeneration': latest,
          'recentDiagnosticFindings': recentProblems,
          'nativeFaultRecorded': hasNativeFault,
          'lastRunnerEvent': lastRunnerEvent,
          'lastDartEvent': ?lastDart,
          'lastAction': events.lastOrNull,
          'lastNavigation': lastNavigation,
          'lastRenderedTab': lastRendered,
          'lastResponsiveUtc': lastResponsive,
          'lastCompletedAction': completed,
          'windowsApplicationErrors': system,
          'dumpIncluded': attachDump,
          'dumpStatus': dumpStatus,
        };
        const pretty = JsonEncoder.withIndent('  ');
        addText('report.json', pretty.convert(summary));
        addText(
          'summary.txt',
          [
            state,
            '会话 $id',
            '开始时间 ${start.toIso8601String()}',
            if (!isCurrent &&
                (dumpStatus == 'invalid' ||
                    dumpStatus == 'unavailable' ||
                    (includeDump && !attachDump)))
              '崩溃转储不可用或不完整，已仅导出文本记录。',
            if (capturedUtc != null) '导出现场时间 $capturedUtc',
            runnerText.split('\n').first.trim(),
            '最后简要记录 ${jsonEncode(events.lastOrNull)}',
            if (lastDart != null)
              '最后 Dart 日志 ${lastDart['at']} ${lastDart['event']}（详见 details）',
            '最后原生记录 ${lastRunnerEvent ?? "无"}',
            if (exitCode != null)
              'Windows 进程退出 ${exitedAt!.toIso8601String()} · $exitCode'
            else if (observerStatus == 'start-failed')
              '退出监测进程启动失败，Windows 错误码 $observerError'
            else if (exit == 'incomplete')
              observerStatus == 'started'
                  ? '退出监测进程已启动，缺少本次进程退出码。'
                  : '该会话没有退出监测记录。',
            '最后完成的操作 ${jsonEncode(completed)}',
            if (lastNavigation != null) '最近导航阶段 ${jsonEncode(lastNavigation)}',
            if (lastRendered != null) '最近完成绘制的页面 ${lastRendered['tab']}',
            if (lastResponsive != null) '界面线程最近一次响应 $lastResponsive（每 15 秒采样）',
            if (lastWindow != null) '最后窗口状态 $lastWindow',
            if (latest.isNotEmpty) ...[
              '最近一次有记录的生图操作 #$latestOp',
              ...latest.map(_generationLine),
            ],
            if (recentProblems.isNotEmpty) ...[
              '最近的故障和恢复记录',
              ...recentProblems.map(jsonEncode),
            ],
            'Windows 应用错误、无响应与错误报告（1000 / 1002 / 1001） ${system['status']}',
            if (exit == 'incomplete')
              evidence ? '已找到该进程的异常记录，详见报告。' : '退出原因未知。',
            if (!snapshot.containsKey('identity')) '该会话尚无 Dart 启动指纹。',
          ].join('\r\n'),
        );
        if (runnerText.isNotEmpty) addText('runner.log', runnerText);
        if (window.isNotEmpty) addText('window.log', window);
        if (snapshot['identity'] case final identity?) {
          addText('identity.jsonl', identity);
        }
        if (snapshot['environment'] case final env?) {
          addText('environment.json', env);
        }
        addText('actions.jsonl', events.map(jsonEncode).join('\n'));
        for (final entry in snapshot.entries.where(
          (e) => e.key.startsWith('details/'),
        )) {
          addText(entry.key, entry.value);
        }
      } finally {
        zip.closeSync();
      }
      // Another launch may have expired this session while the ZIP was built.
      if (!isCurrent && !_regular(runner)) {
        throw const FileSystemException('Session expired');
      }
      pending.renameSync(destination.path);
    } finally {
      if (pending.existsSync()) pending.deleteSync();
      temp.deleteSync();
    }
  }

  static String _generationLine(Map<String, dynamic> e) {
    String present(Object? value) => value == true ? '有' : '无';
    final attempt = e['attempt'];
    final message = switch (e['event']) {
      'generation-start' =>
        e['source'] == 'assistant'
            ? 'AI 助手发起，关联助手操作 #${e['parentOp']}'
            : '创作页发起',
      'generation-input' || 'generation-preparing' =>
        '${e['event'] == 'generation-input' ? '输入快照' : '准备提交'} · ${e['model']}，'
            '参考图 ${e['references']} 张，启用 ${e['enabledReferences']} 张，图生图底图 ${present(e['img2imgImage'])}',
      'generation-route' =>
        '生图接入 ${e['endpoint']}，${e['streaming'] == true ? '流式预览' : '一次返回'}',
      'generation-request' =>
        '${e['transport']} 提交请求，参考图 ${e['references']} 张，'
            '图生图底图 ${present(e['img2img'])}，重绘蒙版 ${present(e['inpaint'])}',
      'generation-response' => '接口返回 HTTP ${e['http']}',
      'generation-retry' => switch (e['reason']) {
        'rate-limit' => '遇到限流，等待 ${e['delayMs']} ms 后重试',
        'stream-to-single' => '流式接口不可用，转用单图接口',
        'multipart-to-json' => '分片接口不可用，转用 JSON 提交',
        _ => '重试或回退 · ${e['reason']}',
      },
      'generation-received' => '收到 ${e['images']} 张，合计 ${e['bytes']} 字节',
      'generation-saving' =>
        '写入${e['target'] == 'temporary' ? '临时图库' : '标准图库'}',
      'generation-save-result' => '成功保存 ${e['saved']} / ${e['expected']} 张',
      'generation-storage-warning' =>
        e['reason'] == 'album-assignment'
            ? '图片已入库，归入指定相册失败'
            : '图片已入库，导出到作品文件夹失败',
      'generation-end' => '任务结束 · ${e['outcome']}',
      _ => jsonEncode(e),
    };
    return '+${e['ms']} ms${attempt == null ? '' : ' · 第 $attempt 次请求'}  $message';
  }
}
