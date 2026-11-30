import 'dart:convert';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/store/app_stores.dart';
import 'oc_catalog.dart';

class OcBlockRule {
  const OcBlockRule({
    this.characters = const {},
    this.authors = const {},
    this.exceptions = const {},
  });

  // Keep the last known label so a rule can be removed even if the catalog
  // no longer contains that character. Only the source's character ID matches.
  final Map<String, String> characters;
  final Set<String> authors;
  // A character can be made visible while keeping its author's future work hidden.
  final Map<String, Set<String>> exceptions;

  bool get active => characters.isNotEmpty || authors.isNotEmpty;
  bool hides(OcCharacter character) =>
      characters.containsKey(character.id) ||
      (authors.contains(character.author) &&
          !(exceptions[character.author]?.contains(character.id) ?? false));

  OcBlockRule selectCharacters(Iterable<OcCharacter> selection, bool block) {
    final items = {...characters};
    final allowed = {
      for (final e in exceptions.entries) e.key: {...e.value},
    };
    for (final c in selection) {
      if (block) {
        items[c.id] = c.name;
      } else {
        items.remove(c.id);
      }
      if (!authors.contains(c.author)) continue;
      final ids = allowed.putIfAbsent(c.author, () => <String>{});
      block ? ids.remove(c.id) : ids.add(c.id);
      if (ids.isEmpty) allowed.remove(c.author);
    }
    return OcBlockRule(
      characters: items,
      authors: authors,
      exceptions: allowed,
    );
  }

  OcBlockRule selectAuthor(String author, bool block) {
    if (author.isEmpty) return this;
    final names = {...authors};
    block ? names.add(author) : names.remove(author);
    return OcBlockRule(
      characters: characters,
      authors: names,
      exceptions: {...exceptions}..remove(author),
    );
  }

  int blockedCount(Iterable<OcCharacter> catalog) {
    if (!active) return 0;
    final ids = {...characters.keys};
    final missingAuthors = {...authors};
    for (final c in catalog) {
      missingAuthors.remove(c.author);
      if (hides(c)) ids.add(c.id);
    }
    return ids.length + missingAuthors.length;
  }

  Map<String, Object> toJson() => {
    'characters': characters,
    'authors': authors.toList(),
    if (exceptions.isNotEmpty)
      'exceptions': {
        for (final e in exceptions.entries) e.key: e.value.toList(),
      },
  };

  static OcBlockRule fromJson(Map data) => OcBlockRule(
    characters: {
      if (data['characters'] case final Map values)
        for (final entry in values.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
    },
    authors: {
      if (data['authors'] case final List values)
        ...values.whereType<String>().where((name) => name.isNotEmpty),
    },
    exceptions: {
      if (data['exceptions'] case final Map values)
        for (final e in values.entries)
          if (e.key is String && e.value is List)
            e.key as String: (e.value as List).whereType<String>().toSet(),
    },
  );
}

final ocBlocksProvider = NotifierProvider<OcBlocks, Map<String, OcBlockRule>>(
  OcBlocks.new,
);

class OcBlocks extends Notifier<Map<String, OcBlockRule>> {
  static const _key = 'inspiration_external_oc_blocks';

  @override
  Map<String, OcBlockRule> build() {
    final raw = ref.watch(prefsStoreProvider).get(_key);
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw);
      return {
        if (data is Map)
          for (final entry in data.entries)
            if (entry.key is String && entry.value is Map)
              entry.key as String: OcBlockRule.fromJson(entry.value as Map),
      };
    } on FormatException {
      return {};
    }
  }

  Future<void> blockCharacter(String sourceId, OcCharacter character) {
    final rule = state[sourceId] ?? const OcBlockRule();
    return _save({
      ...state,
      sourceId: rule.selectCharacters([character], true),
    });
  }

  Future<void> blockAuthor(String sourceId, String author) async {
    if (author.isEmpty) return;
    final rule = state[sourceId] ?? const OcBlockRule();
    await _save({...state, sourceId: rule.selectAuthor(author, true)});
  }

  // Only commit the draft's changes, so a rule added elsewhere while the
  // settings route was open is preserved.
  Future<void> saveEdits(
    Map<String, OcBlockRule> original,
    Map<String, OcBlockRule> edits,
  ) async {
    if (edits.isEmpty) return;
    final rules = {...state};
    for (final entry in edits.entries) {
      final before = original[entry.key] ?? const OcBlockRule();
      final after = entry.value;
      final current = rules[entry.key] ?? const OcBlockRule();
      final items = {...current.characters};
      final authors = {...current.authors};
      final exceptions = {...current.exceptions};
      for (final id in {...before.characters.keys, ...after.characters.keys}) {
        if (before.characters[id] == after.characters[id]) continue;
        if (after.characters[id] case final name?) {
          items[id] = name;
        } else {
          items.remove(id);
        }
      }
      for (final author in {...before.authors, ...after.authors}) {
        if (before.authors.contains(author) != after.authors.contains(author)) {
          after.authors.contains(author)
              ? authors.add(author)
              : authors.remove(author);
        }
        final old = before.exceptions[author] ?? const <String>{};
        final next = after.exceptions[author] ?? const <String>{};
        if (!authors.contains(author)) {
          exceptions.remove(author);
        } else if (!setEquals(old, next)) {
          final ids = {...?exceptions[author], ...next.difference(old)}
            ..removeAll(old.difference(next));
          if (ids.isEmpty) {
            exceptions.remove(author);
          } else {
            exceptions[author] = ids;
          }
        }
      }
      rules[entry.key] = OcBlockRule(
        characters: items,
        authors: authors,
        exceptions: exceptions,
      );
    }
    await _save(rules);
  }

  Future<void> removeSource(String sourceId) async {
    if (state.containsKey(sourceId)) await _save({...state}..remove(sourceId));
  }

  Future<void> _save(Map<String, OcBlockRule> rules) {
    state = {
      for (final entry in rules.entries)
        if (entry.value.active) entry.key: entry.value,
    };
    return ref
        .read(prefsStoreProvider)
        .write(
          key: _key,
          value: state.isEmpty
              ? null
              : jsonEncode({
                  for (final entry in state.entries)
                    entry.key: entry.value.toJson(),
                }),
        );
  }
}
