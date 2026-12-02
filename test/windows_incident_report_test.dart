import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/session_history.dart';
import 'package:plana_app/core/platform/generation_trace.dart';
import 'package:plana_app/core/platform/windows_incident_report.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, sessions, logs;
  const id = '134371441230000000-417';
  late SessionHistory history;
  late WindowsIncidentReport report;
  setUp(() {
    root = Directory.systemTemp.createTempSync('plana-report-test-');
    sessions = Directory('${root.path}/recent-sessions')..createSync();
    logs = Directory('${root.path}/logs')..createSync();
    history = SessionHistory(sessions, id, maxBytes: 500);
    SessionHistory.current = history;
    report = WindowsIncidentReport(logs, id);
    File(
      '${sessions.path}/$id.run',
    ).writeAsStringSync('session=$id version=fixture\n');
  });
  tearDown(() {
    SessionHistory.current = null;
    root.deleteSync(recursive: true);
  });

  final fixture = File(
    'build/clipboard-native/Release/diagnostics_test.exe',
  ).absolute;
  test(
    'native observer exports the OS exit code even without runner-exit',
    () async {
      final profile = Directory('${root.path}/observer')..createSync();
      final child = await Process.run(fixture.path, [
        'observed-exit',
        profile.path,
      ]);
      expect(child.exitCode, 73);
      final session = (child.stdout as String).trim();
      expect(SessionHistory.validId.hasMatch(session), isTrue);
      final record = File('${profile.path}/recent-sessions/$session.exit');
      final deadline = Stopwatch()..start();
      while ((!record.existsSync() || record.lengthSync() == 0) &&
          deadline.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      final report = WindowsIncidentReport(
        Directory('${profile.path}/logs'),
        session,
      );
      final zip = File('${root.path}/observed.zip');
      await report.export(zip, includeDump: false);
      final archive = ZipDecoder().decodeBytes(
        zip.readAsBytesSync(),
        verify: true,
      );
      final summary = jsonDecode(
        utf8.decode(archive.findFile('report.json')!.content),
      );
      expect(summary['exit'], 'incomplete');
      expect(summary['processExitCode'], '0x00000049');
      expect(summary['exitObserverStatus'], 'exit-recorded');
      expect(DateTime.parse(summary['processExitUtc']).isUtc, isTrue);
    },
    skip: !Platform.isWindows || !fixture.existsSync(),
  );

  test(
    'exports a running native journal while its Windows writer keeps the file open',
    () async {
      final profile = Directory('${root.path}/live-native')..createSync();
      final child = await Process.start(fixture.path, [
        'live-window',
        profile.path,
      ]);
      try {
        final liveId = await child.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 10));
        final live = WindowsIncidentReport(
          Directory('${profile.path}/logs'),
          liveId,
          isCurrent: true,
        );
        final file = File('${root.path}/open-handle.zip');
        await live.export(file, includeDump: false);
        final zip = ZipDecoder().decodeBytes(
          file.readAsBytesSync(),
          verify: true,
        );
        expect(
          utf8.decode(zip.findFile('runner.log')!.content),
          contains('first-frame'),
        );
        expect(
          utf8.decode(zip.findFile('window.log')!.content),
          contains('visible=1 minimized=0 active=1'),
        );
        expect(
          jsonDecode(utf8.decode(zip.findFile('report.json')!.content))['exit'],
          'running',
        );
      } finally {
        await child.stdin.close();
        expect(await child.exitCode.timeout(const Duration(seconds: 10)), 0);
      }
    },
    skip: !Platform.isWindows || !fixture.existsSync(),
  );
  test(
    'force-stop a Windows process, reopen and export its real runner journal',
    () async {
      final profile = Directory('${root.path}/child')..createSync();
      final killed = await Process.run(fixture.path, [
        'hard-exit',
        profile.path,
      ]);
      expect(killed.exitCode, 73);
      final journal = Directory('${profile.path}/recent-sessions')
          .listSync()
          .whereType<File>()
          .singleWhere((f) => f.path.endsWith('.run'));
      final prior = journal.uri.pathSegments.last.split('.').first;
      final reopened = await Process.run(fixture.path, [
        'read-previous',
        profile.path,
      ]);
      expect(reopened.exitCode, 0);
      final actual = WindowsIncidentReport(
        Directory('${profile.path}/logs'),
        prior,
      );
      final target = File('${root.path}/forced-exit.zip');
      await actual.export(target, includeDump: false);
      final zip = ZipDecoder().decodeBytes(
        target.readAsBytesSync(),
        verify: true,
      );
      final summary = jsonDecode(
        utf8.decode(zip.findFile('report.json')!.content),
      );
      expect(summary['exit'], 'incomplete');
      expect(summary['lastRunnerEvent'], contains('first-frame'));
      expect(summary['exitObserverStatus'], 'no-record');
      expect(summary['nativeFaultRecorded'], false);
      final windows = const LineSplitter().convert(
        utf8.decode(zip.findFile('window.log')!.content),
      );
      expect(windows, hasLength(4));
      expect(windows.last, contains('visible=1 minimized=0 active=1'));
      expect(summary['lastWindowState'], windows.last);
      expect(summary['dumpIncluded'], false);
      expect(
        utf8.decode(zip.findFile('runner.log')!.content),
        contains('loaded=runner peTimestamp='),
      );
    },
    skip: !Platform.isWindows || !fixture.existsSync(),
  );

  test(
    'detailed recording attaches only the previous native crash dump on request',
    () async {
      final profile = Directory('${root.path}/native-fault')..createSync();
      expect(
        (await Process.run(fixture.path, ['enable', profile.path])).exitCode,
        0,
      );
      final fault = await Process.run(fixture.path, ['crash', profile.path]);
      expect(fault.exitCode.toUnsigned(32), 0xE000504C);
      final journals = Directory(
        '${profile.path}/recent-sessions',
      ).listSync().whereType<File>();
      final native = journals.singleWhere(
        (f) =>
            f.path.endsWith('.run') &&
            f.readAsStringSync().contains('native-crash code='),
      );
      final crashed = WindowsIncidentReport(
        Directory('${profile.path}/logs'),
        native.uri.pathSegments.last.split('.').first,
      );
      expect(crashed.hasDump, isTrue);
      final target = File('${root.path}/native-fault.zip');
      await crashed.export(target, includeDump: false);
      Archive read() =>
          ZipDecoder().decodeBytes(target.readAsBytesSync(), verify: true);
      expect(read().findFile('private/process.dmp'), isNull);
      expect(
        utf8.decode(read().findFile('details/native.log')!.content),
        contains('0xE000504C'),
      );
      await crashed.export(target, includeDump: true);
      expect(
        String.fromCharCodes(
          read().findFile('private/process.dmp')!.content.take(4),
        ),
        'MDMP',
      );
    },
    skip: !Platform.isWindows || !fixture.existsSync(),
  );

  test(
    'interleaved assistant and creation jobs keep distinct operations across awaits',
    () async {
      history = SessionHistory(sessions, id);
      SessionHistory.current = history;
      final first = Completer<void>();
      final second = Completer<void>();
      Future<AppLifecycleState> run(
        Completer<void> pending,
        String transport,
      ) => GenerationTrace.run(() async {
        final trace = GenerationTrace.current!;
        trace.request(
          transport,
          references: [],
          img2img: false,
          inpaint: false,
        );
        await pending.future;
        GenerationTrace.current!.response(transport == 'chat' ? 400 : 200);
        return AppLifecycleState.resumed;
      });
      final assisted = GenerationTrace.fromAssistant(
        54,
        () => run(first, 'chat'),
      );
      final manual = run(second, 'nai-single');
      second.complete();
      await manual;
      first.complete();
      await assisted;
      final rows = File(
        '${sessions.path}/$id.events',
      ).readAsLinesSync().map((s) => jsonDecode(s) as Map).toList();
      final starts = rows
          .where((r) => r['event'] == 'generation-start')
          .toList();
      expect(starts.map((s) => s['source']), ['assistant', 'creation']);
      expect(starts.map((s) => s['parentOp']), [54, null]);
      final ids = starts.map((s) => s['op']).toList();
      expect(ids.toSet(), hasLength(2));
      expect(
        rows
            .where((r) => r['event'] == 'generation-response')
            .map((r) => (r['op'], r['http'])),
        [(ids.last, 200), (ids.first, 400)],
      );
    },
  );

  testWidgets('only the requested tab actually built in a frame completes', (
    tester,
  ) async {
    history = SessionHistory.current = SessionHistory(sessions, id);
    await tester.pumpWidget(
      Builder(
        builder: (_) {
          history.observeBuiltTab('create');
          return const SizedBox();
        },
      ),
    );
    history.pointerTab('create', 'gallery');
    history.requestTab('gallery', from: 'create');
    history.observeBuiltTab('gallery');
    history.requestTab('create');
    await tester.pumpWidget(
      Builder(
        builder: (_) {
          history.observeBuiltTab('create');
          return const SizedBox();
        },
      ),
    );
    final file = File('${sessions.path}/$id.events');
    final events = file
        .readAsLinesSync()
        .map((e) => jsonDecode(e) as Map)
        .toList();
    expect(events.map((e) => e['event']), [
      'tab-initial',
      'tab-build',
      'tab-frame',
      'tab-pointer',
      'tab-request',
      'tab-build',
      'tab-superseded',
      'tab-request',
      'tab-build',
      'tab-frame',
    ]);
    expect(
      events.where((e) => e['event'] == 'tab-frame').map((e) => e['tab']),
      ['create', 'create'],
    );
    expect(
      events.last['op'],
      events.where((e) => e['event'] == 'tab-request').last['op'],
    );
  });

  test(
    'live export freezes actions, never adds dumps and an older report keeps its own environment',
    () async {
      final live = WindowsIncidentReport(logs, id, isCurrent: true);
      final target = File('${root.path}/live.zip');
      final archived = File('${root.path}/archived.zip');
      history.recordEnvironment({'proxyEnabled': false});
      history.milestone('before-export');
      await history.recordHeartbeat();
      final pending = live.export(
        target,
        includeDump: true,
        currentEnvironment: {'proxyEnabled': true},
      );
      history.milestone('after-export');
      await pending;
      Archive open(File f) =>
          ZipDecoder().decodeBytes(f.readAsBytesSync(), verify: true);
      String content(Archive z, String name) =>
          utf8.decode(z.findFile(name)!.content);
      final zip = open(target);
      final info = jsonDecode(content(zip, 'report.json'));
      expect(info['exit'], 'running');
      expect(info['windowsApplicationErrors']['status'], 'live-session');
      expect(DateTime.tryParse(info['lastResponsiveUtc']), isNotNull);
      expect(info['capturedUtc'], isNotNull);
      expect(info['dumpIncluded'], false);
      expect(zip.findFile('private/process.dmp'), isNull);
      expect(content(zip, 'actions.jsonl'), contains('before-export'));
      expect(content(zip, 'actions.jsonl'), isNot(contains('after-export')));
      expect(
        jsonDecode(content(zip, 'environment.json'))['proxyEnabled'],
        true,
      );
      report.writeArchive(archived, {'status': 'no-match'}, includeDump: false);
      expect(
        jsonDecode(content(open(archived), 'environment.json'))['proxyEnabled'],
        false,
      );
      File('${sessions.path}/$id.run').deleteSync();
      File('${sessions.path}/$id.environment').deleteSync();
      await live.export(
        target,
        includeDump: true,
        currentEnvironment: {'briefHistory': false},
      );
      expect(
        jsonDecode(
          content(open(target), 'report.json'),
        )['briefHistoryAvailable'],
        false,
      );
      expect(
        jsonDecode(content(open(target), 'environment.json'))['briefHistory'],
        false,
      );
    },
  );

  test(
    'thresholds, aggregated thumbnail counts and owner changes keep the brief journal bounded',
    () async {
      history = SessionHistory(sessions, id);
      SessionHistory.current = history;
      for (final op in GalleryTiming.values) {
        history.finishTiming(
          op,
          Duration(milliseconds: op.thresholdMs - 1),
          99,
        );
        history.finishTiming(op, Duration(milliseconds: op.thresholdMs), 3);
      }
      history.beginThumbnail();
      history.beginThumbnail();
      await Future<void>.delayed(
        Duration(milliseconds: GalleryTiming.thumbnailBatch.thresholdMs + 10),
      );
      history.endThumbnail(failed: false);
      history.endThumbnail(failed: true);
      final file = File('${sessions.path}/$id.events');
      final events = file
          .readAsLinesSync()
          .map((s) => jsonDecode(s) as Map)
          .toList();
      expect(events.map((e) => e['count']), [3, 3, 3, 3, 2]);
      expect(events.last['outcome'], 'failed');
      await GenerationTrace.run(() async {
        GenerationTrace.current!.mark('input', {'references': 0});
        SessionHistory.current = null;
        GenerationTrace.current!.mark('unwanted');
        return AppLifecycleState.resumed;
      });
      expect(file.readAsStringSync(), isNot(contains('generation-unwanted')));
      expect(file.readAsStringSync(), isNot(contains('generation-end')));
    },
  );

  test(
    'a report keeps the last complete Dart event distinct from an observed exit',
    () {
      File('${sessions.path}/$id.events').writeAsStringSync(
        jsonEncode({
          'at': '2026-12-02T15:32:42.289365Z',
          'event': 'boot-stores-ready',
        }),
      );
      final dartLog = '${logs.path}/dart-10-417-0-s$id.log';
      File(dartLog).writeAsStringSync('{partial');
      File('$dartLog.1').writeAsStringSync(
        jsonEncode({
          'at': '2026-12-02T15:32:43.265882Z',
          'event': 'external-oc',
          'detail': 'free-form-canary',
        }),
      );
      File('${logs.path}/dart-9-417-0-s$id.log').writeAsStringSync(
        jsonEncode({
          'at': '2026-12-02T15:32:41.950728Z',
          'event': 'session-start',
        }),
      );
      final journal = File('${sessions.path}/$id.run');
      journal.writeAsStringSync(
        '2026-12-02T15:32:41.250Z exit-observer-start-failed error=5\r\n',
        mode: FileMode.append,
      );
      final target = File('${root.path}/report.zip');
      Archive read() {
        report.writeArchive(target, {'status': 'no-match'}, includeDump: false);
        return ZipDecoder().decodeBytes(target.readAsBytesSync(), verify: true);
      }

      String content(Archive z, String name) =>
          utf8.decode(z.findFile(name)!.content);
      var zip = read();
      final structured = content(zip, 'report.json');
      final info = jsonDecode(structured);
      expect(info['lastAction']['event'], 'boot-stores-ready');
      expect(info['lastDartEvent'], {
        'at': '2026-12-02T15:32:43.265882Z',
        'event': 'external-oc',
      });
      expect(info['exitObserverStatus'], 'start-failed');
      expect(info['exitObserverError'], 5);
      expect(info.containsKey('processExitCode'), isFalse);
      expect(structured, isNot(contains('free-form-canary')));
      final summary = content(zip, 'summary.txt');
      expect(summary, contains('external-oc'));
      expect(summary, contains('Windows 错误码 5'));
      expect(summary, contains('退出原因未知'));
      expect(summary, isNot(contains('free-form-canary')));
      journal.writeAsStringSync(
        '2026-12-02T15:32:41.750Z exit-observer-started error=0\r\n',
        mode: FileMode.append,
      );
      zip = read();
      final retried = jsonDecode(content(zip, 'report.json'));
      expect(retried['exitObserverStatus'], 'started');
      expect(retried.containsKey('exitObserverError'), isFalse);
      expect(content(zip, 'summary.txt'), contains('缺少本次进程退出码'));
    },
  );

  test(
    'rotated actions, previous binary identity and matching detailed logs form one private-by-default ZIP',
    () async {
      history.requestTab('create');
      final first =
          jsonDecode(
                File('${sessions.path}/$id.events').readAsLinesSync().last,
              )['op']
              as int;
      history = SessionHistory(sessions, id, maxBytes: 500);
      SessionHistory.current = history;
      for (var i = 1; i < 35; i++) {
        history.requestTab('gallery');
      }
      final runner = File('${root.path}/fixture.exe')
        ..writeAsStringSync('fixture binary');
      await history.identify(runner.path);
      File(
        '${root.path}/logs/dart-123-417-0-s$id.log',
      ).writeAsStringSync('matching');
      File(
        '${root.path}/logs/dart-123-417-0-s134371441240000000-417.log',
      ).writeAsStringSync('foreign-canary');
      File(
        '${sessions.path}/$id.events',
      ).writeAsStringSync('{partial', mode: FileMode.append);
      final start = report.start.toIso8601String();
      final day = start.substring(0, 10).replaceAll('-', '');
      final time = start.substring(11, 19).replaceAll(':', '');
      final stem = 'native-$day-$time-${start.substring(20, 23)}-417';
      Directory('${root.path}/diagnostics').createSync();
      File(
        '${root.path}/diagnostics/$stem.dmp',
      ).writeAsStringSync('private-memory-canary');
      final target = File('${root.path}/report.zip')..writeAsStringSync('old');
      report.writeArchive(target, {'status': 'no-match'}, includeDump: false);
      Archive read() =>
          ZipDecoder().decodeBytes(target.readAsBytesSync(), verify: true);
      var zip = read();
      expect(zip.findFile('private/process.dmp'), isNull);
      expect(
        zip.files.any((f) => utf8.decode(f.content).contains('foreign-canary')),
        isFalse,
      );
      expect(
        utf8.decode(zip.findFile('actions.jsonl')!.content),
        contains('gallery'),
      );
      expect(
        utf8.decode(zip.findFile('identity.jsonl')!.content),
        contains(RegExp(r'[0-9a-f]{64}')),
      );
      final summary = jsonDecode(
        utf8.decode(zip.findFile('report.json')!.content),
      );
      expect(summary['exit'], 'incomplete');
      expect(summary['lastAction']['op'], first + 34);
      File('${sessions.path}/$id.end').writeAsStringSync('normal-exit');
      await report.export(target, includeDump: true);
      zip = read();
      expect(
        utf8.decode(zip.findFile('private/process.dmp')!.content),
        'private-memory-canary',
      );
      expect(
        utf8.decode(zip.findFile('report.json')!.content),
        contains('normal-exit'),
      );
    },
  );

  test(
    'Windows errors require the matching process creation time as well as PID and executable',
    () {
      String event(int tick, int pid, String name) =>
          '''
<Event xmlns="http://schemas.microsoft.com/win/2004/08/events/event">
<System><Provider Name="Application Error"/><EventID>1000</EventID><TimeCreated SystemTime="2026-11-28T00:00:00Z"/></System><EventData>
<Data Name="AppName">$name</Data><Data Name="ProcessId">0x${pid.toRadixString(16)}</Data>
<Data Name="ProcessCreationTime">0x${tick.toRadixString(16)}</Data>
<Data Name="AppPath">C:/private-canary/name</Data><Data Name="ModuleName">flutter_windows.dll</Data>
<Data Name="ExceptionCode">c0000005</Data><Data Name="FaultingOffset">00003a9fa</Data></EventData></Event>''';
      const exe = 'plana_app_for_windows.exe';
      final result = WindowsIncidentReport.matchWindowsEvents(
        '<Events>${event(22, 417, exe)}${event(21, 417, exe)}${event(22, 418, exe)}${event(22, 417, 'other.exe')}</Events>',
        22,
        417,
      );
      expect((result['events'] as List).single['offset'], '00003a9fa');
      expect(jsonEncode(result), isNot(contains('private-canary')));
    },
  );

  test(
    'hangs match the launching process and WER joins only by verified report id',
    () {
      const id = '12345678-1234-1234-1234-123456789abc';
      String event(int number, String provider, String data) =>
          '<Event><System><Provider Name="$provider"/><EventID>$number</EventID></System><EventData>$data</EventData></Event>';
      String field(String key, String value) =>
          '<Data Name="$key">$value</Data>';
      const exe = 'plana_app_for_windows.exe';
      final name = field('AppName', exe);
      final wer = event(
        1001,
        'Windows Error Reporting',
        field('P1', exe) +
            field('ReportId', id) +
            field('P8', 'private-canary'),
      );
      final hang = event(
        1002,
        'Application Hang',
        name +
            field('ProcessId', '1a1') +
            field('StartTime', '16') +
            field('ReportId', '{$id}'),
      );
      final other = event(
        1002,
        'Application Hang',
        name +
            field('ProcessId', '417') +
            field('StartTime', '17') +
            field('ReportId', id),
      );
      final result = WindowsIncidentReport.matchWindowsEvents(
        '<Events>$wer$other$hang</Events>',
        22,
        417,
      );
      expect((result['events'] as List).map((e) => e['eventId']), [1002, 1001]);
      expect(jsonEncode(result), isNot(contains('private-canary')));
      expect(
        WindowsIncidentReport.matchWindowsEvents(
          '<Events>$wer$other</Events>',
          22,
          417,
        )['status'],
        'no-match',
      );
    },
  );
}
