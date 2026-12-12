import 'dart:io';
import 'package:flutter/services.dart';
// 公共库多选「添加到我的标签」:数据层收藏+打标去重、以及灵感页公共库多选底栏流程。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';

class _Library extends TagLibrary {
  _Library([this._initial = const TagLibraryState()]);

  final TagLibraryState _initial;

  @override
  Future<TagLibraryState> build() async {
    await super.build();
    return _initial;
  }
}

const _pubA = TagEntry(
  id: 'pub_alice',
  category: TagCategory.character,
  name: '爱丽丝',
  positive: '1girl, blue hair',
  publicId: 'alice',
  createdBy: 'other1',
  createdAt: 1000,
);

const _pubB = TagEntry(
  id: 'pub_bob',
  category: TagCategory.character,
  name: '白子',
  positive: '1girl, wolf ears',
  publicId: 'bob',
  createdBy: 'other2',
  createdAt: 2000,
);

const _pubMine = TagEntry(
  id: 'pub_mine',
  category: TagCategory.character,
  name: '我发的角色',
  positive: '1girl, black hair',
  publicId: 'mine',
  createdBy: 'me',
  createdAt: 3000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    final dir = Directory.systemTemp.createTempSync('plana-public-');
    messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await dir.delete(recursive: true);
    });
  });
  group('TagLibrary.collectWithTag', () {
    test('批量收藏多个公共条目到指定标签:不重 ID、写入标签池、已收藏条目只补标签', () async {
      final existingFav = TagEntry(
        id: 'fav_existing',
        category: TagCategory.character,
        name: '白子',
        positive: '1girl, wolf ears',
        tags: const ['常用'],
        origin: TagOrigin.favorited,
        publicId: 'bob',
        createdBy: 'other2',
        createdAt: 10,
      );
      final container = ProviderContainer(
        overrides: [
          tagLibraryProvider.overrideWith(
            () => _Library(
              TagLibraryState(
                entries: [existingFav],
                pools: {
                  TagCategory.character: const ['常用'],
                },
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(tagLibraryProvider.future);

      final r = await container
          .read(tagLibraryProvider.notifier)
          .collectWithTag(
            TagCategory.character,
            const [_pubA, _pubB, _pubMine],
            '蔚蓝档案',
            myUserId: 'me',
          );

      expect(r.collected, 2);
      expect(r.tagged, 3);

      final state = container.read(tagLibraryProvider).requireValue;
      expect(state.entries, hasLength(3));
      // 3 条 ID 全部唯一
      expect(state.entries.map((e) => e.id).toSet(), hasLength(3));
      // 新标签已进池
      expect(state.poolOf(TagCategory.character), ['常用', '蔚蓝档案']);

      final alice = state.entries.firstWhere((e) => e.publicId == 'alice');
      expect(alice.origin, TagOrigin.favorited);
      expect(alice.tags, ['蔚蓝档案']);

      final bob = state.entries.firstWhere((e) => e.publicId == 'bob');
      expect(bob.id, 'fav_existing');
      expect(bob.tags, ['常用', '蔚蓝档案']);

      final mine = state.entries.firstWhere((e) => e.publicId == 'mine');
      expect(mine.origin, TagOrigin.created);
      expect(mine.tags, ['蔚蓝档案']);
      expect(mine.createdAt, 3000);
    });

    test('分开打标签和收藏可保留私有标签、恢复星标，并区分同名条目', () async {
      final container = ProviderContainer(
        overrides: [tagLibraryProvider.overrideWith(() => _Library())],
      );
      addTearDown(container.dispose);
      await container.read(tagLibraryProvider.future);
      final library = container.read(tagLibraryProvider.notifier);
      const cat = TagCategory.character;
      final sameName = _pubB.copyWith(name: _pubA.name);
      await library.addSelectionTag(cat, '个人标签', publicCards: [_pubA]);
      expect(container.read(tagLibraryProvider).requireValue.entries, isEmpty);
      final result = await library.collectSelection(cat, [
        _pubA,
        sameName,
        _pubA,
      ]);
      expect(result, (collected: 2, tagged: 0));
      final saved = container.read(tagLibraryProvider).requireValue;
      expect(saved.externalTags, isEmpty);
      expect(saved.entries.first.tags, ['个人标签']);
      expect(saved.entries.last.tags, isEmpty);
      await library.upsert(saved.entries.first.copyWith(favorite: false));
      await library.collectWithTag(cat, [_pubA], '常用');
      final restored = container.read(tagLibraryProvider).requireValue.entries;
      expect(restored, hasLength(2));
      expect(restored.first.isFavorite, isTrue);
      expect(restored.first.tags, containsAll(['常用', '个人标签']));
    });

    test('已带有该标签的条目幂等不重复追加', () async {
      final existing = TagEntry(
        id: 'fav_1',
        category: TagCategory.character,
        name: '爱丽丝',
        tags: const ['BA'],
        origin: TagOrigin.favorited,
        publicId: 'alice',
      );
      final container = ProviderContainer(
        overrides: [
          tagLibraryProvider.overrideWith(
            () => _Library(TagLibraryState(entries: [existing])),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(tagLibraryProvider.future);

      final r = await container
          .read(tagLibraryProvider.notifier)
          .collectWithTag(TagCategory.character, const [_pubA], 'BA');

      expect(r.collected, 0);
      expect(r.tagged, 0);
      final state = container.read(tagLibraryProvider).requireValue;
      expect(state.entries.single.tags, ['BA']);
    });
  });
}
