import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/gallery/gallery_search.dart';

Directory _tempRoot() {
  final root = Directory.systemTemp.createTempSync('plana_gallery_search');
  addTearDown(() async {
    for (var i = 0; i < 10; i++) {
      try {
        root.deleteSync(recursive: true);
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });
  return root;
}

void _writeSnapshot(Directory root, String id, String prompt, String ref) {
  File('${root.path}/gallery/inputs/$id.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      jsonEncode({
        'v': 1,
        'refs': [ref],
        'state': {
          'prompt': prompt,
          'params': {'model': 'nai-diffusion-4-5-full'},
        },
      }),
    );
}

/// 轮询到 [done] 成立,最多约 5 秒。
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('检索索引回填:分批读快照补齐,并落盘', () async {
    final root = _tempRoot();
    for (var i = 0; i < 250; i++) {
      _writeSnapshot(root, 'gen$i', 'Blue_Sky, tag$i', 'blob$i');
    }
    final stores = await AppStores.open(rootOverride: root);
    final c = ProviderContainer(
      overrides: [appStoresProvider.overrideWithValue(stores)],
    );
    addTearDown(c.dispose);
    c.listen(gallerySearchProvider, (_, _) {});

    await _until(() {
      final s = c.read(gallerySearchProvider);
      return !s.building && s.byId.length == 250;
    });
    final s = c.read(gallerySearchProvider);
    expect(s.building, isFalse);
    expect(s.byId, hasLength(250));
    expect(s.byId['gen7']!.text, 'blue sky, tag7');
    expect(s.byId['gen7']!.model, 'nai-diffusion-4-5-full');

    var disk = <String, GallerySearchMeta>{};
    for (var i = 0; i < 50 && disk.length != 250; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      disk = await stores.gallery.readSearchIndex();
    }
    expect(disk, hasLength(250));
    expect(disk['gen249']!.text, 'blue sky, tag249');
  });

  test('快照引用的 blob 全部收齐', () async {
    final root = _tempRoot();
    final hashes = [
      for (var i = 0; i < 3; i++) i.toRadixString(16).padLeft(64, '0'),
    ];
    for (var i = 0; i < hashes.length; i++) {
      _writeSnapshot(root, 'gen$i', 'p$i', hashes[i]);
    }
    final stores = await AppStores.open(rootOverride: root);
    expect(await stores.gallery.liveRefs(), hashes.toSet());
  });

  test('检索索引:日志重放、删除、并回 search.json 后内容不变', () async {
    final root = _tempRoot();
    final stores = await AppStores.open(rootOverride: root);
    final g = stores.gallery;
    GallerySearchMeta meta(String t) => (
      model: 'm',
      text: t,
      ids: const [],
      cards: const ['c'],
      folds: const [],
    );

    g.appendSearch({'gen1': meta('a'), 'gen2': meta('b')});
    g.appendSearchRemovals(['gen1']);
    g.appendSearch({'gen3': meta('c')});
    await g.idle;
    var m = await g.readSearchIndex();
    expect(m.keys, unorderedEquals(['gen2', 'gen3']));
    expect(m['gen2']!.cards, ['c']);

    await g.compactSearch();
    expect(File('${root.path}/gallery/search.v3.log').existsSync(), isFalse);
    m = await g.readSearchIndex();
    expect(m.keys, unorderedEquals(['gen2', 'gen3']));

    // 日志末行写到一半被杀:跳过坏行,其余照读
    File(
      '${root.path}/gallery/search.v3.log',
    ).writeAsStringSync('{"p":"gen4","m":"m","t":"d"}\n{"p":"gen5","m"');
    m = await g.readSearchIndex();
    expect(m.keys, unorderedEquals(['gen2', 'gen3', 'gen4']));

    await g.clearSearch();
    expect(await g.readSearchIndex(), isEmpty);
  });

  test('读取、清空、追加连续提交时，读取旧快照，重开后只保留新记录', () async {
    final root = _tempRoot();
    final g = (await AppStores.open(rootOverride: root)).gallery;
    const old = (
      model: 'm',
      text: 'old',
      ids: <String>[],
      cards: <String>[],
      folds: <String>[],
    );
    g.appendSearch({'old': old});
    await g.idle;
    final read = g.readSearchIndex();
    final clear = g.clearSearch();
    g.appendSearch({
      'new': (
        model: 'm',
        text: 'new',
        ids: const [],
        cards: const [],
        folds: const [],
      ),
    });
    await Future.wait([clear, g.idle]);
    final before = await read;
    expect(before.keys, ['old']);
    final reopened = await AppStores.open(rootOverride: root);
    expect((await reopened.gallery.readSearchIndex()).keys, ['new']);
  });

  test('Windows 短暂占用检索日志时清空等待释放，保留随后写入的新记录', () async {
    final root = _tempRoot();
    final g = (await AppStores.open(rootOverride: root)).gallery;
    const item = (
      model: 'm',
      text: 'a',
      ids: <String>[],
      cards: <String>[],
      folds: <String>[],
    );
    g.appendSearch({'old': item});
    await g.idle;
    final log = File('${root.path}/gallery/search.v3.log');
    final reader = log.openSync();
    final release = Future<void>.delayed(
      const Duration(milliseconds: 80),
      reader.closeSync,
    );
    final clear = g.clearSearch();
    g.appendSearch({'new': item});
    await Future.wait([clear, release, g.idle]);
    expect((await g.readSearchIndex()).keys, ['new']);
  }, skip: !Platform.isWindows);

  test('索引达到自动合并阈值时，读取快照和新追加不交叉，清空后可继续用', () async {
    final root = _tempRoot();
    final g = (await AppStores.open(rootOverride: root)).gallery;
    const item = (
      model: 'm',
      text: 'tag',
      ids: <String>[],
      cards: <String>[],
      folds: <String>[],
    );
    g.appendSearch({for (var i = 0; i < 1999; i++) 'gen$i': item});
    final snapshot = g.readSearchIndex();
    g.appendSearch({'gen1999': item});
    final compacted = g.readSearchIndex();
    g.appendSearchRemovals(['gen1']);
    g.appendSearch({'more': item});
    await g.idle;
    expect(await snapshot, hasLength(1999));
    expect(await compacted, hasLength(2000));
    final log = File('${root.path}/gallery/search.v3.log');
    expect(await log.readAsLines(), hasLength(2));
    final after = await g.readSearchIndex();
    expect(after, hasLength(2000));
    expect(after.containsKey('gen1'), isFalse);
    expect(after['more'], isNotNull);
    await g.clearSearch();
    expect(await log.exists(), isFalse);
    expect(await g.readSearchIndex(), isEmpty);
    g.appendSearch({'fresh': item});
    expect((await g.readSearchIndex()).keys, ['fresh']);
  });
}
