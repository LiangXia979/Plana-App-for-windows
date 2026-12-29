import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'manual_history.dart';

// Matching is local only. Never infer authorship from timestamps or write to
// the user's files on read. Unknown edits and removed sections stay local.
String _stamp(String text) =>
    sha256.convert(utf8.encode(text)).toString().substring(0, 24);

Map<String, List<Map>> _groups(Map page) {
  final groups = <String, List<Map>>{'': []};
  var key = '';
  for (final block in (page['blocks'] as List).cast<Map>()) {
    if (block['type'] == 'h2' || block['type'] == 'h3') {
      key = block['id'] as String;
    }
    (groups[key] ??= []).add(block);
  }
  return groups;
}

// The reader omits alternate access-mode wording before opening the editor.
String _groupStamp(List<Map> blocks) => _stamp(
  jsonEncode([
    for (final b in blocks)
      {
        for (final k in b.keys)
          if (!const {
            'directTitle',
            'directSummary',
            'directText',
            'directItems',
          }.contains(k))
            k: b[k],
      },
  ]),
);

Map<String, Object> manualBaseline(Map original) => {
  'version': 1,
  'title': _stamp(original['title']),
  'summary': _stamp(original['summary']),
  'sections': _groups(
    original,
  ).map((key, group) => MapEntry(key, _groupStamp(group))),
};

// Old editors saved a full page without its base revision, even when just
// inserting an illustration. Match exact published strings within a single
// heading and kind. A moved or ambiguous target is never guessed.
List<Map> _legacyGroup(String scope, List<Map> local, List<Map> shipped) {
  String updated(String type, String value) {
    final known = publishedManualChanges['$scope/$type'];
    if (known == null) return value;
    final target = known[_stamp(value)];
    if (target == null) return value;
    Iterable<String> lines(List<Map> group) sync* {
      for (final b in group.where((b) => b['type'] == type)) {
        if (type == 'ol' || type == 'ul') {
          yield* (b['items'] as List).cast<String>();
        } else if (b['text'] is String) {
          yield b['text'] as String;
        }
      }
    }

    final replacement = lines(
      shipped,
    ).where((v) => _stamp(v) == target).singleOrNull;
    if (replacement == null ||
        lines(local).contains(replacement) ||
        lines(local).where((s) => s == value).length != 1) {
      return value;
    }
    return replacement;
  }

  return [
    for (final b in local)
      <String, dynamic>{
        ...b.cast<String, dynamic>(),
        if (b['text'] is String) 'text': updated(b['type'], b['text']),
        if (b['type'] == 'ol' || b['type'] == 'ul')
          'items': [for (final line in b['items']) updated(b['type'], line)],
      },
  ];
}

Map<String, dynamic> syncedManualPage(Map<String, dynamic> local, Map shipped) {
  final base = local['manualBase'];
  if (base != null &&
      (base is! Map || base['version'] != 1 || base['sections'] is! Map)) {
    return local;
  }
  final id = local['id'];
  if (id != shipped['id']) return local;
  String field(String key) {
    final value = local[key] as String;
    final current = shipped[key] as String;
    if (base != null) return base[key] == _stamp(value) ? current : value;
    final target = publishedManualChanges['$id/$key/$key']?[_stamp(value)];
    return target != null && target == _stamp(current) ? current : value;
  }

  final mine = _groups(local);
  final latest = _groups(shipped);
  final old = base?['sections'] as Map?;
  final merged = <String, List<Map>>{};
  for (final entry in mine.entries) {
    final key = entry.key;
    final group = entry.value;
    if (old == null) {
      merged[key] = _legacyGroup('$id/$key', group, latest[key] ?? const []);
    } else if (old[key] == _groupStamp(group)) {
      if (latest.containsKey(key)) merged[key] = latest[key]!;
    } else {
      merged[key] = group;
    }
  }
  final order = merged.keys.toList();
  if (old != null) {
    // Insert only newly shipped headings. An intentional local deletion
    // must not be undone when another section gets updated.
    var pos = 0;
    for (final key in latest.keys) {
      if (merged.containsKey(key)) {
        pos = order.indexOf(key) + 1;
      } else if (!old.containsKey(key)) {
        order.insert(pos++, key);
        merged[key] = latest[key]!;
      }
    }
  }
  return {
    ...local,
    'title': field('title'),
    'summary': field('summary'),
    'blocks': [for (final key in order) ...merged[key]!],
  };
}
