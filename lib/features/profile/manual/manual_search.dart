import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'manual_library.dart';

typedef ManualHit = ({String id, String title, String quote});
typedef ManualResults = ({List<ManualHit> hits, bool incomplete});
typedef ManualQuery =
    Future<ManualResults> Function(
      String query, {
      required bool extended,
      ManualTopic? topic,
    });

final manualQueryProvider = Provider<ManualQuery>((_) => searchCurrentManual);

List<Map>? _stock;

Future<List<Map>> _bundledManual() async => _stock ??= decodeManual(
  await rootBundle.loadString('assets/user_manual/docs-data.js'),
);

Future<ManualLibrary> openManualLibrary(Directory root) async {
  final sections = await _bundledManual();
  return ManualLibrary(
    root,
    bundled: {
      for (final s in sections)
        for (final page in (s['pages'] as List).cast<Map>())
          page['id'] as String: page,
    },
  );
}

typedef FixedShortcut = ({String keys, String scope, String action});

/// Read-only help for the settings screen, never used as key bindings.
/// Use the bundled reference table, independent of personal manual edits.
final fixedShortcutsProvider = FutureProvider<List<FixedShortcut>>((ref) async {
  final sections = await _bundledManual();
  return [
    for (final section in sections)
      for (final page in (section['pages'] as List).whereType<Map>())
        if (page['id'] == 'shortcuts')
          for (final block in (page['blocks'] as List).whereType<Map>())
            if (block['type'] == 'table' && block['fixedShortcuts'] == true)
              for (final row in block['rows'])
                if (row case [String keys, String scope, String action])
                  (keys: keys, scope: scope, action: action),
  ];
});

/// Built-in public content. The directory exposes only names and capabilities.
/// Private edits are never cached here. Final reads use searchCurrentManual.
class ManualTopic {
  const ManualTopic({
    required this.page,
    required this.title,
    required this.anchor,
    required this.label,
    required this.summary,
    required this.section,
    this.name = '',
    this.aliases = const [],
    this.actions = const [],
    this.objects = const [],
    this.context = const [],
    this.followUps = const [],
    this.follows = const [],
    this.capabilities = '',
    this.primary = false,
    this.body = '',
    this.priority = 0,
    this.operationId,
    this.step = '',
    this.surfaces = const [],
    this.excludes = const [],
    this.purposes = const [],
    this.screen,
  });
  final String page, title, anchor, label, summary, section;
  final String name, capabilities, body;
  final List<String> aliases, actions, objects, context, followUps;
  // Public topic IDs from which an explicit follow-up can cross articles.
  final List<String> follows;
  final bool primary;
  final int priority;
  // An operation has a stable lookup key, but the reader navigates to the
  // existing heading. A literal step cue survives paragraph/list reordering.
  final String? operationId;
  final String step;
  final List<String> surfaces, excludes;
  // Several operations may explain the same feature from different angles.
  final List<String> purposes;
  // Visible labels from the shipped UI. Never use local edits as triggers.
  // Only an explicitly declared foreground panel may override its parent.
  final ({String name, List<String> controls, bool overview, String? over})?
  screen;
  String get id => anchor.isEmpty ? page : '$page#${operationId ?? anchor}';
  String get displayName => name.isEmpty ? label : name;
}

List<ManualTopic>? _catalog;
Future<List<ManualTopic>> manualTopics() async =>
    _catalog ??= publicManualTopics(await _bundledManual());

