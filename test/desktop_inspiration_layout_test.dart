import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/desktop/desktop_library_state.dart';
import 'package:plana_app/features/gallery/albums/album_state.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/widgets/gallery_image_tile.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/editor/data/tag_translation_service.dart';
import 'package:plana_app/features/inspiration/codex/codex_history.dart';
import 'package:plana_app/features/inspiration/codex/codex_models.dart';
import 'package:plana_app/features/inspiration/codex/codex_providers.dart';
import 'package:plana_app/features/inspiration/inspiration_page.dart';
import 'package:plana_app/features/inspiration/public_tags.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'package:plana_app/features/inspiration/widgets/tag_card.dart';
import 'package:plana_app/features/inspiration/widgets/inspiration_entry_card.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

class _Acknowledged extends CodexIntro {
  @override
  bool? build() => true;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  late AppStores stores;
  late ProviderContainer container;
  final capture = GlobalKey();
  final art = Platform.environment['PLANA_SIDEBAR_TEST_ART'];
  const artNames = [
    'lolita',
    'maid-blue',
    'water-blue',
    'maid-pink',
    'lilac',
    'ribbon-pink',
  ];
  final entries = [
    for (var i = 0; i < 8; i++)
      TagEntry(
        id: 'char$i',
        category: TagCategory.character,
        name: [
          '白发少女',
          '森林旅人',
          '暮色精灵',
          '午后访客',
          '海风与少年',
          '花园来信',
          '雪中旅人',
          '星夜猫娘',
        ][i],
        positive: [
          'white hair, blue eyes, 1girl',
          'traveler, green eyes, forest',
          'elf, purple hair, sunset',
          '1girl, brown hair, cafe',
          '1boy, ocean, white shirt',
          '1girl, garden, flowers',
          'snow, traveler, white hair',
          'cat girl, night, stars',
        ][i],
        aliases: ['别名$i'],
        previews: [
          if (art != null) '$art/${artNames[i % artNames.length]}.webp',
        ],
        tags: [if (i == 0) '白发'],
        createdAt: 10 - i,
      ),
    const TagEntry(
      id: 'scene0',
      category: TagCategory.scene,
      name: '樱花树下',
      positive: 'cherry blossoms',
    ),
  ];
  const publicEntry = TagEntry(
    id: 'pub_cat',
    category: TagCategory.character,
    name: '公共猫娘',
    positive: 'cat girl, white hair',
    publicId: 'cat',
    createdBy: '10001',
  );

