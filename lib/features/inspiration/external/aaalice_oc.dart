import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

import 'oc_negative_blocks.dart';

typedef _Json = Map<String, dynamic>;

/// Read the two JSON-valued Hive CE settings without opening the live box
/// (opening the box would take the other launcher's exclusive writer lock).
Map<String, dynamic> aaaliceOcCatalog(Uint8List bytes, {bool manage = false}) {
  final data = ByteData.sublistView(bytes);
  final values = <String, Uint8List>{};
  const entriesKey = 'tag_library_entries_data';
  const categoriesKey = 'tag_library_categories_data';
  const invalid = FormatException('旧启动器词库尚未写入完整，请稍后刷新');
  for (var start = 0; start < bytes.length;) {
    if (bytes.length - start < 8) throw invalid;
    final end = start + data.getUint32(start, Endian.little);
    final payloadEnd = end - 4;
    if (payloadEnd <= start + 4 || end > bytes.length) throw invalid;
    if (bytes[start + 4] == 1) {
      final keyStart = start + 6;
      final value = keyStart + bytes[start + 5];
      if (value > payloadEnd) throw invalid;
      final key = String.fromCharCodes(bytes, keyStart, value);
      if (key == entriesKey || key == categoriesKey) {
        if (getCrc32(Uint8List.sublistView(bytes, start, payloadEnd)) !=
            data.getUint32(payloadEnd, Endian.little)) {
          throw invalid;
        }
        if (value == payloadEnd) {
          values.remove(key);
        } else {
          if (value + 5 > payloadEnd ||
              bytes[value] != 4 ||
              value + 5 + data.getUint32(value + 1, Endian.little) !=
                  payloadEnd) {
            throw invalid;
          }
          values[key] = Uint8List.sublistView(bytes, value + 5, payloadEnd);
        }
      }
    }
    start = end;
  }
  List<_Json> rows(String key) {
    final raw = values[key];
    if (raw == null) throw const FormatException('未找到旧启动器的词库');
    return (jsonDecode(utf8.decode(raw)) as List).cast<_Json>();
  }

  final categories = rows(categoriesKey);
  final root =
      categories.where((c) => c['id'] == 'user-oc-library').firstOrNull ??
      categories.where((c) => c['name'] == 'OC 角色库').firstOrNull;
  if (root == null) throw const FormatException('未找到 OC 角色库分类');
  final ids = {root['id'] as String};
  for (var count = 0; count != ids.length;) {
    count = ids.length;
    ids.addAll(
      categories
          .where((c) => ids.contains(c['parentId']))
          .map((c) => c['id'] as String),
    );
  }
  final groups = <(String, String), List<_Json>>{};
  for (final row in rows(entriesKey)) {
    if (!ids.contains(row['categoryId'])) continue;
    final name = row['name'] as String;
    final tags = (row['tags'] as List? ?? []).cast<String>();
    final base = tags.length >= 2 && tags.first == 'OC' ? tags[1] : name;
    final owner = tags.where((t) => t.startsWith('归属：')).firstOrNull;
    (groups[(base, owner?.substring(3) ?? '')] ??= []).add(row);
  }
  return {
    'name': '本地 OC 角色库',
    if (manage)
      'categories': [
        for (final c in categories)
          if (ids.contains(c['id'])) c,
      ],
    'characters': [
      for (final g in groups.entries) _character(g.key, g.value, manage),
    ],
  };
}

_Json _character((String, String) identity, List<_Json> rows, bool manage) {
  final (name, owner) = identity;
  final base = rows.where((r) => r['name'] == name).firstOrNull ?? rows.first;
  final ordered = [base, ...rows.where((r) => r != base)];
  final changed = ordered
      .map(
        (r) =>
            DateTime.tryParse(r['updatedAt'] ?? '')?.millisecondsSinceEpoch ??
            0,
      )
      .reduce((a, b) => a > b ? a : b);
  final aliases = <String>{};
  for (final row in ordered) {
    for (final t in (row['tags'] as List? ?? []).cast<String>()) {
      if (t == name || t == 'OC' || t.startsWith('归属：')) continue;
      if (!t.startsWith('标签：')) {
        aliases.add(t);
      }
    }
  }
  return {
    'id': base['id'],
    'name': name,
    'owner': owner,
    'aliases': aliases.toList(),
    'updatedAt': changed,
    'forms': [
      for (final row in ordered)
        {
          'id': row['id'],
          'name': row['name'],
          if (manage) ...{
            for (final k in [
              'categoryId',
              'sortOrder',
              'useCount',
              'isFavorite',
              'createdAt',
              'lastUsedAt',
              'thumbnailOffsetX',
              'thumbnailOffsetY',
              'thumbnailScale',
            ])
              if (row.containsKey(k)) k: row[k],
            'legacyTags': row['tags'],
            'originalImage': row['thumbnail'],
          },
          'prompt': manage
              ? CharacterPromptBlockParser.parse(row['content']).positivePrompt
              : row['content'],
          'negativePrompt': manage
              ? CharacterPromptBlockParser.parse(
                  row['content'],
                ).mergeNegativePrompt(
                  row['scene']?['negativePrompt'] ??
                      row['style']?['negativePrompt'] ??
                      '',
                )
              : row['scene']?['negativePrompt'] ??
                    row['style']?['negativePrompt'] ??
                    '',
          'image': row['thumbnail'],
          'tags': [
            for (final t in (row['tags'] as List? ?? []).cast<String>())
              if (t.startsWith('标签：')) t.substring(3),
          ],
          'updatedAt': row['updatedAt'],
        },
    ],
  };
}
