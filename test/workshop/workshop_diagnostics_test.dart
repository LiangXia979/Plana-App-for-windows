import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/session_history.dart';
import 'package:plana_app/core/util/runtime_diagnostics.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';

void main() {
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
