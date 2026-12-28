import 'dart:async';

import '../../../core/net/gen_abort.dart';
import '../../inspiration/public_tag_blocks.dart';
import '../../inspiration/external/oc_catalog.dart';
import '../../inspiration/external/oc_sources.dart';
import '../../inspiration/external/oc_blocks.dart';
import '../../inspiration/tag_models.dart';
import '../assistant_settings.dart' show LibrarySelection;
import '../../../core/util/name_query.dart';

/// One category of references for a turn, including local copies saved from
/// the public library. Independent local creations keep their own identity.
class AssistantReferences {
  AssistantReferences(
    TagCategory category,
    Iterable<TagEntry> library,
    List<TagEntry> catalog,
    this.rule, {
    List<String> order = const [
      LibrarySelection.local,
      LibrarySelection.public,
    ],
    Map<String, List<TagEntry>> external = const {},
    this.strictScope = false,
  }) {
    final byId = {for (final e in catalog) e.publicId ?? e.id: e};
    final byName = {for (final e in catalog) e.name: e};
    for (final e in library.where((e) => e.category == category)) {
      final linked = e.publicId != null || e.origin != TagOrigin.local;
      final original = e.publicId != null ? byId[e.publicId] : byName[e.name];
      if (linked && rule.hides(e, publicSource: original)) continue;
      local.add(e);
    }
    final claimed = <String>{};
    for (final id in order) {
      final bucket = switch (id) {
        LibrarySelection.local => local,
        LibrarySelection.public => catalog.where((e) => !rule.hides(e)),
        _ => external[id] ?? const <TagEntry>[],
      };
      final names = <String>{};
      for (final entry in bucket) {
        final name = normalizeName(entry.name);
        final key = normalizeName(entry.publicId ?? entry.id);
        if (claimed.contains(name) || claimed.contains(key)) continue;
        final aliases = entry.aliases
            .where((a) => !claimed.contains(normalizeName(a)))
            .toList();
        entries.add(
          aliases.length == entry.aliases.length
              ? entry
              : entry.copyWith(aliases: aliases),
        );
        if (entry.positive.trim().isNotEmpty) {
          names.addAll(
            [
              name,
              key,
              ...aliases.map(normalizeName),
            ].where((n) => n.isNotEmpty),
          );
        }
      }
      claimed.addAll(names);
    }
  }
  final bool strictScope;
  final PublicTagRule rule;
  final local = <TagEntry>[];
  final entries = <TagEntry>[];

  late final _known = {
    for (final e in entries)
      for (final key in [e.publicId ?? e.id, e.name, ...e.aliases])
        (key.trim().toLowerCase(), e.positive.trim()),
  };
  bool allowsResource(String name, String value) =>
      (!strictScope && !rule.active) || containsResource(name, value);
  bool containsResource(String name, String value) =>
      _known.contains((name.trim().toLowerCase(), value.trim()));

  List<Map<String, dynamic>> wire({required bool includePublic}) => [
    for (final e in includePublic ? entries : local)
      if (e.positive.trim().isNotEmpty)
        if (e.category == TagCategory.artist)
          {
            'id': e.publicId ?? e.name,
            'name': e.name,
            'prompt': e.positive,
            if (e.negative.trim().isNotEmpty) 'negative': e.negative,
          }
        else
          {
            'en_name': e.publicId ?? e.id,
            'zh_name': e.name,
            'zh_aliases': e.aliases,
            'tag_group': e.positive,
          },
  ];
}

/// One waiting budget per source and assistant turn. Time spent generating a
/// reply doesn't count. An unavailable source stays skipped for tool lookups
/// and the legacy backend snapshot, without changing the user's selection.
class ExternalOcTurn {
  ExternalOcTurn({
    this.limit = const Duration(seconds: 5),
    GenAbort? abort,
    this.onSkip,
  }) {
    abort?.whenAbort(() => _stopped.complete());
  }

  final Duration limit;
  final void Function(String id, String reason, int kept)? onSkip;
  final _stopped = Completer<void>();
  final _sources = <String, _SourceReads>{};

  Future<List<TagEntry>> _read(
    OcRepository repository,
    OcSource source,
    bool Function(OcCharacter) matches,
  ) async {
    if (_stopped.isCompleted) return const [];
    final reads = _sources.putIfAbsent(source.id, () => _SourceReads(limit));
    if (reads.skipped) {
      // Reapply the current query and block rules, even for a partial result.
      return [
        for (final entry in reads.available.values)
          if (source.characterForEntry(entry.id) case final character?)
            if (matches(character)) entry,
      ];
    }

    // The repository shares in-flight reads with the library UI. Stop
    // scheduling work for this consumer, never close the shared HTTP client.
    var closed = false;
    bool cancelled() => closed || _stopped.isCompleted;
    Iterable<TagEntry> ready = const [];
    String? failure;
    final elapsed = Stopwatch()..start();
    try {
      final pending = repository.referenceEntries(
        source,
        matches: matches,
        cancelled: cancelled,
        onProgress: (entries) {
          if (!cancelled()) ready = entries;
        },
        onIncomplete: () {
          if (!cancelled()) failure = 'incomplete';
        },
      );
      ready = await Future.any([
        pending,
        _stopped.future.then((_) => const <TagEntry>[]),
      ]).timeout(reads.remaining);
    } on TimeoutException {
      failure = 'timeout';
    } catch (_) {
      failure = 'unavailable';
    } finally {
      closed = true;
      reads.remaining -= elapsed.elapsed;
    }
    if (_stopped.isCompleted) return const [];
    // onProgress exposes a lazy view in catalog order. Freeze it once, so
    // late responses can warm the shared cache but cannot change this turn.
    final result = ready.toList(growable: false);
    for (final entry in result) {
      reads.available[entry.id] = entry;
    }
    if (failure != null) {
      reads.skipped = true;
      onSkip?.call(source.id, failure!, reads.available.length);
    }
    return result;
  }
}

class _SourceReads {
  _SourceReads(this.remaining);
  Duration remaining;
  bool skipped = false;
  final available = <String, TagEntry>{};
}

/// A null query requests the full text snapshot for older backends that run
/// their own lookup. On-device tools resolve only the matching characters.
Future<Map<String, List<TagEntry>>> externalOcReferences(
  OcRepository repository,
  Iterable<OcSource> sources, {
  String? query,
  bool search = false,
  Map<String, OcBlockRule> blocks = const {},
  ExternalOcTurn? turn,
}) async {
  final text = query == null ? null : NameQuery(query);
  final lookup = turn ?? ExternalOcTurn();
  // Future.wait preserves input order, regardless of which library wins.
  final results = await Future.wait(
    sources.map((source) async {
      final rule = blocks[source.id];
      final entries = await lookup._read(repository, source, (c) {
        if (rule != null && rule.hides(c)) return false;
        if (text == null) return true;
        if (text.words.isEmpty) return false;
        if (query!.contains(c.entryPrefix(source.id))) return true;
        return c.forms.any((f) {
          final names = c.formNames(f);
          return search
              ? text.score(names) > 0
              : names.any((name) => text.mentionLength(name) > 0);
        });
      });
      return MapEntry(source.id, entries);
    }),
  );
  return Map.fromEntries(results);
}
