import 'dart:async';

import 'package:flutter/widgets.dart';

import '../inspiration/tag_models.dart';
import '../inspiration/widgets/char_pick_sheet.dart';
import 'idea_workspace.dart';
import 'workshop_sources.dart';

String castEntryId(IdeaRow role) => (role['entryId'] ?? role['id']) as String;

String castIdentity(IdeaRow role) =>
    ((role['name'] ?? role['displayName']) as String).trim().toLowerCase();

/// One draft shared by the settings dialog and its picker. The manual picker
/// owns its draft directly. No scope, selections or errors leak across dialogs.
class WorkshopCastLibrary extends CastLibrary {
  WorkshopCastLibrary([List<IdeaRow> initial = const []]) {
    _replace(initial, const {});
  }

  Map<String, IdeaRow> roster = {};
  IdeaWorkspace? _api;
  IdeaRow _settings = const {};
  StreamSubscription<WorkshopRoster>? _subscription;
  int _generation = 0;
  bool failed = false;

  void start(IdeaWorkspace api, IdeaRow settings) {
    if (_api != null) return;
    _api = api;
    _settings = {...settings};
    loading = true;
    final generation = ++_generation;
    // Give the route its first frame even when every source is cached.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (generation == _generation) unawaited(_read(api, generation));
    });
  }

  void reset() {
    _stop();
    pending = {};
    loading = failed = false;
    warning = '';
    _replace([], const {});
  }

  void _stop() {
    ++_generation;
    unawaited(_subscription?.cancel());
    _subscription = null;
    _api = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  void retry() {
    final api = _api;
    if (api == null || loading) return;
    _stop();
    warning = '';
    failed = false;
    start(api, _settings);
    notifyListeners();
  }

  Future<void> _read(IdeaWorkspace api, int generation) async {
    void error(Object _) {
      if (generation != _generation) return;
      loading = false;
      failed = true;
      warning = '角色库读取失败';
      notifyListeners();
    }

    try {
      final watch = api.watchLibraries;
      if (watch == null) {
        final data = await api.roleChoices(_settings);
        if (generation != _generation) return;
        loading = false;
        warning = data['roleWarning'] as String? ?? '';
        _replace(ideaRows(data['records']), const {});
        notifyListeners();
        return;
      }

      // Only the legacy ID map crosses the worker pipe. The prompts already
      // live in the inspiration library and need not make a JSON round trip.
      final ids = await api.request('ideas/oc-ids') as IdeaRow;
      if (generation != _generation) return;
      final scope = WorkshopSources.read(_settings['roleSources']);
      _subscription = watch(scope).listen((page) {
        if (generation != _generation) return;
        pending = page.pending;
        loading = pending.isNotEmpty;
        warning = page.warning;
        _replace(_records(page, ids), page.sources);
        notifyListeners();
      }, onError: error);
    } catch (e) {
      error(e);
    }
  }

  // Keep the identity and gender checks in sync with launcher_roster.
  static final _girl = RegExp(
    r'\b(?:\d*girls?|female|woman|women)\b',
    caseSensitive: false,
  );
  static final _boy = RegExp(
    r'\b(?:\d*boys?|male|man|men)\b',
    caseSensitive: false,
  );

  static bool isGirl(IdeaRow role) {
    if (role['genderHint'] != null) return role['genderHint'] == 'girl';
    final prompt = (role['entry'] as TagEntry?)?.positive;
    if (prompt == null) return false;
    return _girl.hasMatch(prompt) && !_boy.hasMatch(prompt);
  }

  Iterable<IdeaRow> _records(WorkshopRoster page, IdeaRow ids) sync* {
    final owners = <String, Set<String>>{};
    for (final row in page.entries) {
      final entry = page.cards[row['id']]!;
      (owners[row['baseName']] ??= {}).add(entry.createdBy ?? '');
    }
    for (final row in page.entries) {
      final entry = page.cards[row['id']]!;
      final base = row['baseName'] as String;
      final owner = entry.createdBy ?? '';
      final suffix = owner.isNotEmpty && owners[base]!.length > 1
          ? '（归属：$owner）'
          : '';
      yield {
        'id': ids[entry.id] ?? entry.id,
        'entryId': entry.id,
        'entry': entry,
        'name': '$base$suffix',
        'displayName': '${entry.name}$suffix',
        'sourceId': row['sourceId'],
        'sourceLabel': row['sourceLabel'],
      };
    }
  }

  void _replace(Iterable<IdeaRow> records, Map<String, String> labels) {
    roster = {};
    roles = {};
    counts = {};
    sources = {...labels};
    for (final row in records) {
      final id = row['id'] as String;
      final source = row['sourceId'] as String? ?? 'local';
      counts[source] = (counts[source] ?? 0) + 1;
      roster[id] = row;
      sources[source] = row['sourceLabel'] as String? ?? '本地库';
      roles[castEntryId(row)] = (
        selection: id,
        identity: castIdentity(row),
        sourceId: source,
        entry: row['entry'] as TagEntry?,
      );
    }
  }
}