/// Index every public page and named heading. Optional feature fields live with
/// the documented steps. There is no runnable command or route in this data.
List<ManualTopic> publicManualTopics(List<Map> sections) {
  final result = <ManualTopic>[];
  final ids = <String>{};
  final valid = RegExp(r'^[a-z][a-z0-9_-]{0,79}$');
  List<String> terms(dynamic xs) => xs is List
      ? List.unmodifiable(
          xs
              .whereType<String>()
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty),
        )
      : const [];
  for (final section in sections) {
    for (final p in (section['pages'] as List).cast<Map>()) {
      final id = p['id'] as String;
      if (id == 'extended-access' || !valid.hasMatch(id)) continue;
      final title = p.containsKey('directTitle')
          ? p['directTitle']
          : p['title'];
      if (title is! String || title.isEmpty) continue;
      final intro = p.containsKey('directSummary')
          ? p['directSummary']
          : p['summary'];
      final blocks = (p['blocks'] as List).cast<Map>();
      final copy = <String, String?>{};
      for (final b in blocks) {
        _alternates(b, copy);
      }
      String visible(dynamic value) => value is! String
          ? ''
          : copy.containsKey(value)
          ? copy[value] ?? ''
          : value;
      void add(
        Map f,
        String anchor,
        String label,
        String body, {
        String? operation,
        String step = '',
        Map? screen,
      }) {
        final topic = ManualTopic(
          page: id,
          title: title,
          section: section['title'] as String? ?? '',
          anchor: anchor,
          label: label,
          summary: intro is String
              ? String.fromCharCodes(intro.runes.take(96))
              : '',
          name: f['name'] as String? ?? '',
          capabilities: f['capabilities'] as String? ?? '',
          aliases: terms(f['aliases']),
          actions: terms(f['actions']),
          objects: terms(f['objects']),
          context: terms(f['context']),
          followUps: terms(f['followUps']),
          follows: terms(f['follows']),
          primary: operation == null && f['primary'] == true,
          body: body,
          priority: f['priority'] as int? ?? 0,
          operationId: operation,
          step: step,
          surfaces: terms(f['surfaces']),
          excludes: terms(f['excludes']),
          purposes: terms(f['purposes']),
          screen: screen?['name'] is String
              ? (
                  name: screen!['name'] as String,
                  controls: terms(screen['controls']),
                  overview: screen['overview'] == true,
                  over: screen['over'] is String
                      ? screen['over'] as String
                      : null,
                )
              : null,
        );
        if (ids.add(topic.id)) result.add(topic);
      }

      Map fields(Map node) =>
          node['feature'] is Map ? node['feature'] as Map : const {};
      add(fields(p), '', title, '');
      bool heading(Map b) => b['type'] == 'h2' || b['type'] == 'h3';
      final headings = blocks.where(heading).map((b) => b['id']).toSet();
      for (var i = 0; i < blocks.length; i++) {
        final b = blocks[i];
        if (!heading(b)) continue;
        final label = visible(b['text']);
        final anchor = b['id'];
        if (label.isEmpty || anchor is! String || !valid.hasMatch(anchor)) {
          continue;
        }
        final lines = <String>[];
        // Local recall only. Neither the full article nor edits enter the model directory.
        for (var j = i + 1; j < blocks.length; j++) {
          final step = blocks[j];
          if (step['type'] == 'h2' ||
              (step['type'] == 'h3' && b['type'] == 'h3')) {
            break;
          }
          lines.addAll(_instructions(step, visible));
        }
        add(
          fields(b),
          anchor,
          label,
          lines.join().toLowerCase(),
          screen: b['screen'] is Map ? b['screen'] as Map : null,
        );
        for (final op
            in (b['operations'] as List? ?? const []).whereType<Map>()) {
          final key = op['id'];
          final cue = op['step'];
          if (key is! String ||
              !valid.hasMatch(key) ||
              headings.contains(key) ||
              op['name'] is! String ||
              (op['name'] as String).isEmpty ||
              cue is! String ||
              cue.trim().length < 2) {
            continue;
          }
          final matches = lines.where((line) => line.contains(cue));
          if (matches.length != 1) continue;
          add(
            op,
            anchor,
            label,
            matches.single.toLowerCase(),
            operation: key,
            step: cue,
          );
        }
      }
    }
  }
  return List.unmodifiable(result);
}

