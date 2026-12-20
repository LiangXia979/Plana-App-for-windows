import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/platform/diagnostic_operation.dart';
import 'workshop_sources.dart';

const designRuleId = 'plana-character-design';

typedef IdeaRow = Map<String, dynamic>;
List<IdeaRow> ideaRows(dynamic value) => (value as List).cast<IdeaRow>();

String workshopUserMessage(IdeaRow frame) => jsonEncode(frame['input']);

class IdeaWorkspace {
  IdeaWorkspace({
    File? worker,
    this.dataDirectory,
    this.completeModel,
    this.readOcEntries,
    this.readLibraries,
    this.watchLibraries,
    this.readStyles,
    this.readModels,
    this.readWriterPreset,
    this.native,
  }) : worker = worker ?? installedWorker;

  static final _tools = Directory(
    '${File(Platform.resolvedExecutable).parent.path}/tools',
  );
  static File get installedWorker => File('${_tools.path}/idea/worker.py');
  final File worker;
  final Directory? dataDirectory;
  final Future<String?> Function(IdeaRow)? completeModel;
  final FutureOr<List<IdeaRow>> Function()? readOcEntries;
  final Future<WorkshopRoster> Function(WorkshopSources)? readLibraries;
  final Stream<WorkshopRoster> Function(WorkshopSources)? watchLibraries;
  WorkshopSources _starSources = const WorkshopSources();
  WorkshopSources _manualSources = const WorkshopSources();

  // Each picker owns its draft. An old star session must not inherit
  // the last manual draw's sources while the dialog is open.
  Future<IdeaRow> roleChoices(IdeaRow settings) async {
    final data = await request(
      'ideas/ocs',
      query: {'roleSources': jsonEncode(settings['roleSources'] ?? const {})},
    );
    return data as IdeaRow;
  }

  final Future<List<IdeaRow>> Function()? readStyles, readModels;
  final Future<IdeaRow> Function(String writer)? readWriterPreset;
  final Future<IdeaRow> Function(IdeaRow)? native;
  String? importFrom;
  // A new manual tab must read the state after the previous tab's last edits.
  Future<bool>? manualSave;
  final _pending = <int, Completer<dynamic>>{};
  Process? _process;
  Future<void>? _starting;
  int _nextId = 0;
  // A fast model request can arrive before the worker's start acknowledgement.
  // Keep only live constellation dispatches, keyed by the private pipe ID.
  final _tasks = <int, DiagnosticOperation>{};
  int? _activeTask;
  bool _stopping = false;

  // A worker acknowledgement only starts a star task. Finish its operation
  // when the worker reports a terminal phase, without logging poll traffic.
  void _finishTask(DiagnosticOutcome outcome) {
    _tasks.remove(_activeTask)?.end(outcome, userStopped: _stopping);
    _activeTask = null;
    _stopping = false;
  }

  Future<void> connect() {
    if (_process != null) return Future.value();
    return _starting ??= _launch().whenComplete(() => _starting = null);
  }

  Future<void> _launch() async {
    final op = DiagnosticOperation(DiagnosticKind.workshopStart)
      ..start(DiagnosticPhase.prepare);
    try {
      await _start();
      op.end(DiagnosticOutcome.ok);
    } catch (error) {
      op.fail(error);
      rethrow;
    }
  }

