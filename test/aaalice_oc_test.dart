import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/inspiration/external/oc_sources.dart';

Uint8List frame(String key, Object value) {
  final json = utf8.encode(jsonEncode(value));
  final name = utf8.encode(key);
  final bytes = Uint8List(15 + name.length + json.length);
  final data = ByteData.sublistView(bytes);
  data.setUint32(0, bytes.length, Endian.little);
  bytes[4] = 1;
  bytes[5] = name.length;
  bytes.setRange(6, 6 + name.length, name);
  bytes[6 + name.length] = 4;
  data.setUint32(7 + name.length, json.length, Endian.little);
  bytes.setRange(11 + name.length, bytes.length - 4, json);
  data.setUint32(
    bytes.length - 4,
    getCrc32(bytes.sublist(0, bytes.length - 4)),
    Endian.little,
  );
  return bytes;
}

void main() {
  test('follows saved edits without the old launcher or the website', () async {
    final dir = await Directory.systemTemp.createTemp();
    final hive = File('${dir.path}/settings.hive');
    final repo = OcRepository(
      Directory('${dir.path}/sources'),
      readSecret: (_) async => null,
      saveSecret: (_, _) async {},
      deleteSecret: (_) async {},
    );
    final container = ProviderContainer(
      overrides: [ocRepositoryProvider.overrideWithValue(repo)],
    );
    final categories = frame('tag_library_categories_data', [
      {'id': 'user-oc-library', 'name': 'OC 角色库'},
      {'id': 'outfits', 'parentId': 'user-oc-library'},
    ]);
    List<int> entries(String prompt) => frame('tag_library_entries_data', [
      for (final (id, name, owner) in [
        ('base', '月', '甲'),
        ('winter', '月（冬装）', '甲'),
        ('other', '月', '乙'),
      ])
        {
          'id': id,
          'name': name,
          'content': prompt,
          'categoryId': 'outfits',
          'tags': ['OC', '月', '归属：$owner', '标签：冬季'],
          'thumbnail': '${dir.path}/$id.png',
        },
      {'id': 'style', 'name': '未收录', 'categoryId': 'styles'},
    ]);
    try {
      await hive.writeAsBytes([...categories, ...entries('first')]);
      final source = await repo.connect(hive.uri);
      expect(source.catalog.characters.length, 2);
      final first = await repo.character(
        source,
        source.catalog.characters.first,
      );
      expect(first.length, 2);
      expect(first.first.tags, contains('冬季'));
      expect(first.last.previews.single, endsWith('winter.png'));
      container.listen(ocSourcesProvider, (_, _) {});
      await container.read(ocSourcesProvider.future);
      // Let the initial disk check finish so this edit exercises the timer.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await hive.writeAsBytes(
        entries('second'),
        mode: FileMode.append,
        flush: true,
      );
      for (var i = 0; i < 35; i++) {
        final current = (await container.read(ocSourcesProvider.future)).single;
        if (current.catalog.characters.first.forms.first.positive == 'second') {
          final changed = await repo.character(
            current,
            current.catalog.characters.first,
          );
          expect(changed.first.id, first.first.id);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      fail('Local edit did not reach the active OC source');
    } finally {
      container.dispose();
      repo.close();
      await dir.delete(recursive: true);
    }
  });
}