List<String> _instructions(Map block, String Function(dynamic) visible) => [
  if (block['text'] is String) visible(block['text']),
  if (block['caption'] is String) visible(block['caption']),
  for (final line in block['items'] ?? const [])
    if (line is String) visible(line),
  for (final row in block['rows'] ?? const [])
    if (row is List) row.map(visible).join(' · '),
];

/// A second model pass may compare built-in public steps. Always extract
/// these from the packaged standard manual, never from the editable copy.
Future<String> publicManualExcerpt(ManualTopic topic, {String? focus}) async {
  final hits = findManualArticles(
    focus ?? topic.label,
    await _bundledManual(),
    extended: false,
    topic: topic,
  );
  final hit = hits.where((h) => h.id == topic.page).firstOrNull;
  return hit?.quote ?? topic.summary;
}

Future<ManualResults> searchCurrentManual(
  String query, {
  required bool extended,
  ManualTopic? topic,
}) async {
  final sections = await _bundledManual();
  final local = await openManualLibrary(
    Directory(
      p.join((await getApplicationSupportDirectory()).path, 'user-manual'),
    ),
  );
  // A read-only lookup never opens the web view or touches staged media.
  final overrides = await local.pages.exists() ? await local.load() : null;
  final unreadable = (overrides?['unreadable'] as List? ?? []).cast<String>();
  return (
    hits: findManualArticles(
      query,
      sections,
      extended: extended,
      topic: topic,
      edits: (overrides?['pages'] as List? ?? []).cast<Map>(),
      unavailable: unreadable.map(p.basenameWithoutExtension).toSet(),
    ),
    incomplete: unreadable.isNotEmpty,
  );
}

List<Map> decodeManual(String script) {
  const key = 'const MANUAL_SECTIONS =';
  final pos = script.indexOf(key);
  final end = script.lastIndexOf('];');
  if (pos < 0 || end <= pos) throw const FormatException('无法读取手册目录');
  return (jsonDecode(script.substring(pos + key.length, end + 1)) as List)
      .cast<Map>();
}

// Match the reader's standard/extended wording, including older edited copies.
void _alternates(Map node, Map<String, String?> copy) {
  for (final key in const ['Title', 'Text', 'Summary']) {
    final original = node[key.toLowerCase()];
    if (original is String && node.containsKey('direct$key')) {
      copy[original] = node['direct$key'] as String?;
    }
  }
  if (node['directItems'] case final Map items) {
    for (final item in items.entries) {
      copy[node['items'][int.parse(item.key)]] = item.value;
    }
  }
}

String _norm(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
String _excerpt(String line, String q) {
  final s = line.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.runes.length <= 165) return s;
  final at = s.toLowerCase().indexOf(q);
  final start = at > 46 ? s.substring(0, at).runes.length - 40 : 0;
  return '${start > 0 ? "…" : ""}${String.fromCharCodes(s.runes.skip(start).take(160))}${s.runes.length > start + 160 ? "…" : ""}';
}

