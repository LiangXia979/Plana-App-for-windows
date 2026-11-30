import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/net/agent_stream.dart';
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/net/network_proxy.dart';
import 'package:plana_app/core/platform/diagnostic_operation.dart';
import 'package:plana_app/core/platform/session_history.dart';
import 'package:plana_app/core/platform/windows_incident_report.dart';
import 'package:plana_app/core/store/blob_store.dart';
import 'package:plana_app/core/util/runtime_diagnostics.dart';
import 'package:plana_app/features/generate/workspace_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  const id = '134137287891234567-12345';
  setUp(() {
    root = Directory.systemTemp.createTempSync('plana-diag-paths-');
    final history = Directory('${root.path}/recent-sessions')..createSync();
    SessionHistory.current = SessionHistory(history, id);
  });
  tearDown(() {
    SessionHistory.current = null;
    root.deleteSync(recursive: true);
  });

  test(
    'ordinary report identifies CONNECT 407, early SSE EOF and restored backup',
    () async {
      const secret = 'private-canary-123';
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final backend = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      addTearDown(() => backend.close(force: true));
      proxy.listen((request) async {
        request.response.statusCode = HttpStatus.proxyAuthenticationRequired;
        await request.response.close();
      });
      backend.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.write(
          'event: tool_result\ndata: {"summary":"$secret"}\n\n',
        );
        await request.response.close();
      });
      await testNetworkProxy(
        NetworkProxySettings(
          enabled: true,
          address: 'http://127.0.0.1:${proxy.port}',
        ),
        target: Uri.parse('https://example.invalid/$secret'),
      );
      await HttpOverrides.runWithHttpOverrides(() async {
        await expectLater(
          streamAgentPrompt(
            baseUrl: 'http://127.0.0.1:${backend.port}',
            sessionId: secret,
            userRequest: secret,
          ).drain<void>(),
          throwsA(isA<BackendException>()),
        );
      }, NetworkProxyOverrides(const NetworkProxySettings(enabled: true)));
      final work = Directory('${root.path}/workspace')..createSync();
      File('${work.path}/state.json').writeAsStringSync('bad $secret');
      File('${work.path}/state.json.pre-v3.bak').writeAsStringSync(
        jsonEncode({
          'v': 3,
          'state': {'prompt': secret},
        }),
      );
      final store = WorkspaceStore(BlobStore(root), root);
      await store.load();
      expect(store.initial, isNotNull);
      File('${root.path}/recent-sessions/$id.run').writeAsStringSync('fixture');
      final target = File('${root.path}/report.zip');
      await WindowsIncidentReport(
        Directory('${root.path}/logs'),
        id,
        isCurrent: true,
      ).export(target, includeDump: false);
      final zip = ZipDecoder().decodeBytes(
        target.readAsBytesSync(),
        verify: true,
      );
      final actions = const LineSplitter()
          .convert(utf8.decode(zip.findFile('actions.jsonl')!.content))
          .map((line) => jsonDecode(line) as Map)
          .toList();
      List<Map> forKind(String kind) =>
          actions.where((e) => e['operation'] == kind).toList();
      expect(forKind('proxyProbe').last, containsPair('http', 407));
      expect(forKind('proxyProbe').last, containsPair('outcome', 'proxyAuth'));
      final stream = forKind('assistantLegacy');
      expect(stream.map((e) => e['event']), [
        'diagnostic-start',
        'diagnostic-headers',
        'diagnostic-first-event',
        'diagnostic-end',
      ]);
      expect(stream.last, containsPair('route', 'localBypass'));
      expect(stream.last, containsPair('outcome', 'interrupted'));
      expect(stream.map((e) => e['op']).toSet(), hasLength(1));
      final recovery = forKind('workspaceRead');
      expect(recovery.first, containsPair('phase', 'primary'));
      expect(recovery.last, containsPair('outcome', 'backupRestored'));
      expect(recovery.map((e) => e['op']).toSet(), hasLength(1));
      final report = jsonDecode(
        utf8.decode(zip.findFile('report.json')!.content),
      );
      expect(report['recentDiagnosticFindings'], hasLength(4));
      for (final file in zip.files) {
        final text = utf8.decode(file.content);
        for (final forbidden in [
          secret,
          root.path,
          '127.0.0.1',
          'example.invalid',
        ]) {
          expect(text, isNot(contains(forbidden)), reason: file.name);
        }
      }
    },
  );

  test(
    'codes omit OS messages and paths and an unsubscribed stream ends once',
    () async {
      final fileError = FileSystemException(
        'private',
        'C:/private',
        const OSError('private', 5),
      );
      expect(
        RuntimeDiagnostics.safeError(fileError, StackTrace.empty),
        'FileSystemException\nosCode=5',
      );
      expect(
        RuntimeDiagnostics.safeError(
          BackendException('private', status: 403),
          StackTrace.empty,
        ),
        'BackendException\nhttp=403',
      );
      final diagnostic = DiagnosticOperation(DiagnosticKind.assistantCustom);
      final source = StreamController<int>();
      final first = diagnostic.trackStream(() => source.stream).first;
      source.add(1);
      expect(await first, 1);
      await source.close();
      final rows = File(
        '${root.path}/recent-sessions/$id.events',
      ).readAsLinesSync().map(jsonDecode).toList();
      expect(
        rows.where((e) => e['event'] == 'diagnostic-end').single['outcome'],
        'cancelled',
      );
    },
  );
}
