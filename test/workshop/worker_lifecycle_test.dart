import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';
import 'package:plana_app/features/workshop/workshop_sources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final restartFirst in [false, true]) {
    test(
      'a worker exit aborts a pending role read (restarted first: $restartFirst)',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'plana-worker-test-',
        );
        addTearDown(() => root.delete(recursive: true));
        final worker = File('${root.path}/worker.py');
        await worker.writeAsString('''
import json, sys
for line in sys.stdin:
    frame = json.loads(line)
    if frame['path'] == 'probe/exit':
        sys.exit(0)
    print(json.dumps({'id': frame['id'], 'value': 'ok'}), flush=True)
''');
        final reading = Completer<void>();
        final release = Completer<void>();
        final api = IdeaWorkspace(
          worker: worker,
          readLibraries: (_) async {
            reading.complete();
            await release.future;
            return WorkshopRoster(
              [
                {'id': 'probe', 'name': 'test'},
              ],
              {},
              [],
            );
          },
        );
        addTearDown(api.close);
        const limit = Duration(seconds: 5);
        expect(await api.request('probe/ok').timeout(limit), 'ok');
        final draw = api.request('manual/deal', body: {'useOC': true});
        await reading.future.timeout(limit);
        // An outstanding request can only fail here after the exit was seen.
        await expectLater(
          api.request('probe/exit').timeout(limit),
          throwsA(isA<StateError>()),
        );
        if (restartFirst) {
          expect(await api.request('probe/ok').timeout(limit), 'ok');
        }
        final failure = expectLater(
          draw.timeout(limit),
          throwsA(isA<StateError>()),
        );
        release.complete();
        await failure;
        expect(await api.request('probe/ok').timeout(limit), 'ok');
      },
      skip: !Platform.isWindows,
    );
  }
}