List<ManualHit> findManualArticles(
  String query,
  List<Map> sections, {
  required bool extended,
  ManualTopic? topic,
  List<Map> edits = const [],
  Set<String> unavailable = const {},
}) {
  final q = _norm(query);
  if (q.isEmpty) return [];
  // Preserve exact matches. For a compound like “芯片分类” also accept
  // both words in one heading, e.g. “芯片布局与分类折叠”.
  final parts = query
      .replaceAllMapped(
        RegExp('芯片|分类|图库|画布|标注|助手|大屏|快捷键|提示词'),
        (m) => ' ${m[0]} ',
      )
      .split(RegExp(r'[\s，、]+'))
      .map(_norm)
      .where((w) => w.isNotEmpty)
      .toList();
  final originals = <String, Map>{
    for (final s in sections)
      for (final page in s['pages']) page['id']: page,
  };
  final pages = {
    ...originals,
    for (final edit in edits)
      if (originals.containsKey(edit['id']) ||
          sections.any((s) => s['id'] == edit['section']))
        edit['id'] as String: edit,
  };
  final results = <(int, ManualHit)>[];
  for (final entry in pages.entries) {
    final id = entry.key;
    if (topic != null && id != topic.page) continue;
    if ((!extended && id == 'extended-access') || unavailable.contains(id)) {
      continue;
    }
    final page = entry.value;
    final copy = <String, String?>{};
    if (!extended && originals[id] != null) {
      final original = originals[id]!;
      _alternates(original, copy);
      for (final b in original['blocks']) {
        _alternates(b, copy);
      }
    }
    String visible(dynamic s) => s is! String
        ? ''
        : copy.containsKey(s)
        ? copy[s] ?? ''
        : s;
    final title = visible(page['title']);
    final summary = visible(page['summary']);
    int score(String line) {
      final value = _norm(line);
      if (value == q) return 12;
      if (value.contains(q)) return 8;
      if (parts.length > 1 && parts.every(value.contains)) return 6;
      return 0;
    }

    // An ID-selected read stays inside the named section, including child
    // headings. If a local edit removed it, another section cannot stand in.
    final anchor = topic?.anchor ?? '';
    final titleScore = anchor.isEmpty ? score(title) : 0;
    var best = anchor.isNotEmpty
        ? 0
        : titleScore == 12 && summary.isNotEmpty
        ? 15
        : score(summary);
    var quote = summary;
    // A follow-up may name one step in a list. Select its current wording
    // locally so that even user-edited text never has to leave the device.
    final focused = anchor.isNotEmpty && _norm(topic!.label) != q;
    final focusPairs = <String>{
      if (focused)
        for (var i = 1; i < q.length; i++) q.substring(i - 1, i + 1),
    };
    var heading = 0;
    var parent = 0;
    for (final b in page['blocks']) {
      if (b['type'] == 'h2' || b['type'] == 'h3') {
        final text = visible(b['text']);
        final own = anchor.isEmpty
            ? score(text)
            : b['id'] == anchor && text.isNotEmpty
            ? 12
            : 0;
        if (b['type'] == 'h2') parent = own;
        heading = parent == 12 ? 12 : own;
        continue;
      }
      if (anchor.isNotEmpty && heading != 12) continue;
      final lines = _instructions(b, visible);
      // Recheck the precise step in the current local edition. A missing or
      // ambiguous instruction cannot fall back to the first line of a section.
      if (topic?.operationId != null) {
        for (final line in lines.where((s) => s.contains(topic!.step))) {
          if (best != 0) return [];
          best = 20;
          quote = line;
        }
        continue;
      }
      // For a precise section, keep the steps of a short list together.
      // Prefer its instructions over a preceding screenshot or data table.
      if (heading == 12 && (b['type'] == 'ol' || b['type'] == 'ul')) {
        final steps = lines.where((s) => s.isNotEmpty).take(3).join(' ');
        if (steps.isNotEmpty &&
            steps.runes.length <= (b['type'] == 'ol' ? 165 : 130)) {
          lines.insert(0, steps);
        }
      }
      for (final line in lines) {
        if (line.isEmpty) continue;
        final rank = score(line);
        // An exact subsection request should lead to its first instruction,
        // ahead of a caption or passing reference elsewhere in this article.
        final overlap = focusPairs.isEmpty
            ? 0
            : focusPairs.where(_norm(line).contains).length;
        final value = heading == 12
            ? (b['type'] == 'table' || b['type'] == 'image' ? 16 : 18) +
                  overlap * 2
            : rank > 0
            ? rank + 2 + (heading > 0 ? 2 : 0)
            : heading;
        if (value > best) {
          best = value;
          quote = line;
        }
      }
    }
    if (best == 0 && titleScore == 0) continue;
    results.add((
      best + titleScore,
      (
        id: id,
        title: title,
        quote: _excerpt(
          quote.isEmpty ? title : quote,
          topic?.operationId == null ? q : topic!.step.toLowerCase(),
        ),
      ),
    ));
  }
  results.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final r in results.take(3)) r.$2];
}