  Future<void> _start() async {
    // Source-tree tests may supply a standalone worker. A packaged worker
    // always uses the private interpreter, even if another Python is on PATH.
    final tools = worker.absolute.parent.parent;
    final python = File('${tools.path}/python/pythonw.exe');
    final bundled =
        worker.path == installedWorker.path || await python.exists();
    final process = await Process.start(
      bundled ? python.path : 'pythonw.exe',
      [
        '-B',
        '-X',
        'utf8',
        '-u',
        worker.absolute.path,
        if (dataDirectory != null) ...['--data-dir', dataDirectory!.path],
      ],
      workingDirectory: worker.absolute.parent.path,
      environment: bundled ? const {'NODE_OPTIONS': '', 'NODE_PATH': ''} : null,
    );
    _process = process;
    process.stdin.encoding = utf8;
    final errors = StringBuffer();
    process.stderr.transform(utf8.decoder).listen(errors.write);
    process.stdin.done.ignore();
    void disconnected(Object reason) {
      if (!identical(_process, process)) return;
      _process = null;
      _finishTask(
        _stopping ? DiagnosticOutcome.cancelled : DiagnosticOutcome.workerExit,
      );
      for (final task in _tasks.values) {
        task.end(DiagnosticOutcome.workerExit);
      }
      _tasks.clear();
      for (final response in _pending.values) {
        response.completeError(reason);
      }
      _pending.clear();
    }

    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (!identical(_process, process)) return;
            final reply = jsonDecode(line) as IdeaRow;
            if (reply.containsKey('modelRequest')) {
              unawaited(_answerModel(process, reply));
              return;
            }
            final response = _pending.remove(reply['id'])!;
            if (reply.containsKey('error')) {
              response.completeError(StateError(reply['error'] as String));
            } else {
              response.complete(reply['value']);
            }
          },
          onError: disconnected,
          onDone: () {
            final message = errors.toString().trim().split('\n').last;
            disconnected(
              StateError(message.isEmpty ? '本地 Idea 工作进程已退出。' : message),
            );
          },
        );
  }

  Future<void> _answerModel(Process process, IdeaRow frame) async {
    final result = <String, dynamic>{'modelResponse': frame['modelRequest']};
    final requestId = frame['parentRequest'];
    final parent = requestId is int
        ? _tasks[requestId]
        : _tasks[_activeTask] ??
              (_tasks.length == 1 ? _tasks.values.single : null);
    if (requestId is int && parent == null) {
      // A stopped batch can wake up after a different batch has started.
      result['error'] = '该任务已结束。';
      process.stdin.writeln(jsonEncode(result));
      return;
    }
    final operation = DiagnosticOperation(
      frame['native'] is IdeaRow
          ? DiagnosticKind.workshopCanvas
          : frame['stage'] == 'writer'
          ? DiagnosticKind.workshopWriter
          : DiagnosticKind.workshopPlanner,
      parent: parent,
    )..start(DiagnosticPhase.request);
    try {
      if (frame['native'] case final IdeaRow op) {
        result['text'] = jsonEncode(
          await operation.withChildren(() => native!(op)),
        );
      } else {
        final complete = completeModel;
        if (complete == null) throw StateError('未连接启动器聊天模型。');
        result['text'] = await operation.withChildren(() => complete(frame));
        if (frame['usage'] case final Map usage) result['usage'] = usage;
      }
      operation.end(
        result['text'] == null ? DiagnosticOutcome.empty : DiagnosticOutcome.ok,
      );
    } catch (error) {
      final cause = _taskFailure(operation.childOutcome);
      final direct = DiagnosticOperation.failureFor(error);
      operation.end(
        cause ??
            (direct == DiagnosticOutcome.failed && frame['native'] == null
                ? DiagnosticOutcome.modelError
                : direct),
        error: error,
      );
      result['error'] = error.toString();
    }
    if (identical(_process, process)) process.stdin.writeln(jsonEncode(result));
  }

  // The provider may translate a transport error into a user-facing message.
  // Prefer the typed transport outcome, never classify by parsing that message.
  static DiagnosticOutcome? _taskFailure(DiagnosticOutcome? outcome) =>
      switch (outcome) {
        null ||
        DiagnosticOutcome.ok ||
        DiagnosticOutcome.cancelled ||
        DiagnosticOutcome.endedWithoutMarker => null,
        DiagnosticOutcome.failed => null,
        DiagnosticOutcome.remoteError ||
        DiagnosticOutcome.malformed => DiagnosticOutcome.modelError,
        _ => outcome,
      };

  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    // Only log a fixed action name. Paths may contain card IDs, and the
    // payloads include prompts, source directories and private OC entries.
    final kind = switch (path) {
      'constellation/plan' => DiagnosticKind.workshopPlan,
      'constellation/explore' => DiagnosticKind.workshopExplore,
      'constellation/preview-writer' => DiagnosticKind.workshopPreview,
      'constellation/write' => DiagnosticKind.workshopWrite,
      'constellation/draw' => DiagnosticKind.workshopDraw,
      'constellation/edit' ||
      'constellation/switch' ||
      'constellation/set-style' ||
      'constellation/set-ratio' ||
      'constellation/options' => DiagnosticKind.workshopEdit,
      'manual/deal' ||
      'manual/reroll' ||
      'manual/pin' ||
      'manual/related' ||
      'manual/spread' ||
      'manual/preview' => DiagnosticKind.workshopManual,
      'ideas/builtin' || 'ideas/export' => DiagnosticKind.workshopLibrary,
      _
          when path.startsWith('ideas/') &&
              (body != null || importFrom != null) =>
        DiagnosticKind.workshopLibrary,
      _ => null,
    };
    final op = kind == null
        ? null
        : (DiagnosticOperation(kind)..start(DiagnosticPhase.request));
    final id = ++_nextId;
    try {
      final result = await _request(path, id, op, body: body, query: query);
      final phase = result is IdeaRow ? result['phase'] : null;
      if (path == 'constellation/stop-plan' &&
          result is IdeaRow &&
          (result['cancelled'] == true || result['stopping'] == true)) {
        _stopping = true;
      }
      if (path == 'constellation/state' || path == 'constellation/stop-plan') {
        if (phase != 'planning' && phase != 'drawing') {
          _finishTask(
            _stopping
                ? DiagnosticOutcome.cancelled
                : switch (phase) {
                    'error' =>
                      result['modelError'] == true
                          ? DiagnosticOutcome.modelError
                          : _taskFailure(_tasks[_activeTask]?.childOutcome) ??
                                DiagnosticOutcome.remoteError,
                    'empty' => DiagnosticOutcome.empty,
                    _ => DiagnosticOutcome.ok,
                  },
          );
        }
      } else if (op != null && (phase == 'planning' || phase == 'drawing')) {
        _finishTask(DiagnosticOutcome.interrupted);
        _activeTask = id;
      } else {
        op?.end(DiagnosticOutcome.ok);
      }
      return result;
    } catch (error) {
      (op ?? DiagnosticOperation(DiagnosticKind.workshopWorker)).fail(error);
      rethrow;
    } finally {
      if (_activeTask != id) _tasks.remove(id);
    }
  }

  Future<dynamic> _request(
    String path,
    int id,
    DiagnosticOperation? operation, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    if (path == 'constellation/styles' && readStyles != null) {
      return await readStyles!();
    }
    if (path == 'workshop/models') return await readModels!();
    await connect();
    final process = _process;
    if (process == null) throw StateError('本地 Idea 工作进程未能启动。');
    final usesRoster = switch (path) {
      'ideas/ocs' || 'constellation/explore' => true,
      'manual/deal' || 'manual/reroll' => body?['useOC'] != false,
      'manual/pin' => body?['target'] == 'new' && body?['useOC'] != false,
      'constellation/plan' =>
        body?['noCast'] != true && body?['preset'] != designRuleId,
      _ => false,
    };
    final writes =
        path == 'constellation/draw' || path == 'constellation/write';
    final needsWriter = writes || path == 'constellation/preview-writer';
    final sources = query?['roleSources'];
    final scope = sources != null
        ? WorkshopSources.read(jsonDecode(sources))
        : body?['roleSources'] != null
        ? WorkshopSources.read(body!['roleSources'])
        : path.startsWith('constellation/')
        ? _starSources
        : _manualSources;
    final roster = usesRoster ? await readLibraries?.call(scope) : null;
    if (roster != null &&
        roster.entries.isEmpty &&
        (path.startsWith('manual/') ||
            (path == 'constellation/plan' &&
                (body?['randomCast'] == true ||
                    (body?['cast'] as List?)?.isNotEmpty == true)))) {
      throw StateError(
        [
          if (roster.warning.isNotEmpty) roster.warning,
          '没有可用的 OC，请检查角色库范围或关闭角色库。',
        ].join('。'),
      );
    }
    final line = jsonEncode({
      'id': id,
      'path': path,
      'body': ?(needsWriter
          ? {
              ...?body,
              'writerPreset': await readWriterPreset!(
                body?['writer'] as String? ?? '',
              ),
            }
          : body),
      'query': ?query,
      if (roster != null)
        'ocEntries': roster.entries
      else if (usesRoster && readOcEntries != null)
        'ocEntries': await readOcEntries!(),
      if (writes) 'styles': await readStyles!(),
      if (importFrom != null) 'importFrom': importFrom,
    });
    // Role and preset reads above can outlive this worker. A disconnected
    // process cannot resolve new requests, even if another one has started.
    if (!identical(_process, process)) {
      throw StateError('本地 Idea 工作进程已退出，请重试。');
    }
    final reply = Completer<dynamic>();
    _pending[id] = reply;
    if (operation != null && path.startsWith('constellation/')) {
      _tasks[id] = operation;
    }
    try {
      process.stdin.writeln(line);
    } catch (_) {
      _pending.remove(id);
      rethrow;
    }
    final result = await reply.future;
    // Recasts and manual draws use the last saved scope, never a picker draft.
    if (result is IdeaRow) {
      if (path.startsWith('constellation/') && result['options'] is IdeaRow) {
        _starSources = WorkshopSources.read(result['options']['roleSources']);
      }
      if (path.startsWith('manual/') && result['settings'] is IdeaRow) {
        _manualSources = WorkshopSources.read(
          result['settings']['roleSources'],
        );
      }
    }
    if (roster != null && result is IdeaRow) {
      if (path == 'ideas/ocs') {
        for (final record in ideaRows(result['records'])) {
          record['entry'] = roster.cards[record['entryId']];
        }
      }
      if (roster.warning.isNotEmpty) {
        result['roleWarning'] = roster.warning;
      }
    }
    return result;
  }

  Future<Uint8List> image(String id) async =>
      base64Decode(await request('constellation/image/$id') as String);

  Future<void> close() async {
    final process = _process;
    if (process == null) return;
    await process.stdin.close();
    await process.exitCode;
  }
}