  setUpAll(loadDesktopCaptureFonts);
  setUp(() {
    // File decodes from a previous widget test can still belong to its fake clock.
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    FlutterSecureStorage.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('plana_inspiration_layout_');
    File('${temp.path}/tag_library.json').writeAsStringSync(
      jsonEncode({'entries': entries.map((e) => e.toJson()).toList()}),
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (_) async => temp.path,
    );
    stores = AppStores.ephemeral();
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        codexIntroProvider.overrideWith(_Acknowledged.new),
        codexIndexProvider.overrideWithBuild(
          (ref, _) async => const [
            CodexMeta(id: 'styles', type: CodexType.string, title: '画风词典'),
          ],
        ),
        codexMediaProvider.overrideWith((ref) async => CodexMedia.fallback),
        codexDataProvider.overrideWith(
          (ref, id) async => const CodexData(
            meta: CodexMeta(
              id: 'styles',
              type: CodexType.string,
              title: '画风词典',
            ),
            entries: [
              CodexEntry(id: 'forest', title: '森林', tags: 'forest, sunlight'),
              CodexEntry(id: 'sea', title: '海岸', tags: 'sea, sunset'),
            ],
          ),
        ),
        codexTagZhProvider.overrideWith((ref, id) async => null),
        publicTagsProvider.overrideWith(
          (ref, cat) async => cat == TagCategory.character
              ? [
                  publicEntry.copyWith(
                    mosaic: true,
                    previews: [File('assets/app_icon.png').absolute.path],
                  ),
                ]
              : [],
        ),
        tagAuthorNamesProvider.overrideWith((ref) async => {'10001': '示例作者'}),
        tagTranslationServiceProvider.overrideWith((ref) {
          final service = TagTranslationService(enabled: false, baseUrl: '');
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
  });
  tearDown(() {
    container.dispose();
    stores.flushNow();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    temp.deleteSync(recursive: true);
  });
  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> captureArt(
    WidgetTester tester,
    Finder region,
    String name,
  ) async {
    if (art != null && Platform.environment['PLANA_DESKTOP_CAPTURE'] == '1') {
      final images = find.descendant(
        of: region,
        matching: find.byType(RawImage),
      );
      await pumpUntil(
        tester,
        () =>
            images.evaluate().isNotEmpty &&
            tester
                .widgetList<RawImage>(images)
                .every((image) => image.image != null),
      );
      await tester.pumpAndSettle();
    }
    await captureDesktop(tester, capture, name);
  }

  Future<void> mount(WidgetTester tester, {bool embedded = false}) async {
    tester.view.physicalSize = embedded
        ? const Size(360, 800)
        : const Size(1500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() => container.read(tagLibraryProvider.future));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light().copyWith(
              platform: TargetPlatform.windows,
              textTheme: AppTheme.light().textTheme.apply(
                fontFamily: 'Microsoft YaHei',
              ),
            ),
            home: InspirationPage(embedded: embedded),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'pick an album photo as a character cover with a stale public library',
    (tester) async {
      final own = publicEntry.copyWith(
        id: 'my-character',
        origin: TagOrigin.created,
      );
      File('${temp.path}/tag_library.json').writeAsStringSync(
        jsonEncode({
          'entries': [own.toJson()],
        }),
      );
      final bytes = img.encodePng(img.Image(width: 32, height: 120));
      final photo = ResultImage(
        id: 'portrait',
        width: 32,
        height: 120,
        seed: 71,
        bytes: bytes,
        favorite: true,
      );
      const current = ResultImage(
        id: 'canvas',
        width: 120,
        height: 45,
        seed: 80,
      );
      await tester.runAsync(() => stores.gallery.persistResult(photo));
      stores.gallery.initialResults = [photo.stripped(), current];
      stores.gallery.initialSelectedId = current.id;
      final albums = container.read(albumsProvider.notifier);
      final source = (await tester.runAsync(() => albums.create('封面候选')))!;
      final target = (await tester.runAsync(() => albums.create('创作目标')))!;
      await tester.runAsync(() async {
        await albums.organize({photo.id}, {source});
        container.read(desktopLibraryProvider.notifier).choose(target);
      });
      await mount(tester);

      Future<void> tap(Finder control) async {
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tester.tap(
        key('inspiration-card-my-character'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tap(find.text('编辑'));
      Size buttonSize(String label) => tester.getSize(
        find
            .ancestor(
              of: find.descendant(
                of: key('tag-editor-preview'),
                matching: find.text(label),
              ),
              matching: find.byWidgetPredicate(
                (widget) => widget is ButtonStyleButton,
              ),
            )
            .first,
      );
      expect(buttonSize('历史'), buttonSize('上传'));
      expect(buttonSize('历史'), buttonSize('生成'));
      await tap(find.text('历史'));
      final picker = key('gallery-image-picker');
      final tile = key('quick-gallery-image-portrait');
      expect(
        find.descendant(of: picker, matching: find.text('从图库选取')),
        findsOneWidget,
      );
      expect(tester.widget<GalleryImageTile>(tile).fit, BoxFit.contain);
      expect(key('quick-gallery-image-canvas'), findsOneWidget);
      await tap(key('quick-gallery-library'));
      await tap(key('desktop-album-$source'));
      expect(key('quick-gallery-image-canvas'), findsNothing);
      expect(tile, findsOneWidget);
      await tester.enterText(key('quick-gallery-search'), 'missing');
      await tester.pump(const Duration(milliseconds: 400));
      expect(tile, findsNothing);
      await tester.enterText(key('quick-gallery-search'), '71');
      await tester.pump(const Duration(milliseconds: 400));
      await tap(key('gallery-favorites-filter'));
      expect(tile, findsOneWidget);
      // Cancel after browsing another album, then reopen without changing the canvas.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(key('tag-editor-dialog'), findsOneWidget);
      expect(container.read(desktopLibraryProvider).albumId, target);
      await tap(find.text('历史'));
      await tap(key('quick-gallery-library'));
      await tap(key('desktop-album-$source'));
      await tap(tile);
      final slot = key('tag-preview-slot-drop-0');
      await pumpUntil(
        tester,
        () => find
            .descendant(of: slot, matching: find.byType(Image))
            .evaluate()
            .isNotEmpty,
      );
      final loaded = tester.widget<Image>(
        find.descendant(of: slot, matching: find.byType(Image)),
      );
      expect((loaded.image as MemoryImage).bytes, orderedEquals(bytes));
      expect(container.read(galleryProvider).selectedId, current.id);
      expect(container.read(gallerySaveTargetProvider).albumId, target);

      await tester.tap(find.text('保存到本地'));
      await pumpUntil(
        tester,
        () => key('tag-editor-dialog').evaluate().isEmpty,
      );
      final path = container
          .read(tagLibraryProvider)
          .requireValue
          .entries
          .single
          .previewUrl!;
      expect(File(path).readAsBytesSync(), orderedEquals(bytes));
      expect(
        tester.widget<InspirationEntryCard>(key('my-character')).preview,
        path,
      );
      await tap(key('inspiration-scope-public'));
      expect(
        tester.widget<InspirationEntryCard>(key(publicEntry.id)).preview,
        path,
      );
      container.invalidate(tagLibraryProvider);
      await tester.runAsync(() => container.read(tagLibraryProvider.future));
      await tester.pumpAndSettle();
      expect(
        tester.widget<InspirationEntryCard>(key(publicEntry.id)).preview,
        path,
      );
      final publicCover = find.descendant(
        of: key(publicEntry.id),
        matching: find.byType(RawImage),
      );
      await pumpUntil(
        tester,
        () => tester
            .widgetList<RawImage>(publicCover)
            .any((w) => w.image != null),
      );
      await finish(tester);
    },
  );

  testWidgets('personal styles have separate sections in the desktop library', (
    tester,
  ) async {
    const styles = [
      TagEntry(id: 'a', category: TagCategory.artist, name: 'A1'),
      TagEntry(
        id: 'm',
        category: TagCategory.artist,
        name: 'A2',
        tags: ['混合风格串'],
      ),
      TagEntry(
        id: 'l',
        category: TagCategory.artist,
        name: 'A3',
        models: ['v4.5-full'],
      ),
    ];
    File('${temp.path}/tag_library.json').writeAsStringSync(
      jsonEncode({'entries': styles.map((e) => e.toJson()).toList()}),
    );
    await mount(tester);
    await tester.tap(key('inspiration-category-artist'));
    await tester.pumpAndSettle();
    for (final group in ['画师串', '混合风格串', '旧画师串']) {
      expect(find.text(group), findsWidgets);
    }
    expect(find.text('我的画风'), findsNothing);
    await finish(tester);
  });

  for (final embedded in [false, true]) {
    testWidgets(
      'new local styles inherit the selected group without changing filters (sidebar: $embedded)',
      (tester) async {
        const original = TagEntry(
          id: 'mixed',
          category: TagCategory.artist,
          name: '水彩',
          positive: 'watercolor',
          tags: ['混合风格串', '浅色'],
        );
        const inferred = TagEntry(
          id: 'legacy',
          category: TagCategory.artist,
          name: '旧作',
          models: ['v4.5-full'],
        );
        File('${temp.path}/tag_library.json').writeAsStringSync(
          jsonEncode({
            'entries': [original.toJson(), inferred.toJson()],
          }),
        );
        await mount(tester, embedded: embedded);
        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        final create = embedded
            ? find.descendant(
                of: key('sidebar-inspiration-tools'),
                matching: find.byTooltip('新建'),
              )
            : key('inspiration-new');
        final search = key('tag-search-artist-style');
        bool selected(String id) => tester.widget<ChoiceChip>(key(id)).selected;
        Future<TagEntry> save(String name, String positive) async {
          await tester.enterText(
            find.widgetWithText(TextField, '给画风起个名字'),
            name,
          );
          await tester.pumpAndSettle();
          final prompt = find.widgetWithText(TextField, '例如: wlop, rurudo');
          await tester.scrollUntilVisible(
            prompt,
            150,
            scrollable: find
                .descendant(
                  of: key('tag-editor-details'),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.enterText(prompt, positive);
          await tester.pumpAndSettle();
          await tester.tap(find.text('保存到本地'));
          await pumpUntil(
            tester,
            () => key('tag-editor-dialog').evaluate().isEmpty,
          );
          await tester.pumpAndSettle();
          return container
              .read(tagLibraryProvider)
              .requireValue
              .entries
              .singleWhere((entry) => entry.name == name);
        }

        await tap(
          key(
            embedded
                ? 'desktop-inspiration-artist'
                : 'inspiration-category-artist',
          ),
        );
        await tap(key('style-section-mixed'));
        await tester.enterText(search, '水彩');
        await tester.pumpAndSettle();
        await tap(create);
        expect(selected('style-group-mixed'), isTrue);
        final saved = await save('水彩变体', 'soft colors');
        expect(saved.tags, contains('混合风格串'));
        expect(key('inspiration-card-${saved.id}'), findsOneWidget);

        await tap(key('style-section-local'));
        await tester.tap(
          key('inspiration-card-${saved.id}'),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tap(
          find.widgetWithText(PopupMenuItem<InspirationEntryAction>, '编辑'),
        );
        expect(selected('style-group-mixed'), isTrue);
        await tap(find.byTooltip('关闭编辑器'));

        await tap(key('style-section-mixed'));
        await tap(create);
        await tap(key('style-group-legacy'));
        final moved = await save('水彩旧版', 'warm colors');
        expect(find.textContaining('旧画师串 · 水彩旧版'), findsOneWidget);
        expect(moved.tags, contains('旧画师串'));
        expect(moved.tags, isNot(contains('混合风格串')));
        expect(selected('style-section-mixed'), isTrue);
        expect(tester.widget<TextField>(search).controller!.text, '水彩');
        expect(key('inspiration-card-${moved.id}'), findsNothing);
        await tap(key('style-section-legacy'));
        expect(key('inspiration-card-${moved.id}'), findsOneWidget);
        await tap(create);
        expect(selected('style-group-legacy'), isTrue);
        await tap(find.byTooltip('关闭编辑器'));
        await tap(
          key(embedded ? 'sidebar-scope-1' : 'inspiration-scope-public'),
        );
        await tap(create);
        expect(selected('style-group-artist'), isTrue);
        await tap(find.byTooltip('关闭编辑器'));
        final library = container.read(tagLibraryProvider).requireValue.entries;
        expect(
          library.singleWhere((e) => e.id == original.id).tags,
          original.tags,
        );
        expect(library.singleWhere((e) => e.id == inferred.id).tags, isEmpty);
        await finish(tester);
      },
    );

    testWidgets(
      'local style navigation, recent use and search (sidebar: $embedded)',
      (tester) async {
        final styles = [
          for (var i = 1; i <= 31; i++)
            TagEntry(
              id: 'a$i',
              category: TagCategory.artist,
              name: i == 30 ? '蓝画师串5（变体2风格化）' : '蓝画师串$i',
              tags: ['画师串', if (i <= 12) 'X.Y.Z'],
              positive: '1.5::artist_name::',
              favorite: i == 8,
            ),
          for (var i = 1; i <= 9; i++)
            TagEntry(
              id: 'm$i',
              category: TagCategory.artist,
              name: '暖色画师串$i',
              tags: ['混合风格串', if (i <= 2) 'X.Y.Z'],
            ),
        ];
        File('${temp.path}/tag_library.json').writeAsStringSync(
          jsonEncode({
            'entries': styles.map((e) => e.toJson()).toList(),
            'pools': {
              'artist-style': ['画师串', '混合风格串', '旧画师串'],
            },
            'usage': {
              'artist-style': [
                'a11',
                'gone',
                'm1',
                for (var i = 1; i <= 16; i++) 'a${i + 12}',
              ],
            },
          }),
        );
        await mount(tester, embedded: embedded);
        Future<void> tap(String id) async {
          await tester.tap(key(id));
          await tester.pumpAndSettle();
        }

        final prefix = embedded
            ? 'desktop-inspiration'
            : 'inspiration-category';
        await tap('$prefix-artist');
        for (final id in ['local', 'artist', 'mixed', 'recent']) {
          expect(key('style-section-$id').hitTestable(), findsOneWidget);
        }
        expect(key('style-section-legacy'), findsNothing);
        expect(find.text('X.Y.Z'), findsNothing);
        expect(key('inspiration-tags-a1'), findsNothing);
        expect(find.byTooltip('蓝画师串1\nX.Y.Z'), findsOneWidget);
        final grid = tester.widget<SliverGrid>(find.byType(SliverGrid).first);
        final layout =
            grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        expect(layout.crossAxisCount, embedded ? 2 : 9);
        expect(layout.mainAxisExtent, lessThan(150));
        expect(
          find.descendant(
            of: key('style-section-artist'),
            matching: find.text('31'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: key('style-section-recent'),
            matching: find.text('18'),
          ),
          findsOneWidget,
        );
        await captureDesktop(
          tester,
          capture,
          embedded ? 'styles-sidebar' : 'styles-library',
        );
        await tap('inspiration-card-a1');
        await tap('style-section-mixed');
        expect(key('inspiration-card-a1'), findsNothing);
        await tap('inspiration-card-m1');
        await tap(embedded ? 'sidebar-tag-filter' : 'inspiration-all-tags');
        final picker = key('inspiration-tag-picker');
        expect(
          find.descendant(of: picker, matching: find.text('混合风格串')),
          findsNothing,
        );
        await tester.tap(
          find.descendant(of: picker, matching: find.text('X.Y.Z')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: picker, matching: find.byType(CloseButton)),
        );
        await tester.pumpAndSettle();
        expect(find.text('X.Y.Z'), findsOneWidget);
        expect(key('inspiration-card-m2'), findsOneWidget);
        expect(key('inspiration-card-m3'), findsNothing);
        await tap(embedded ? 'sidebar-tag-filter' : 'inspiration-all-tags');
        await tap('inspiration-manage-tags');
        expect(find.text('画风标签池'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tap('style-section-recent');
        final cards = find.byType(InspirationEntryCard);
        expect(
          tester
              .widgetList<InspirationEntryCard>(cards)
              .take(2)
              .map((w) => w.entry.id),
          ['a11', 'm1'],
        );
        expect(tester.widget<InspirationEntryCard>(key('m1')).selected, isTrue);
        await tap('style-section-local');
        expect(tester.widget<InspirationEntryCard>(key('a1')).selected, isTrue);
        await tap(embedded ? 'sidebar-favorites-filter' : 'style-favorites');
        expect(
          tester.widgetList<InspirationEntryCard>(cards).single.entry.id,
          'a8',
        );
        await tap('style-section-artist');
        final search = key('tag-search-artist-style');
        await tester.enterText(search, '蓝5 变体2');
        await tester.pumpAndSettle();
        expect(
          tester.widgetList<InspirationEntryCard>(cards).single.entry.id,
          'a30',
        );
        if (!embedded) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
          final field = tester.widget<TextField>(search);
          expect(field.focusNode!.hasFocus, isTrue);
          expect(
            field.controller!.selection.textInside(field.controller!.text),
            '蓝5 变体2',
          );
        }
        if (embedded) {
          final title = tester.widget<Text>(
            find.descendant(
              of: find.byType(InspirationCardCaption),
              matching: find.text('蓝画师串5（变体2风格化）'),
            ),
          );
          expect(title.maxLines, 2);
        }
        await tap('style-section-mixed');
        expect(cards, findsNothing);
        await tester.tap(find.text('清除筛选'));
        await tester.pumpAndSettle();
        expect(key('inspiration-card-m1'), findsOneWidget);
        await tap(embedded ? 'sidebar-scope-1' : 'inspiration-scope-public');
        expect(key('style-section-local'), findsNothing);
        await tap(embedded ? 'sidebar-scope-0' : 'inspiration-scope-mine');
        expect(key('inspiration-card-m1'), findsOneWidget);
        expect(key('inspiration-card-a1'), findsNothing);
        await tap('$prefix-character');
        expect(key('style-section-local'), findsNothing);
        await tap('$prefix-artist');
        expect(key('inspiration-card-m1'), findsOneWidget);
        tester.view.physicalSize = embedded
            ? const Size(310, 660)
            : const Size(880, 550);
        tester.platformDispatcher.textScaleFactorTestValue = 1.4;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        await tap('style-section-local');
        await captureDesktop(
          tester,
          capture,
          embedded ? 'styles-small-sidebar' : 'styles-small-desktop',
        );
        expect(key('inspiration-card-a1').hitTestable(), findsOneWidget);
        await finish(tester);
      },
    );
  }

  testWidgets(
    'scene and other use the managed category names and omit sample actions',
    (tester) async {
      await mount(tester);
      for (final category in [TagCategory.scene, TagCategory.other]) {
        final tab = key('inspiration-category-${category.name}');
        final label = tagCategoryDef(category).label;
        if (category == TagCategory.other) expect(label, '其它');
        expect(
          find.descendant(of: tab, matching: find.text(label)),
          findsOneWidget,
        );
        await tester.ensureVisible(tab);
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(find.text('新建$label'), findsOneWidget);
        expect(find.text('添加预览示例'), findsNothing);
      }
      await finish(tester);
    },
  );

  testWidgets(
    'a tall character preview keeps the top of the source image in view',
    (tester) async {
      final portrait = img.Image(width: 80, height: 400);
      img.fill(portrait, color: img.ColorRgb8(0, 0, 255));
      img.fillRect(
        portrait,
        x1: 0,
        y1: 0,
        x2: 79,
        y2: 79,
        color: img.ColorRgb8(255, 0, 0),
      );
      final file = File('${temp.path}/portrait.png')
        ..writeAsBytesSync(img.encodePng(portrait));
      await mount(tester);
      final preview = find.descendant(
        of: key('inspiration-card-char0'),
        matching: find.byType(TagCardPreview),
      );
      final size = tester.getSize(preview);
      final config = tester.widget<TagCardPreview>(preview);
      final frameKey = GlobalKey();
      // Render the portrait with the grid's actual size and crop, independently
      // of the asynchronous name badge that normally overlays it.
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: frameKey,
              child: SizedBox.fromSize(
                size: size,
                child: TagCardPreview(
                  url: file.path,
                  name: config.name,
                  decodeWidth: config.decodeWidth,
                  alignment: config.alignment,
                ),
              ),
            ),
          ),
        ),
      );
      final image = find.descendant(
        of: find.byKey(frameKey),
        matching: find.byType(RawImage),
      );
      await pumpUntil(
        tester,
        () => tester.widgetList<RawImage>(image).any((w) => w.image != null),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final point = Offset(size.width / 2, size.height * .2);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(frameKey),
      );
      await tester.runAsync(() async {
        final frame = await boundary.toImage();
        try {
          final pixels = (await frame.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final index = (point.dy.floor() * frame.width + point.dx.floor()) * 4;
          expect(pixels.getUint8(index), greaterThan(240));
          expect(pixels.getUint8(index + 2), lessThan(15));
        } finally {
          frame.dispose();
        }
      });
      await finish(tester);
      PaintingBinding.instance.imageCache.clear();
    },
  );

  testWidgets(
    'desktop toolbar, responsive cards, filters and details preserve browsing state',
    (tester) async {
      await mount(tester);
      final search = key('tag-search-character');
      AlignmentGeometry previewAlignment(String id) => tester
          .widget<TagCardPreview>(
            find.descendant(
              of: key('inspiration-card-$id'),
              matching: find.byType(TagCardPreview),
            ),
          )
          .alignment;
      expect(previewAlignment('char0'), Alignment.topCenter);
      expect(tester.getSize(search).width, 300);
      expect(
        tester.getCenter(search).dy,
        closeTo(tester.getCenter(key('inspiration-category-character')).dy, 4),
      );
      expect(
        tester.getTopLeft(key('inspiration-card-char0')).dy,
        tester.getTopLeft(key('inspiration-card-char5')).dy,
      );
      expect(
        tester.getTopLeft(key('inspiration-card-char6')).dy,
        greaterThan(tester.getTopLeft(key('inspiration-card-char0')).dy),
      );
      await captureDesktop(tester, capture, 'windows52-inspiration-wide');

      await tester.tap(
        key('inspiration-card-char0'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(PopupMenuItem<InspirationEntryAction>, '查看提示词'),
      );
      await tester.pumpAndSettle();
      expect(key('inspiration-prompt-detail'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester.getSize(key('inspiration-prompt-detail')).width,
        lessThanOrEqualTo(1500),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester.widget<InspirationEntryCard>(key('char0')).selected,
        isFalse,
      );

      await tester.enterText(search, '别名0');
      await tester.pumpAndSettle();
      expect(key('inspiration-card-char0'), findsOneWidget);
      expect(key('inspiration-card-char1'), findsNothing);
      tester.view.physicalSize = const Size(740, 700);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, '别名0');
      expect(tester.takeException(), isNull);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      await captureDesktop(tester, capture, 'windows52-inspiration-compact');
      await tester.tap(find.widgetWithText(ChoiceChip, '白发'));
      await tester.pumpAndSettle();
      expect(key('inspiration-card-char1'), findsNothing);
      await tester.tap(key('inspiration-category-scene'));
      await tester.pumpAndSettle();
      expect(key('inspiration-scope-public'), findsNothing);
      expect(key('inspiration-card-scene0'), findsOneWidget);
      expect(previewAlignment('scene0'), Alignment.center);
      await finish(tester);
    },
  );

  testWidgets(
    'detail arrows stay within visible entries and zoom returns to the same item',
    (tester) async {
      final file = File(
        art == null ? 'assets/app_icon.png' : '$art/maid-blue.webp',
      ).absolute;
      File('${temp.path}/tag_library.json').writeAsStringSync(
        jsonEncode({
          'entries': [
            for (final e in entries)
              (e.id == 'char1' ? e.copyWith(previews: [file.path]) : e)
                  .toJson(),
          ],
        }),
      );
      await mount(tester);
      await tester.tap(
        key('inspiration-card-char0'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(PopupMenuItem<InspirationEntryAction>, '查看提示词'),
      );
      await tester.pumpAndSettle();
      final detail = key('inspiration-prompt-detail');
      Finder page(String counter) =>
          find.descendant(of: detail, matching: find.text(counter));
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      expect(page('1 / 8'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowLeft);
      expect(page('1 / 8'), findsOneWidget);
      await captureArt(tester, detail, 'inspiration-main-detail');
      await press(LogicalKeyboardKey.arrowRight);
      expect(page('2 / 8'), findsOneWidget);
      await tester.tap(key('inspiration-enlarge-image'));
      await tester.pumpAndSettle();
      final image =
          tester.widget<Image>(key('reference-preview-image')).image
              as FileImage;
      expect(image.file.path, file.path);
      expect(image.scale, 1.0);
      final viewer = find.descendant(
        of: key('reference-image-preview'),
        matching: find.byType(InteractiveViewer),
      );
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(viewer),
          scrollDelta: const Offset(0, -140),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<InteractiveViewer>(viewer)
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        greaterThan(1),
      );
      await press(LogicalKeyboardKey.arrowRight);
      await press(LogicalKeyboardKey.escape);
      expect(key('reference-image-preview'), findsNothing);
      expect(page('2 / 8'), findsOneWidget);
      for (var i = 0; i < 7; i++) {
        await press(LogicalKeyboardKey.arrowRight);
      }
      expect(page('8 / 8'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowLeft);
      expect(page('7 / 8'), findsOneWidget);
      await press(LogicalKeyboardKey.escape);
      await tester.enterText(key('tag-search-character'), '别名1');
      await tester.pumpAndSettle();
      await tester.tap(
        key('inspiration-card-char1'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看提示词'));
      await tester.pumpAndSettle();
      await press(LogicalKeyboardKey.arrowRight);
      expect(page('1 / 1'), findsOneWidget);
      await tester.tap(key('inspiration-detail-select'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<InspirationEntryCard>(key('char1')).selected,
        isTrue,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'category overflow menu and horizontal wheel keep every category reachable and tools fixed',
    (tester) async {
      await mount(tester);
      final viewport = key('inspiration-category-viewport');
      final search = key('tag-search-character');
      final newButton = key('inspiration-new');
      final originalSearch = tester.getRect(search);
      final originalNew = tester.getRect(newButton);
      final originalViewport = tester.getRect(viewport);
      expect(key('inspiration-category-more'), findsNothing);
      final added = <TagCategoryDef>[];
      await tester.runAsync(() async {
        for (var i = 1; i <= 24; i++) {
          added.add(
            await container
                .read(tagLibraryProvider.notifier)
                .addCategory(
                  label: i == 24 ? '带有很长名称的自定义服装分类及造型参考' : '分类 $i',
                  iconName: 'Shirt',
                  layout: TagCardLayout.portrait,
                ),
          );
        }
      });
      await tester.pumpAndSettle();
      final last = key('inspiration-category-${added.last.key.name}');
      final more = key('inspiration-category-more');
      expect(tester.getRect(search), originalSearch);
      expect(tester.getRect(newButton), originalNew);
      expect(tester.getRect(viewport), originalViewport);
      expect(
        find.descendant(of: viewport, matching: find.byType(Scrollbar)),
        findsNothing,
      );
      expect(last, findsNothing);
      await tester.tap(more);
      await tester.pumpAndSettle();
      await captureArt(
        tester,
        key('inspiration.character.mine'),
        'category-more-menu',
      );
      final menuLast = key('inspiration-overflow-${added.last.key.name}');
      await tester.ensureVisible(menuLast);
      await tester.tap(menuLast);
      await tester.pumpAndSettle();
      final longLabel = added.last.label;
      expect(
        find.descendant(of: more, matching: find.text(longLabel)),
        findsOneWidget,
      );
      expect(key('tag-search-${added.last.webId}'), findsOneWidget);

      container
          .read(themeSettingsProvider.notifier)
          .patch(
            (s) => s.copyWith(
              inspirationCategoryBar: InspirationCategoryBarMode.scroll,
            ),
          );
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      expect(more, findsNothing);
      final strip = find.descendant(
        of: viewport,
        matching: find.byType(SingleChildScrollView),
      );
      final controller = tester
          .widget<SingleChildScrollView>(strip)
          .controller!;
      expect(controller.position.axis, Axis.horizontal);
      Future<void> wheel(double delta) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(viewport),
            scrollDelta: Offset(0, delta),
          ),
        );
        await tester.pumpAndSettle();
      }

      await wheel(-10000);
      expect(controller.offset, 0);
      expect(key('inspiration-category-back'), findsNothing);
      expect(key('inspiration-category-forward'), findsOneWidget);
      await tester.tap(key('inspiration-category-character'));
      await tester.pumpAndSettle();
      await captureArt(
        tester,
        key('inspiration.character.mine'),
        'category-horizontal',
      );
      await wheel(76);
      expect(controller.offset, closeTo(76, .01));
      await tester.tap(key('inspiration-category-forward'));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(76));
      await wheel(10000);
      expect(key('inspiration-category-forward'), findsNothing);
      expect(key('inspiration-category-back'), findsOneWidget);
      await tester.tap(last);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(760, 680);
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      expect(tester.getSize(viewport).height, originalViewport.height);
      expect(newButton.hitTestable(), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets('compact toolbar keeps tag and codex searches and filters', (
    tester,
  ) async {
    await mount(tester);
    final search = key('tag-search-character');
    await tester.enterText(search, '别名0');
    await tester.tap(find.widgetWithText(ChoiceChip, '白发'));
    await tester.pumpAndSettle();
    await tester.tap(key('inspiration-category-codex'));
    await tester.pumpAndSettle();
    final button = key('codex-picker-button');
    final query = key('desktop-codex-search');
    final draw = key('codex-main-draw-toggle');
    final manager = find.byTooltip('管理类别');
    final fieldRect = tester.getRect(query);
    expect(tester.getCenter(manager).dy, closeTo(fieldRect.center.dy, 1));
    expect(tester.getRect(manager).right, lessThan(fieldRect.left));
    expect(fieldRect.right, lessThan(tester.getRect(draw).left));
    expect(tester.getCenter(draw).dy, closeTo(fieldRect.center.dy, 1));
    expect(fieldRect.bottom, lessThan(tester.getRect(button).top));
    expect(
      find.descendant(of: draw, matching: find.text('随机灵感')),
      findsOneWidget,
    );

    await captureDesktop(tester, capture, 'codex-main-search-header');
    await tester.enterText(query, 'sunset');
    await tester.pump(const Duration(milliseconds: 300));
    expect(key('desktop-codex-card-sea'), findsOneWidget);
    expect(key('desktop-codex-card-forest'), findsNothing);
    await tester.runAsync(() => container.read(codexHistoryProvider.future));
    await tester.tap(draw);
    await tester.pumpAndSettle();
    expect(query.hitTestable(), findsOneWidget);
    expect(find.text('1 候选'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(tester.widget<TextField>(query).focusNode!.hasFocus, isTrue);
    await tester.enterText(query, 'missing');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('0 候选'), findsOneWidget);
    await tester.enterText(query, 'sunset');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(key('codex-random-history'));
    await tester.pumpAndSettle();
    expect(query.hitTestable(), findsOneWidget);
    await tester.tap(draw);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(query).controller!.text, 'sunset');
    final anchor = tester.getRect(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(key('desktop-popover')).top,
      closeTo(anchor.bottom + 8, 1),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(740, 700);
    await tester.pumpAndSettle();
    expect(button.hitTestable(), findsOneWidget);
    expect(query.hitTestable(), findsOneWidget);
    expect(tester.getRect(query).bottom, lessThan(tester.getRect(button).top));
    await tester.tap(key('codex-view-grouped'));
    await tester.pumpAndSettle();
    expect(key('codex-grouped-gallery'), findsOneWidget);
    await tester.ensureVisible(key('inspiration-category-character'));
    await tester.pumpAndSettle();
    await tester.tap(key('inspiration-category-character'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, '别名0');
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '白发')).selected,
      isTrue,
    );
    expect(key('inspiration-card-char0'), findsOneWidget);
    expect(key('inspiration-card-char1'), findsNothing);
    expect(query, findsNothing);
    await tester.ensureVisible(key('inspiration-category-codex'));
    await tester.pumpAndSettle();
    await tester.tap(key('inspiration-category-codex'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(query).controller!.text, 'sunset');
    expect(key('codex-grouped-gallery'), findsOneWidget);
    expect(key('desktop-codex-card-sea'), findsOneWidget);
    expect(key('desktop-codex-card-forest'), findsNothing);
    await finish(tester);
  });

  testWidgets(
    'new and edit actions open one dismissible editor; selection still imports to creation',
    (tester) async {
      await mount(tester);
      final create = tester
          .widget<FilledButton>(key('inspiration-new'))
          .onPressed!;
      create();
      create();
      await tester.pumpAndSettle();
      expect(key('tag-editor-dialog'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭编辑器'));
      await tester.pumpAndSettle();
      expect(key('tag-editor-dialog'), findsNothing);
      await tester.tap(
        key('inspiration-card-char0'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      expect(key('tag-editor-dialog'), findsOneWidget);
      expect(find.widgetWithText(TextField, '白发少女'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(key('inspiration-select-char0'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<InspirationEntryCard>(key('char0')).selected,
        isTrue,
      );
      await tester.tap(find.text('主提示词'));
      // Selection clears after the usage record is saved. Wait for that
      // observable completion, rather than assuming disk I/O takes <150 ms.
      for (
        var i = 0;
        i < 100 && key('desktop-inspiration-selection').evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      final imported = container
          .read(generateProvider)
          .sections
          .where((s) => !s.isMain)
          .single;
      expect(imported.name, '白发少女');
      expect(imported.positive, contains('white hair'));
      expect(
        tester.widget<InspirationEntryCard>(key('char0')).selected,
        isFalse,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'right click operates on the pointed card and the bottom buttons operate on the selection',
    (tester) async {
      await mount(tester);
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(key('inspiration-select-char0'));
      await tap(key('inspiration-select-char1'));
      final bar = key('desktop-inspiration-selection');
      expect(tester.getSize(bar).height, lessThan(80));
      final card = key('inspiration-card-char2');
      final point = tester.getTopLeft(card) + const Offset(35, 45);
      final mouse = await tester.startGesture(
        point,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await mouse.up();
      await tester.pumpAndSettle();
      final items = find.byType(PopupMenuItem<InspirationEntryAction>);
      expect(items, findsNWidgets(3));
      await captureDesktop(tester, capture, 'inspiration-cursor-menu');
      expect(
        find.widgetWithText(PopupMenuItem<InspirationEntryAction>, '编辑'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(PopupMenuItem<InspirationEntryAction>, '复制提示词'),
        findsOneWidget,
      );
      expect((tester.getTopLeft(items.first) - point).distance, lessThan(20));
      await tap(
        find.widgetWithText(PopupMenuItem<InspirationEntryAction>, '查看提示词'),
      );
      expect(
        find.descendant(
          of: key('inspiration-prompt-detail'),
          matching: find.textContaining('purple hair'),
        ),
        findsWidgets,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester.widget<InspirationEntryCard>(key('char0')).selected,
        isTrue,
      );
      expect(
        tester.widget<InspirationEntryCard>(key('char1')).selected,
        isTrue,
      );
      expect(
        tester.widget<InspirationEntryCard>(key('char2')).selected,
        isFalse,
      );
      expect(key('inspiration-selection-menu'), findsNothing);
      await tap(key('inspiration-selection-delete'));
      await tap(find.text('取消'));
      expect(
        container.read(tagLibraryProvider).requireValue.entries.length,
        entries.length,
      );
      await tap(key('inspiration-selection-tag'));
      expect(find.text('添加标签'), findsOneWidget);
      await captureDesktop(tester, capture, 'inspiration-selection-tags');
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(ActionChip, '白发'));
        await tester.pumpAndSettle();
      });
      await tester.pumpAndSettle();
      expect(
        container
            .read(tagLibraryProvider)
            .requireValue
            .entries
            .firstWhere((e) => e.id == 'char1')
            .tags,
        contains('白发'),
      );
      expect(
        container
            .read(tagLibraryProvider)
            .requireValue
            .entries
            .firstWhere((e) => e.id == 'char2')
            .tags,
        isEmpty,
      );
      await pumpUntil(
        tester,
        () =>
            tester
                .widget<TextButton>(key('inspiration-selection-tag'))
                .onPressed !=
            null,
      );
      await tap(find.descendant(of: bar, matching: find.text('取消选择')));
      expect(bar, findsNothing);
      await finish(tester);
    },
  );

  testWidgets('tag sheet can still collect and tag in one write', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(key('inspiration-scope-public'));
    await tester.pumpAndSettle();
    await tester.tap(key('inspiration-reveal-pub_cat'));
    await tester.pumpAndSettle();
    await tester.tap(key('inspiration-select-pub_cat'));
    await tester.pumpAndSettle();
    await tester.tap(key('inspiration-selection-tag'));
    await tester.pumpAndSettle();
    await tester.tap(key('inspiration-collect-tag'));
    final sheet = find.byType(BottomSheet);
    await tester.enterText(
      find.descendant(of: sheet, matching: find.byType(TextField)),
      'group',
    );
    await tester.tap(find.descendant(of: sheet, matching: find.text('使用')));
    await pumpUntil(
      tester,
      () => container
          .read(tagLibraryProvider)
          .requireValue
          .entries
          .any((e) => e.isFavorite && e.tags.contains('group')),
    );
    await finish(tester);
  });

  testWidgets(
    'public batch tags persist privately without collecting the card',
    (tester) async {
      await mount(tester);
      await tester.tap(key('inspiration-scope-public'));
      await tester.pumpAndSettle();
      await tester.tap(key('inspiration-reveal-pub_cat'));
      await tester.pumpAndSettle();
      await tester.tap(key('inspiration-select-pub_cat'));
      await tester.pumpAndSettle();
      expect(key('inspiration-selection-delete'), findsNothing);
      await tester.tap(key('inspiration-selection-tag'));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      await tester.enterText(
        find.descendant(of: sheet, matching: find.byType(TextField)),
        '日落',
      );
      await tester.tap(find.descendant(of: sheet, matching: find.text('使用')));
      await pumpUntil(
        tester,
        () => tester
            .widget<InspirationEntryCard>(key('pub_cat'))
            .entry
            .tags
            .contains('日落'),
      );
      final library = container.read(tagLibraryProvider.notifier);
      await pumpUntilComplete(tester, library.settled);
      container.invalidate(tagLibraryProvider);
      await pumpUntilComplete(
        tester,
        container.read(tagLibraryProvider.future),
      );
      final entry = tester.widget<InspirationEntryCard>(key('pub_cat')).entry;
      expect(entry.tags, contains('日落'));
      expect(entry.isFavorite, isFalse);
      expect(
        container.read(tagLibraryProvider).requireValue.entries.length,
        entries.length,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'public collection appears under My favorites and search survives scope changes',
    (tester) async {
      await mount(tester);
      await tester.tap(key('inspiration-scope-public'));
      await tester.pumpAndSettle();
      expect(key('inspiration-card-pub_cat'), findsOneWidget);
      await tester.tap(
        key('inspiration-card-pub_cat'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看提示词'));
      await tester.pumpAndSettle();
      final dialog = key('inspiration-prompt-detail');
      expect(
        find.descendant(of: dialog, matching: key('inspiration-enlarge-image')),
        findsNothing,
      );
      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.widgetWithText(FilledButton, '点击显示原图'),
        ),
      );
      await tester.pumpAndSettle();
      expect(key('inspiration-enlarge-image').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.enterText(key('tag-search-character'), '公共猫娘');
      await tester.pumpAndSettle();
      await tester.tap(key('inspiration-star-pub_cat'));
      await tester.pumpAndSettle();
      await pumpUntilComplete(
        tester,
        container.read(tagLibraryProvider.notifier).settled,
      );
      await pumpUntil(
        tester,
        () => container
            .read(tagLibraryProvider)
            .requireValue
            .entries
            .any((e) => e.publicId == 'cat' && e.isFavorite),
        reason: 'Collection must finish its file write before cleanup',
      );
      expect(
        tester.widget<IconButton>(key('inspiration-star-pub_cat')).icon,
        isA<Icon>().having((icon) => icon.icon, 'starred', Icons.star_rounded),
      );
      await tester.tap(key('inspiration-scope-mine'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '收藏'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('tag-search-character')).controller!.text,
        '公共猫娘',
      );
      expect(find.text('公共猫娘'), findsWidgets);
      expect(
        container
            .read(tagLibraryProvider)
            .value!
            .entries
            .where((e) => e.publicId == 'cat')
            .length,
        1,
      );
      await tester.tap(key('inspiration-scope-public'));
      await tester.pumpAndSettle();
      await tester.tap(key('inspiration-star-pub_cat'));
      await tester.pumpAndSettle();
      await pumpUntil(
        tester,
        () => !container
            .read(tagLibraryProvider)
            .requireValue
            .entries
            .singleWhere((e) => e.publicId == 'cat')
            .isFavorite,
      );
      expect(key('inspiration-card-pub_cat'), findsNothing);
      await pumpUntilComplete(
        tester,
        container.read(tagLibraryProvider.notifier).settled,
      );
      await finish(tester);
    },
  );
}
