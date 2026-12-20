import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:plana_app/core/platform/diagnostic_operation.dart';
import 'package:plana_app/core/platform/session_history.dart';
import 'package:plana_app/core/util/runtime_diagnostics.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';

void main() {
  test(
    'real worker propagates one dispatch ID and marks invalid model output',
    () async {
      final root = await Directory.systemTemp.createTemp('plana-model-trace-');
      const session = '134137287891234567-12345';
      SessionHistory.current = SessionHistory(root, session);
      final parents = <Object?>[];
      final api = IdeaWorkspace(
        worker: File('windows/workshop/worker.py').absolute,
        dataDirectory: Directory('${root.path}/workshop'),
        completeModel: (frame) async {
          parents.add(frame['parentRequest']);
          return 'private-malformed-answer';
        },
      );
      addTearDown(() async {
        await api.close();
        SessionHistory.current = null;
        await root.delete(recursive: true);
      });
      await api.request('ideas/builtin');
      await api.request('constellation/plan', body: {'noCast': true});
      final timer = Stopwatch()..start();
      while (timer.elapsed < const Duration(seconds: 15)) {
        final result = await api.request('constellation/state');
        if (result['phase'] != 'planning') {
          expect(result['phase'], 'error');
          expect(result['modelError'], isTrue);
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(parents.toSet().single, isA<int>());
      final log = File('${root.path}/$session.events').readAsStringSync();
      expect(log, isNot(contains('private-malformed-answer')));
      final events = const LineSplitter()
          .convert(log)
          .map((l) => jsonDecode(l) as Map);
      final plan = events.singleWhere(
        (e) =>
            e['event'] == 'diagnostic-end' && e['operation'] == 'workshopPlan',
      );
      expect(plan['outcome'], 'modelError');
      expect(
        events
            .where((e) => e['operation'] == 'workshopPlanner')
            .map((e) => e['parentOp'])
            .toSet(),
        {plan['op']},
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'link early model frames, stop, late replies, transport and worker exit',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'plana-workshop-trace-',
      );
      const session = '134137287891234567-12345';
      const secret = 'private-model-canary';
      final detail = RuntimeDiagnostics.open(root, shareable: true)!;
      RuntimeDiagnostics.current = detail;
      SessionHistory.current = SessionHistory(root, session);
      final fixture = File('${root.path}/worker.py');
      // Emit the model callback before the start acknowledgement. Hold the
      // first one past stop and the next start, then ignore its stale result.
      await fixture.writeAsString(r'''
import json, sys
job = 0
phase = 'idle'
def send(value):
    print(json.dumps(value), flush=True)
for line in sys.stdin:
    req = json.loads(line)
    if 'modelResponse' in req:
        if req['modelResponse'] == job:
            phase = 'error' if 'error' in req or job == 5 else 'ready'
        continue
    path = req['path']
    if path == 'constellation/plan':
        job += 1
        phase = 'planning'
        if job < 6:
            send(dict(modelRequest=job, parentRequest=req['id'], stage='planner'))
    elif path == 'constellation/stop-plan':
        phase = 'idle'
    elif job == 6:
        sys.exit(1)
    send(dict(id=req['id'], value=dict(phase=phase, modelError=job==5, cancelled=path.endswith('stop-plan'))))
''');
      final old = Completer<String>();
      final next = Completer<String>();
      final api = IdeaWorkspace(
        worker: fixture,
        completeModel: (frame) async {
          final job = frame['modelRequest'];
          if (job == 4) throw StateError(secret);
          final transport = DiagnosticOperation(DiagnosticKind.assistantCustom);
          try {
            return await transport
                .trackStream<String>(
                  () => switch (job) {
                    1 => Stream.fromFuture(old.future),
                    2 => Stream.fromFuture(next.future),
                    3 => Stream.error(ClientException(secret)),
                    _ => Stream.value(secret),
                  },
                )
                .last;
          } on ClientException {
            throw StateError(
              secret,
            ); // Simulate a translated provider exception.
          }
        },
      );
      addTearDown(() async {
        await api.close();
        SessionHistory.current = null;
        detail.dispose();
        await root.delete(recursive: true);
      });
      Future<void> start() async {
        await api.request('constellation/plan', body: {'noCast': true});
      }

      Future<void> finish() async {
        for (var i = 0; i < 100; i++) {
          final state = await api.request('constellation/state');
          if (state['phase'] != 'planning') return;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        fail('fixture never completed');
      }

      await start();
      await api.request('constellation/stop-plan', body: {});
      await start();
      old.completeError(ClientException(secret));
      next.complete(secret);
      await finish();
      for (var i = 3; i <= 5; i++) {
        await start();
        await finish();
      }
      await start();
      await expectLater(api.request('constellation/state'), throwsStateError);
      final journal = File('${root.path}/$session.events');
      for (final file in [journal, detail.file]) {
        expect(file.readAsStringSync(), isNot(contains(secret)));
      }
      final ends = journal
          .readAsLinesSync()
          .map((line) => jsonDecode(line) as Map)
          .where((e) => e['event'] == 'diagnostic-end')
          .toList();
      List<Map> byKind(String kind) =>
          ends.where((e) => e['operation'] == kind).toList();
      final plans = byKind('workshopPlan');
      expect(plans.map((e) => e['outcome']), [
        'cancelled',
        'ok',
        'interrupted',
        'modelError',
        'modelError',
        'workerExit',
      ]);
      final children = byKind('workshopPlanner');
      final transport = byKind('assistantCustom');
      expect(
        children.map((e) => e['parentOp']),
        plans.take(5).map((e) => e['op']),
      );
      expect(transport[2]['parentOp'], children[2]['op']);
      expect(transport.map((e) => e['outcome']), [
        'cancelled',
        'ok',
        'interrupted',
        'ok',
      ]);
      expect(ends.where((e) => e['userStopped'] == true), hasLength(3));
    },
    skip: !Platform.isWindows,
  );

  test(
    'workshop logs results once, with no user text or polling traffic',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'plana-workshop-diag-',
      );
      const id = '134137287891234567-12345';
      const marker = 'private-workshop-canary';
      final detail = RuntimeDiagnostics.open(root, shareable: true)!;
      RuntimeDiagnostics.current = detail;
      SessionHistory.current = SessionHistory(root, id);
      final journal = File('${root.path}/$id.events');
      final fixture = File('${root.path}/$marker.py');
      // A star request returns before drawing completes. The second response
      // below represents the actual worker outcome, including a private error.
      await fixture.writeAsString(r'''
import json,sys
phase = 'ready'
for line in sys.stdin:
    req = json.loads(line)
    path = req['path']
    response = {'id': req['id']}
    if path == 'manual/pin':
        response['error'] = req['body']['note']
    elif path in ('constellation/draw','constellation/write'):
        phase = 'error' if path.endswith('draw') else 'ready'
        response['value'] = {'phase':'drawing'}
    elif path == 'constellation/plan':
        phase = 'ready'
        response['value'] = {'phase':'planning'}
    elif path == 'constellation/stop-plan':
        response['value'] = {'phase':'ready','stopping':False,'cancelled':True}
    else:
        response['value'] = {'phase':phase,'message':'private-workshop-canary'}
    print(json.dumps(response),flush=True)
''');
      final api = IdeaWorkspace(
        worker: fixture,
        readWriterPreset: (_) async => {'text': marker},
        readStyles: () async => [],
      );
      addTearDown(() async {
        await api.close();
        SessionHistory.current = null;
        detail.dispose();
        await root.delete(recursive: true);
      });
      final body = <String, dynamic>{
        'note': marker,
        'id': marker,
        'brief': marker,
        'cast': [marker],
      };
      await api.request('manual/deal', body: body);
      await expectLater(
        api.request('manual/pin', body: body),
        throwsStateError,
      );
      await api.request('constellation/draw', body: body);
      expect(journal.readAsStringSync(), isNot(contains('remoteError')));
      await api.request('constellation/state');
      final before = journal.lengthSync();
      await api.request('constellation/state');
      expect(journal.lengthSync(), before);
      await api.request('constellation/plan', body: body);
      await api.request('constellation/stop-plan', body: {});
      expect(journal.readAsStringSync(), contains('cancelled'));
      await api.request('constellation/state');
      await api.request('constellation/write', body: body);
      await api.request('constellation/state');
      final ends = journal
          .readAsLinesSync()
          .map((l) => jsonDecode(l) as IdeaRow)
          .where((e) => e['event'] == 'diagnostic-end')
          .map((e) => (e['operation'], e['outcome']));
      expect(ends, [
        ('workshopStart', 'ok'),
        ('workshopManual', 'ok'),
        ('workshopManual', 'failed'),
        ('workshopDraw', 'remoteError'),
        ('workshopPlan', 'cancelled'),
        ('workshopWrite', 'ok'),
      ]);
      for (final file in [journal, detail.file]) {
        final log = file.readAsStringSync();
        expect(log, isNot(contains(marker)));
        expect(log, contains('workshopWrite'));
        expect(log, contains('remoteError'));
      }
    },
    skip: !Platform.isWindows,
  );
}
