import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/desktop/desktop_gallery_browser.dart';
import 'package:plana_app/features/desktop/desktop_gallery_page.dart';
import 'package:plana_app/features/desktop/desktop_library_state.dart';
import 'package:plana_app/features/gallery/albums/album_state.dart';
import 'package:plana_app/features/gallery/albums/album_models.dart';
import 'package:plana_app/features/gallery/gallery_groups.dart';
import 'package:plana_app/features/gallery/gallery_search.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/widgets/gallery_image_tile.dart';
import 'support/desktop_capture.dart';

class _Gallery extends GalleryNotifier {
  _Gallery(this.images);
  final List<ResultImage> images;
  @override
  GalleryState build() =>
      GalleryState(results: images, selectedId: images.first.id);
}

class _Search extends GallerySearchNotifier {
  @override
  GallerySearchState build() => const GallerySearchState(
    byId: {
      'sample0': (
        model: 'NAI 4.5 Full',
        text: 'cat, outdoors',
        ids: [],
        cards: [],
        folds: [],
      ),
      'sample1': (
        model: 'NAI 4 Curated',
        text: 'cat, indoors',
        ids: [],
        cards: [],
        folds: [],
      ),
      'sample2': (
        model: 'NAI 4.5 Full',
        text: 'landscape, outdoors',
        ids: [],
        cards: [],
        folds: [],
      ),
    },
  );
}

class _Picker extends FilePicker {
  String? path;
  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => path;
}

class _Characters extends GalleryCharTags {
  @override
  Future<Map<String, List<GroupTag>>> build() async => {
    'sample0': [(key: 'cat', label: '猫猫')],
    'sample1': [(key: 'cat', label: '猫猫')],
  };
}

class _CountingAlbums extends AlbumsData {
  _CountingAlbums()
    : super(
        albums: [
          for (var i = 0; i < 6; i++)
            GalleryAlbum(id: 'empty$i', name: 'Empty $i', createdAt: 1),
        ],
      );
  int membershipChecks = 0;
  int membershipLookups = 0;

  @override
  bool contains(String? albumId, String imageId) {
    membershipChecks++;
    return super.contains(albumId, imageId);
  }

  @override
  Set<String> ofImage(String imageId) {
    membershipLookups++;
    return super.ofImage(imageId);
  }
}

class _Albums extends AlbumsNotifier {
  _Albums(this.data);
  final AlbumsData data;
  @override
  AlbumsData build() => data;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late AppStores stores;
  late ProviderContainer container;
  late Directory output;
  late _Picker picker;
  late List<ResultImage> images;
  var disposed = false;
  setUp(() {
    disposed = false;
    stores = AppStores.ephemeral();
    output = Directory.systemTemp.createTempSync('plana_library_browser_');
    picker = _Picker()..path = output.path;
    FilePicker.platform = picker;
    images = [
      for (var i = 0; i < 3; i++)
        ResultImage(
          id: 'sample$i',
          width: 80,
          height: 120,
          seed: 100 + i,
          createdAt: DateTime.now()
              .subtract(Duration(days: i))
              .millisecondsSinceEpoch,
          bytes: Uint8List.fromList(
            img.encodePng(img.Image(width: 80, height: 120)),
          ),
        ),
    ];
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        galleryProvider.overrideWith(() => _Gallery(images)),
        gallerySearchProvider.overrideWith(_Search.new),
        galleryCharTagsProvider.overrideWith(_Characters.new),
      ],
    );
    container.read(desktopLibraryProvider.notifier).choose(null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('gal'),
      (_) async => throw StateError('Desktop must not export to phone gallery'),
    );
  });
  tearDown(() {
    stores.flushNow();
    if (!disposed) container.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('gal'),
      null,
    );
    output.deleteSync(recursive: true);
  });
  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> mount(
    WidgetTester tester, {
    Widget child = const DesktopGalleryBrowser(),
  }) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> settleIo(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pumpAndSettle();
  }

  Future<void> waitForIo(
    WidgetTester tester,
    bool Function() ready,
    String reason,
  ) async {
    for (var i = 0; i < 600 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue, reason: reason);
    // Only settle route animations after the actual I/O-dependent state is
    // ready. A file appearing or a quiet frame does not mean export is done.
    await tester.pumpAndSettle();
  }

  bool exportFinished(WidgetTester tester) =>
      key('gallery-export-dialog').evaluate().isEmpty &&
      key('gallery-batch-export').evaluate().isNotEmpty &&
      tester.widget<FilledButton>(key('gallery-batch-export')).onPressed !=
          null;

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    stores.flushNow();
    var done = false;
    unawaited(
      Future.wait([
        stores.gallery.idle,
        stores.albums.idle,
      ]).then((_) => done = true),
    );
    for (var i = 0; i < 100 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(done, isTrue);
    await tester.pump();
    container.dispose();
    disposed = true;
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  Future<void> openAll(WidgetTester tester) async {
    await tester.tap(key('desktop-library-card-all'));
    await tester.pumpAndSettle();
  }

  Future<void> holdImage(WidgetTester tester, String id) async {
    final tile = key('desktop-image-$id');
    await tester.ensureVisible(tile);
    final press = await tester.startGesture(
      tester.getCenter(tile),
      kind: PointerDeviceKind.mouse,
    );
    await press.moveBy(const Offset(5, 0));
    await tester.pump();
    await press.up();
    await tester.pumpAndSettle();
  }

  testWidgets('offscreen dates keep their extent without mounting images', (
    tester,
  ) async {
    final pixels = images.first.bytes;
    images = [
      for (var i = 0; i < 100; i++)
        ResultImage(
          id: 'day$i',
          width: i.isEven ? 80 : 120,
          height: 100,
          seed: i,
          createdAt: DateTime(2026, 5, 20 - i, 12).millisecondsSinceEpoch,
          bytes: pixels,
        ),
    ];
    await mount(tester);
    await openAll(tester);
    final tiles = find.byType(GalleryImageTile, skipOffstage: false);
    expect(tiles.evaluate().length, lessThan(20));
    final first = key('desktop-image-day0');
    final last = key('desktop-image-day99');
    expect(first, findsOneWidget);
    expect(last, findsNothing);
    final scroll = Scrollable.of(tester.element(first)).position;
    final extent = scroll.maxScrollExtent;
    expect(extent, greaterThan(scroll.viewportDimension * 10));
    for (final fraction in [0.5, 1.0, 0.0]) {
      scroll.jumpTo(extent * fraction);
      await tester.pumpAndSettle();
      expect(scroll.maxScrollExtent, closeTo(extent, 0.01));
      expect(tiles.evaluate().length, inInclusiveRange(1, 19));
      expect(first, fraction == 0 ? findsOneWidget : findsNothing);
      expect(last, fraction == 1 ? findsOneWidget : findsNothing);
    }
    await finish(tester);
  });

  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    testWidgets(
      '${kind.name} selection starts with its pointer gesture and release never opens the image',
      (tester) async {
        await mount(tester);
        await openAll(tester);
        expect(find.text('多选'), findsNothing);
        final selected = container.read(galleryProvider).selectedId;
        final tile = key('desktop-image-sample0');
        final press = await tester.startGesture(
          tester.getCenter(tile),
          kind: kind,
        );
        expect(tester.widget<GalleryImageTile>(tile).selecting, isFalse);
        expect(key('desktop-image-viewer'), findsNothing);
        if (kind == PointerDeviceKind.touch) {
          await tester.pump(const Duration(milliseconds: 199));
          expect(tester.widget<GalleryImageTile>(tile).selecting, isFalse);
          await tester.pump(const Duration(milliseconds: 2));
        } else {
          await press.moveBy(const Offset(5, 0));
          await tester.pump();
        }
        expect(tester.widget<GalleryImageTile>(tile).selecting, isTrue);
        expect(tester.widget<GalleryImageTile>(tile).picked, isTrue);
        expect(find.text('已选 1 张'), findsOneWidget);
        await press.up();
        await tester.pumpAndSettle();
        expect(find.text('已选 1 张'), findsOneWidget);
        expect(key('desktop-image-viewer'), findsNothing);
        await tester.tap(key('desktop-image-sample1'));
        await tester.pumpAndSettle();
        expect(find.text('已选 2 张'), findsOneWidget);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(find.text('已选 1 张'), findsOneWidget);
        await tester.tap(find.text('全选').first);
        await tester.pumpAndSettle();
        expect(find.text('已选 3 张'), findsOneWidget);
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        expect(tester.widget<GalleryImageTile>(tile).selecting, isFalse);
        expect(find.text('多选'), findsNothing);
        expect(container.read(galleryProvider).selectedId, selected);
        await finish(tester);
      },
    );
  }

  testWidgets(
    'Escape exits gallery selection with search focus and clears picks',
    (tester) async {
      await mount(tester);
      await openAll(tester);
      await holdImage(tester, 'sample0');
      await tester.tap(key('desktop-image-sample1'));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 张'), findsOneWidget);
      await tester.tap(key('desktop-gallery-search'));
      await tester.pump();
      expect(
        tester
            .widget<TextField>(key('desktop-gallery-search'))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 '), findsNothing);
      expect(key('gallery-batch-export'), findsNothing);
      expect(key('desktop-gallery-grid'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('desktop-gallery-grid'), findsOneWidget);
      expect(container.read(desktopGalleryLocationProvider).overview, isFalse);
      await holdImage(tester, 'sample1');
      expect(find.text('已选 1 张'), findsOneWidget);
      expect(
        tester.widget<GalleryImageTile>(key('desktop-image-sample0')).picked,
        isFalse,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'Escape cancels the first gallery sweep before exiting selection',
    (tester) async {
      await mount(tester);
      await openAll(tester);
      // Portrait rows are taller now; session scroll restoration may leave the
      // first tile above the viewport after the preceding independent test.
      await tester.ensureVisible(key('desktop-image-sample0'));
      await tester.pumpAndSettle();
      final press = await tester.startGesture(
        tester.getCenter(key('desktop-image-sample0')),
        kind: PointerDeviceKind.mouse,
      );
      await press.moveBy(const Offset(5, 0));
      await tester.pump();
      expect(find.text('已选 1 张'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 '), findsNothing);
      await press.moveTo(tester.getCenter(key('desktop-image-sample1')));
      await tester.pump();
      await press.up();
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 '), findsNothing);
      expect(key('desktop-gallery-grid'), findsOneWidget);
      expect(key('desktop-image-viewer'), findsNothing);
      expect(container.read(galleryProvider).selectedId, 'sample0');
      await finish(tester);
    },
  );

  testWidgets(
    'Escape respects gallery export options without clearing selection',
    (tester) async {
      await mount(tester);
      await openAll(tester);
      await holdImage(tester, 'sample0');
      await tester.tap(key('gallery-batch-export'));
      await tester.pumpAndSettle();
      expect(key('gallery-export-dialog'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      // Export options deliberately disable barrier/Escape dismissal.
      expect(key('gallery-export-dialog'), findsOneWidget);
      expect(find.text('已选 1 张'), findsOneWidget);
      expect(
        tester.widget<GalleryImageTile>(key('desktop-image-sample0')).picked,
        isTrue,
      );
      await tester.tap(
        find.descendant(
          of: key('gallery-export-dialog'),
          matching: find.text('取消'),
        ),
      );
      await tester.pumpAndSettle();
      expect(key('gallery-export-dialog'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.textContaining('已选 '), findsNothing);
      expect(key('desktop-gallery-grid'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'empty album covers share a cached summary across search changes',
    (tester) async {
      container.dispose();
      final data = _CountingAlbums();
      final pixel = Uint8List.fromList(
        img.encodePng(img.Image(width: 1, height: 1)),
      );
      images = [
        for (var i = 0; i < 128; i++)
          ResultImage(id: 'many$i', width: 1, height: 1, seed: i, bytes: pixel),
      ];
      container = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(true),
          galleryProvider.overrideWith(() => _Gallery(images)),
          albumsProvider.overrideWith(() => _Albums(data)),
        ],
      );
      await mount(tester);
      expect(
        find.text('0 张作品'),
        findsNWidgets(9),
      ); // Six albums and three fixed entries.
      expect(find.text('128 张作品'), findsOneWidget);
      expect(data.membershipChecks, 0);
      expect(data.membershipLookups, images.length);

      await tester.enterText(key('desktop-gallery-search'), 'Empty');
      await tester.pumpAndSettle();
      expect(find.text('0 张作品'), findsNWidgets(9));
      expect(data.membershipChecks, 0);
      expect(
        data.membershipLookups,
        images.length,
        reason: 'Changing search must reuse the existing counts and covers',
      );
      await finish(tester);
    },
  );

  Future<({String album, List<String> ids})> makeGroupSet(
    WidgetTester t,
  ) async {
    final a = container.read(albumsProvider.notifier);
    final names = [
      '角色立绘',
      '灵感收集',
      'OC 设定集',
      '画风实验',
      '背景与风景',
      '生日贺图',
      '双人互动',
      '服装草稿',
      '水彩习作',
      '壁纸横图',
      '头像裁剪',
      '节日限定',
      '漫画分镜',
      '旅行记录',
      '示例组',
    ];
    await t.runAsync(() async {
      for (final name in names.reversed) {
        await a.createGroup(name);
      }
      final groups = container.read(albumsProvider).groups;
      await a.setGroupPinned(groups.first.id, true);
      await a.setGroupPinned(groups[1].id, true);
      for (final (i, name) in [
        '光影练习',
        '小镇的傍晚',
        '凉夏日常',
        '雨后场景设定',
        '构图测试',
        '季节贺图',
        '待整理散图',
      ].indexed) {
        await a.create(name, groupId: i == 6 ? null : groups[i].id);
      }
    });
    final data = container.read(albumsProvider);
    return (
      album: data.albums.first.id,
      ids: data.groups.map((g) => g.id).toList(),
    );
  }

  Future<TestGesture> dragAlbum(
    WidgetTester t,
    String id,
    Finder target,
  ) async {
    final start = t.getCenter(key('desktop-library-card-$id'));
    final position = t.getCenter(target);
    final gesture = await t.startGesture(start, kind: PointerDeviceKind.mouse);
    await gesture.moveBy(const Offset(25, 0));
    await t.pump();
    await gesture.moveTo(position);
    await t.pump();
    return gesture;
  }

  testWidgets(
    'Z11 new albums inherit the filter and only the badge opens the move dialog',
    (t) async {
      final store = container.read(albumsProvider.notifier);
      final group = (await t.runAsync(() => store.createGroup('水彩')))!;
      await mount(t);
      await t.tap(key('album-group-$group'));
      await t.pumpAndSettle();
      await t.tap(key('desktop-gallery-create'));
      await t.pumpAndSettle();
      await t.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '春日',
      );
      await t.tap(find.text('保存'));
      await waitForIo(
        t,
        () =>
            container.read(albumsProvider).albums.isNotEmpty &&
            !container.read(desktopGalleryLocationProvider).overview,
        'album is created in the selected group',
      );
      final first = container.read(albumsProvider).albums.single;
      expect(first.groupId, group);
      container
          .read(desktopGalleryLocationProvider.notifier)
          .open(null, overview: true);
      await t.pumpAndSettle();
      await t.tap(
        key('desktop-library-card-${first.id}'),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      expect(key('desktop-library-group'), findsNothing);
      expect(key('desktop-library-rename'), findsOneWidget);
      expect(key('desktop-library-cover'), findsOneWidget);
      expect(key('desktop-library-delete'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await t.tap(key('album-badge-${first.id}'));
      await t.pumpAndSettle();
      expect(key('album-move-dialog'), findsOneWidget);
      await t.tap(key('move-option-$group'));
      await t.pumpAndSettle();
      expect(container.read(albumsProvider).album(first.id)!.groupId, group);
      await finish(t);
    },
  );

  testWidgets('create and rename albums only truncate committed graphemes', (
    t,
  ) async {
    await mount(t);
    final dialog = find.byType(AlertDialog);
    final field = find.descendant(of: dialog, matching: find.byType(TextField));
    final prefix = '春' * 39;
    Future<void> typeName(String last) async {
      await t.pumpAndSettle();
      await t.showKeyboard(field);
      final c = t.widget<TextField>(field).controller!;
      void update(String tail, {bool composing = false}) {
        final text = '$prefix$tail';
        t.testTextInput.updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
            composing: composing
                ? TextRange(start: prefix.length, end: text.length)
                : TextRange.empty,
          ),
        );
      }

      const spelling = "tian'kong'wan'xia";
      update(spelling, composing: true);
      await t.pump();
      expect(c.value.composing.textInside(c.text), spelling);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      update('$last晚霞', composing: true);
      await t.pump();
      expect(c.text, '$prefix$last晚霞');
      update('$last晚霞');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(dialog, findsOneWidget);
      expect(c.text, '$prefix$last');
      expect(c.selection.baseOffset, c.text.length);
      update('${last}pinyin', composing: true);
      await t.pump();
      expect(c.text, '$prefix${last}pinyin');
      update('$last多余');
      await t.pump();
      expect(c.text, '$prefix$last');
      await t.tap(find.text('保存'));
    }

    await t.tap(key('desktop-gallery-create'));
    await typeName('天');
    await waitForIo(
      t,
      () =>
          container.read(albumsProvider).albums.isNotEmpty &&
          !container.read(desktopGalleryLocationProvider).overview,
      'album saved',
    );
    final album = container.read(albumsProvider).albums.single;
    expect(album.name, '$prefix天');
    container
        .read(desktopGalleryLocationProvider.notifier)
        .open(null, overview: true);
    await t.pumpAndSettle();
    await t.tap(
      key('desktop-library-card-${album.id}'),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await t.pumpAndSettle();
    await t.tap(key('desktop-library-rename'));
    await typeName('🐈‍⬛');
    await waitForIo(
      t,
      () =>
          container.read(albumsProvider).album(album.id)?.name == '$prefix🐈‍⬛',
      'renamed album keeps the final emoji',
    );
    await finish(t);
  });

  testWidgets('Z11 responsive layout and gallery screenshots', (t) async {
    final (:album, :ids) = await makeGroupSet(t);
    final capture = GlobalKey();
    final data = container.read(albumsProvider);
    final a = container.read(albumsProvider.notifier);
    final galleryScreens = Platform.environment['PLANA_DESKTOP_CAPTURE'] == '1';
    if (galleryScreens) {
      await t.runAsync(() async {
        await loadDesktopCaptureFonts();
        for (final (i, id) in <String?>[
          null,
          ...data.albums.map((a) => a.id),
        ].indexed) {
          await a.setCover(
            id,
            await File('assets/workshop/covers/${i + 1}.webp').readAsBytes(),
          );
          if (id != null) await a.organize({'sample${i % 3}'}, {id});
        }
      });
    }
    final theme = AppTheme.light(const Color(0xffac4066));
    final scaled = ValueNotifier<double>(1);
    addTearDown(scaled.dispose);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1380, 910);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
            ),
            builder: (ctx, child) => ValueListenableBuilder<double>(
              valueListenable: scaled,
              builder: (ctx, v, _) => MediaQuery(
                data: MediaQuery.of(
                  ctx,
                ).copyWith(textScaler: TextScaler.linear(v)),
                child: child!,
              ),
            ),
            home: const Scaffold(body: DesktopGalleryBrowser()),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    if (galleryScreens) await settleIo(t);
    void expectOutlined(String name) {
      final field = t.widget<TextField>(
        find.descendant(
          of: key(name),
          matching: find.byType(TextField),
          matchRoot: true,
        ),
      );
      expect(field.decoration!.enabledBorder, isA<OutlineInputBorder>());
      expect(field.decoration!.focusedBorder, isA<OutlineInputBorder>());
    }

    expectOutlined('desktop-gallery-search');
    final firstCard = key('desktop-library-card-all');
    final before = t.getRect(firstCard);
    await captureDesktop(t, capture, 'z11-rail');
    await t.tap(key('album-groups-overview'));
    await t.pumpAndSettle();
    expectOutlined('gallery-filter-groups');
    expect(t.getRect(firstCard), before);
    expect(t.getRect(key('album-overview-panel')).overlaps(before), isTrue);
    await captureDesktop(t, capture, 'z11-panel');
    await t.tap(key('album-groups-overview'));
    await t.pumpAndSettle();
    await t.tap(key('album-badge-$album'));
    await t.pumpAndSettle();
    expectOutlined('move-group-search');
    expectOutlined('move-group-new');
    await captureDesktop(t, capture, 'z11-move');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    container
        .read(themeSettingsProvider.notifier)
        .patch((s) => s.copyWith(galleryGroupSidebar: true));
    await t.pumpAndSettle();
    expect(key('sidebar-group-${ids.first}'), findsOneWidget);
    expect(key('sidebar-create-group'), findsNothing);
    expect(key('desktop-gallery-create-group'), findsOneWidget);
    expectOutlined('gallery-filter-groups');
    await captureDesktop(t, capture, 'z11-sidebar');
    await t.tap(key('desktop-gallery-create-group'));
    await t.pumpAndSettle();
    expectOutlined('album-group-name');
    expect(
      t.getTopLeft(key('group-swatch-0')).dy,
      t.getTopLeft(key('group-swatch-7')).dy,
    );
    await t.enterText(key('album-group-name'), '春日旅行');
    await t.pumpAndSettle();
    await captureDesktop(t, capture, 'z11-create');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    for (final size in [
      const Size(1024, 740),
      const Size(700, 680),
      const Size(610, 620),
    ]) {
      scaled.value = 1.35;
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }
    expect(key('album-groups-overview'), findsOneWidget);
    await t.tap(key('album-groups-overview'));
    await t.pumpAndSettle();
    expect(key('album-overview-panel'), findsOneWidget);
    final secondRow = key('overview-group-${ids[2]}');
    expect(secondRow.hitTestable(), findsOneWidget);
    expect(
      t.getBottomLeft(secondRow).dy,
      lessThan(t.getBottomLeft(key('album-overview-panel')).dy),
    );
    await captureDesktop(t, capture, 'z11-narrow-panel');
    await t.tap(key('gallery-filter-groups'));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(key('album-overview-panel'), findsNothing);
    final badge = key('album-badge-$album');
    await t.ensureVisible(badge);
    await t.pumpAndSettle();
    await t.tap(badge);
    await t.pumpAndSettle();
    expect(key('album-move-dialog'), findsOneWidget);
    await captureDesktop(t, capture, 'z11-narrow-move');
    await finish(t);
  });

  testWidgets(
    'Z11 floating panel protects covered slots and allows drags from visible rows',
    (t) async {
      final (:album, :ids) = await makeGroupSet(t);
      await mount(t);
      final data = container.read(albumsProvider);
      final toggle = key('album-groups-overview');
      final panel = key('album-overview-panel');
      final pointer = await dragAlbum(t, album, toggle);
      await t.pump(const Duration(milliseconds: 500));
      await pointer.moveTo(t.getCenter(key('gallery-filter-groups')));
      await t.pump();
      await pointer.up();
      await settleIo(t);
      expect(container.read(albumsProvider).overviewOrder, data.overviewOrder);
      expect(
        container.read(albumsProvider).album(album)!.groupId,
        data.album(album)!.groupId,
      );
      expect(panel, findsOneWidget);
      await t.tap(key('desktop-gallery-search'));
      await t.pumpAndSettle();
      expect(panel, findsNothing);
      await t.tap(toggle);
      await t.pumpAndSettle();
      final lower = data.albums.last.id;
      final card = key('desktop-library-card-$lower');
      expect(t.getCenter(card).dy, greaterThan(t.getBottomLeft(panel).dy));
      final into = await dragAlbum(t, lower, key('overview-group-${ids.last}'));
      await into.up();
      await waitForIo(
        t,
        () => container.read(albumsProvider).album(lower)!.groupId == ids.last,
        'a card below the panel can be dragged directly into a group',
      );
      expect(panel, findsNothing);
      expect(container.read(albumsProvider).overviewOrder, data.overviewOrder);
      await finish(t);
    },
  );

  testWidgets(
    'Z11 overview opens on drag, assigns without reordering and supports pinning',
    (t) async {
      final (:album, :ids) = await makeGroupSet(t);
      await mount(t);
      final initial = container.read(albumsProvider).overviewOrder;
      final overview = key('album-groups-overview');
      expect(key('album-group-forward'), findsOneWidget);
      await t.tap(key('album-group-forward'));
      await t.pumpAndSettle();
      expect(key('album-group-back'), findsOneWidget);
      await t.tap(overview);
      await t.pumpAndSettle();
      await t.tap(key('overview-group-${ids.last}'));
      await t.pumpAndSettle();
      expect(key('album-group-${ids.last}').hitTestable(), findsOneWidget);
      await t.tap(key('album-filter-all'));
      await t.pumpAndSettle();
      final pointer = await dragAlbum(t, album, overview);
      await t.pump(const Duration(milliseconds: 500));
      final last = ids.last;
      final target = key('overview-group-$last');
      expect(target, findsOneWidget);
      await pointer.moveTo(t.getCenter(target));
      await t.pump();
      await pointer.up();
      await waitForIo(
        t,
        () => container.read(albumsProvider).album(album)?.groupId == last,
        'drop should change group',
      );
      expect(container.read(albumsProvider).overviewOrder, initial);
      expect(key('album-overview-panel'), findsNothing);
      await t.tap(overview);
      await t.pumpAndSettle();
      await t.enterText(key('gallery-filter-groups'), '示例');
      await t.pumpAndSettle();
      expect(key('overview-group-${ids.first}'), findsNothing);
      await t.tap(key('overview-pin-$last'));
      await waitForIo(
        t,
        () => container.read(albumsProvider).group(last)!.pinned,
        'star must pin a group',
      );
      final data = container.read(albumsProvider);
      expect(data.displayGroups[2].id, last);
      expect(data.groups.last.id, last);
      final restored = AlbumsData.fromJson(data.toJson());
      expect(restored.displayGroups[2].id, last);
      expect(restored.group(last)!.pinned, isTrue);
      await t.tap(target);
      await t.pumpAndSettle();
      expect(key('desktop-library-card-$album'), findsOneWidget);
      expect(key('desktop-library-card-all'), findsNothing);
      expect(key('album-overview-panel'), findsNothing);
      await t.tap(key('album-group-members'));
      await t.pumpAndSettle();
      final other = data.albums[1];
      await t.tap(key('group-member-$album'));
      await t.tap(key('group-member-${other.id}'));
      await t.tap(key('group-members-save'));
      await waitForIo(
        t,
        () => container.read(albumsProvider).album(other.id)?.groupId == last,
        'batch membership should be saved',
      );
      expect(container.read(albumsProvider).album(album)!.groupId, isNull);
      expect(
        container.read(albumsProvider).album(data.albums.last.id)!.groupId,
        ids.first,
      );
      await t.pump(const Duration(seconds: 5));
      await finish(t);
    },
  );

  testWidgets(
    'Z11 directory filter, drag, ungroup, collapse and fixed gallery safety',
    (t) async {
      final (:album, :ids) = await makeGroupSet(t);
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(galleryGroupSidebar: true));
      await mount(t);
      expect(key('album-group-sidebar'), findsOneWidget);
      await t.enterText(key('gallery-filter-groups'), '示例');
      await t.pumpAndSettle();
      final last = key('sidebar-group-${ids.last}');
      expect(last, findsOneWidget);
      expect(key('sidebar-group-${ids.first}'), findsNothing);
      final before = container.read(albumsProvider).overviewOrder;
      final fixed = await dragAlbum(t, favoritesId, last);
      await fixed.up();
      await t.pumpAndSettle();
      expect(container.read(albumsProvider).overviewOrder, before);
      expect(container.read(albumsProvider).groupCounts[ids.last], isNull);
      final into = await dragAlbum(t, album, last);
      await into.up();
      await waitForIo(
        t,
        () => container.read(albumsProvider).album(album)?.groupId == ids.last,
        'sidebar target accepts card',
      );
      await t.tap(last);
      await t.pumpAndSettle();
      expect(key('desktop-library-card-$album'), findsOneWidget);
      expect(key('desktop-library-card-all'), findsNothing);
      final out = await dragAlbum(t, album, key('album-filter-ungrouped'));
      await out.up();
      await waitForIo(
        t,
        () => container.read(albumsProvider).album(album)!.groupId == null,
        'drop on ungrouped removes group',
      );
      expect(find.text('这个分组还没有图库'), findsOneWidget);
      await t.tap(key('album-filter-ungrouped'));
      await t.pumpAndSettle();
      expect(key('desktop-library-card-$album'), findsOneWidget);
      await t.tap(key('album-group-sidebar-toggle'));
      await t.pumpAndSettle();
      expect(key('album-group-sidebar'), findsNothing);
      expect(key('album-groups-overview'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await finish(t);
    },
  );

  testWidgets(
    'Z11 group names keep IME candidates until commit in both creation dialogs',
    (t) async {
      final (:album, :ids) = await makeGroupSet(t);
      await mount(t);
      final prefix = '春' * 39;
      const spelling = "tian'kong'wan'xia";
      void update(String text, {bool composing = false}) {
        t.testTextInput.updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
            composing: composing
                ? TextRange(start: prefix.length, end: text.length)
                : TextRange.empty,
          ),
        );
      }

      Future<TextEditingController> edit(String name) async {
        final field = find.descendant(
          of: key(name),
          matching: find.byType(TextField),
        );
        await t.showKeyboard(field);
        final controller = t.widget<TextField>(field).controller!;
        update('$prefix$spelling', composing: true);
        await t.pump();
        expect(
          controller.value.composing.textInside(controller.text),
          spelling,
        );
        return controller;
      }

      await t.tap(key('desktop-gallery-create-group'));
      await t.pumpAndSettle();
      final name = await edit('album-group-name');
      final save = find.widgetWithText(FilledButton, '保存');
      expect(find.text('39 / 40'), findsOneWidget);
      expect(t.widget<FilledButton>(save).onPressed, isNull);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      update('$prefix天空晚霞', composing: true);
      await t.pump();
      expect(name.text, '$prefix天空晚霞');
      // Windows can end composition without changing the candidate's text.
      update('$prefix天空晚霞');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(key('album-group-name'), findsOneWidget);
      expect(name.text, '$prefix天');
      expect(name.selection.baseOffset, name.text.length);
      expect(find.text('40 / 40'), findsOneWidget);
      await t.tap(save);
      await waitForIo(
        t,
        () => container.read(albumsProvider).groups.length == ids.length + 1,
        'confirmed group is saved',
      );
      expect(container.read(albumsProvider).groups.first.name, '$prefix天');

      await t.tap(key('album-badge-$album'));
      await t.pumpAndSettle();
      final quick = await edit('move-group-new');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(key('album-move-dialog'), findsOneWidget);
      expect(quick.text, '$prefix$spelling');
      // One extended grapheme cluster must occupy a single character slot.
      const emoji = '👩‍🎨';
      update('$prefix$emoji晚霞');
      await t.pump();
      expect(quick.text, '$prefix$emoji');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await waitForIo(
        t,
        () => container.read(albumsProvider).groups.length == ids.length + 2,
        'quick create saves trimmed group',
      );
      final updated = container.read(albumsProvider);
      expect(updated.groups.first.name, '$prefix$emoji');
      expect(updated.album(album)!.groupId, updated.groups.first.id);
      await finish(t);
    },
  );

  testWidgets(
    'Z11 two-column move dialog filters, creates and removes the group',
    (t) async {
      final (:album, :ids) = await makeGroupSet(t);
      await mount(t);
      Future<void> dialog() async {
        await t.tap(key('album-badge-$album'));
        await t.pumpAndSettle();
        expect(key('album-move-dialog'), findsOneWidget);
      }

      await dialog();
      final a = t.getRect(key('move-option-${ids.first}'));
      final b = t.getRect(key('move-option-${ids[1]}'));
      expect(b.top, a.top);
      expect(b.left, greaterThan(a.right));
      await t.enterText(key('move-group-search'), '示例');
      await t.pumpAndSettle();
      expect(key('move-option-${ids.first}'), findsNothing);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await waitForIo(
        t,
        () => container.read(albumsProvider).album(album)?.groupId == ids.last,
        'Enter selects first match',
      );
      await dialog();
      expect(key('move-recent-${ids.last}'), findsOneWidget);
      await t.tap(key('move-group-remove'));
      await waitForIo(
        t,
        () => container.read(albumsProvider).album(album)!.groupId == null,
        'move out',
      );
      await dialog();
      await t.enterText(key('move-group-new'), '角色立绘');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('这个分组名称已存在'), findsOneWidget);
      await t.enterText(key('move-group-new'), '新分组');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await waitForIo(
        t,
        () => container.read(albumsProvider).groups.length == 16,
        'new group must be created',
      );
      final updated = container.read(albumsProvider);
      expect(updated.album(album)!.groupId, updated.groups.first.id);
      expect(updated.groups.first.name, '新分组');
      await t.pump(const Duration(seconds: 5));
      await finish(t);
    },
  );

  testWidgets(
    'album tabs drag in both directions and right click at the pointer',
    (tester) async {
      final a = container.read(albumsProvider.notifier);
      await tester.runAsync(() async {
        for (final name in ['one', 'two', 'three']) {
          await a.createGroup(name);
        }
      });
      await mount(tester);
      List<String> order() => [
        for (final g in container.read(albumsProvider).groups) g.id,
      ];
      final ids = order();
      Finder tab(int i) => key('album-group-${ids[i]}');
      Future<void> drag(int from, int to) async {
        final targetIndex = order().indexOf(ids[to]);
        final x = tester.getCenter(tab(from));
        final y = tester.getCenter(tab(to));
        final delta = (y.dx - x.dx).sign;
        final pointer = await tester.startGesture(
          x,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await pointer.moveBy(Offset(24 * delta, 0));
        await tester.pump();
        expect(key('album-group-drag-preview'), findsOneWidget);
        for (var step = 1; step <= 12; step++) {
          await pointer.moveTo(
            Offset.lerp(
              x + Offset(24 * delta, 0),
              y + Offset(12 * delta, 0),
              step / 12,
            )!,
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump(const Duration(milliseconds: 300));
        await pointer.up();
        await tester.pumpAndSettle();
        await waitForIo(
          tester,
          () => order()[targetIndex] == ids[from],
          'group must move into the destination slot',
        );
      }

      await drag(0, 2);
      expect(order(), [ids[1], ids[2], ids[0]]);
      await drag(0, 1);
      expect(order(), ids);
      final right = await tester.startGesture(
        tester.getCenter(tab(1)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await right.up();
      await tester.pumpAndSettle();
      expect(find.text('重命名分组'), findsOneWidget);
      expect(find.text('解散分组'), findsOneWidget);
      expect(find.text('上移'), findsNothing);
      expect(find.text('下移'), findsNothing);
      await tester.tap(find.text('重命名分组'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'edited');
      await tester.tap(key('group-swatch-3'));
      await tester.tap(find.text('保存'));
      await waitForIo(
        tester,
        () => container.read(albumsProvider).groupName(ids[1]) == 'edited',
        'right-click menu must edit this group',
      );
      expect(find.text('edited · 0'), findsOneWidget);
      final restored = AlbumsData.fromJson(
        container.read(albumsProvider).toJson(),
      );
      expect(restored.group(ids[1])!.colorIndex, 3);
      expect(order(), ids);
      await finish(tester);
    },
  );

  testWidgets('group filters show only members and keep image contents', (
    tester,
  ) async {
    final albums = container.read(albumsProvider.notifier);
    final id = (await tester.runAsync(() => albums.create('Album A')))!;
    final group = (await tester.runAsync(() => albums.createGroup('Group A')))!;
    await tester.runAsync(() => albums.setAlbumsGroup({id}, group));
    await tester.runAsync(() => albums.organize({'sample0'}, {id}));
    await mount(tester);
    final tile = key('desktop-library-card-$id');
    final filter = find.text('Group A · 1');
    expect(tile, findsOneWidget);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(tile, findsOneWidget);
    expect(key('desktop-library-card-all'), findsNothing);
    await tester.tap(key('album-filter-ungrouped'));
    await tester.pumpAndSettle();
    expect(tile, findsNothing);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(tile, findsOneWidget);
    await tester.runAsync(() => albums.deleteGroup(group));
    await tester.pumpAndSettle();
    expect(filter, findsNothing);
    expect(container.read(albumsProvider).contains(id, 'sample0'), isTrue);
    expect(tile, findsOneWidget);
    await finish(tester);
  });

  testWidgets(
    'library counts and date matches include shared images and empty new libraries',
    (tester) async {
      final first = (await tester.runAsync(
        () => container.read(albumsProvider.notifier).create('第一个图库'),
      ))!;
      final second = (await tester.runAsync(
        () => container.read(albumsProvider.notifier).create('第二个图库'),
      ))!;
      final empty = (await tester.runAsync(
        () => container.read(albumsProvider.notifier).create('空图库'),
      ))!;
      await tester.runAsync(
        () => container
            .read(albumsProvider.notifier)
            .organize({'sample0', 'sample1'}, {first}),
      );
      await tester.runAsync(
        () => container
            .read(albumsProvider.notifier)
            .organize({'sample0', 'sample2'}, {second}),
      );
      await mount(tester);
      expect(
        find.descendant(
          of: key('desktop-library-card-all'),
          matching: find.text('3 张作品'),
        ),
        findsOneWidget,
      );
      for (final id in [first, second]) {
        expect(
          find.descendant(
            of: key('desktop-library-card-$id'),
            matching: find.text('2 张作品'),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(
          of: key('desktop-library-card-$empty'),
          matching: find.text('0 张作品'),
        ),
        findsOneWidget,
      );
      await tester.tap(key('desktop-gallery-date'));
      await tester.pumpAndSettle();
      await tester.tap(key('gallery-date-kind-today'));
      await tester.pumpAndSettle();
      for (final id in [first, second, empty]) {
        expect(key('desktop-library-card-$id'), findsOneWidget);
      }
      await finish(tester);
    },
  );

  testWidgets(
    'new library capsule reuses validation and reveals a created album after filtering',
    (tester) async {
      await tester.runAsync(
        () => container.read(albumsProvider.notifier).create('已有图库'),
      );
      await mount(tester);
      final folder = tester.getRect(key('desktop-gallery-folder'));
      final create = tester.getRect(key('desktop-gallery-create'));
      expect(create.left, greaterThan(folder.right));
      expect((create.center.dy - folder.center.dy).abs(), lessThan(3));
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: key('desktop-gallery-create'),
                matching: find.byType(TextButton),
              ),
            )
            .style!
            .shape!
            .resolve({}),
        isA<StadiumBorder>(),
      );
      await tester.enterText(key('desktop-gallery-search'), '已有');
      await tester.tap(key('desktop-gallery-date'));
      await tester.pumpAndSettle();
      await tester.tap(key('gallery-date-kind-today'));
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-gallery-create'));
      await tester.pumpAndSettle();
      final name = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(name, '   ');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 1–40 个字符的图库名称'), findsOneWidget);
      await tester.enterText(name, '已有图库');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('这个图库名称已存在'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(container.read(albumsProvider).albums, hasLength(1));
      expect(container.read(desktopGalleryLocationProvider).overview, isTrue);
      expect(
        tester
            .widget<TextField>(key('desktop-gallery-search'))
            .controller!
            .text,
        '已有',
      );
      await tester.tap(key('desktop-gallery-create'));
      await tester.pumpAndSettle();
      await tester.enterText(name, '  新图库  ');
      await tester.tap(find.text('保存'));
      await waitForIo(
        tester,
        () =>
            container.read(albumsProvider).albums.any((a) => a.name == '新图库') &&
            find.byType(AlertDialog).evaluate().isEmpty &&
            key('desktop-gallery-grid').evaluate().isNotEmpty,
        'creating a library must finish its album write and open the grid',
      );
      final albums = container.read(albumsProvider).albums;
      expect(albums, hasLength(2));
      final created = albums.singleWhere((a) => a.name == '新图库');
      expect(container.read(desktopGalleryLocationProvider), (
        overview: false,
        albumId: created.id,
      ));
      expect(container.read(desktopLibraryProvider).albumId, created.id);
      expect(key('desktop-gallery-grid'), findsOneWidget);
      expect(find.text('新图库'), findsOneWidget);
      await tester.tap(key('desktop-gallery-up'));
      await tester.pumpAndSettle();
      expect(key('desktop-library-card-${created.id}'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(key('desktop-gallery-search'))
            .controller!
            .text,
        isEmpty,
      );
      expect(find.text('全部时间'), findsOneWidget);
      tester.view.physicalSize = const Size(600, 650);
      await tester.pumpAndSettle();
      expect(key('desktop-gallery-create').hitTestable(), findsOneWidget);
      expect(key('desktop-gallery-folder').hitTestable(), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'creation gallery picker creates one album and selects the ID returned by the name dialog',
    (tester) async {
      await mount(
        tester,
        child: const Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 260, child: DesktopLibraryButton()),
        ),
      );
      await tester.tap(key('desktop-library-picker'));
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-new-album'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '创作图库',
      );
      await tester.tap(find.text('保存'));
      await waitForIo(
        tester,
        () =>
            container
                .read(albumsProvider)
                .albums
                .any((a) => a.name == '创作图库') &&
            find.byType(AlertDialog).evaluate().isEmpty &&
            key('desktop-library-dialog').evaluate().isEmpty,
        'creating from the picker must finish saving and close both dialogs',
      );
      final created = container.read(albumsProvider).albums.single;
      expect(created.name, '创作图库');
      expect(container.read(desktopLibraryProvider).albumId, created.id);
      expect(key('desktop-library-dialog'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'library hierarchy, adjacent folder control and image details remain separate from creation selection',
    (tester) async {
      final album = (await tester.runAsync(
        () => container.read(albumsProvider.notifier).create('猫猫图库'),
      ))!;
      await tester.runAsync(
        () => container
            .read(albumsProvider.notifier)
            .organize({'sample0', 'sample1'}, {album}),
      );
      await mount(tester);
      expect(find.text('返回创作'), findsNothing);
      final date = tester.getRect(key('desktop-gallery-date'));
      final folder = tester.getRect(key('desktop-gallery-folder'));
      expect(folder.left, greaterThan(date.right));
      expect((folder.center.dy - date.center.dy).abs(), lessThan(3));
      await tester.tap(key('desktop-library-card-$album'));
      await tester.pumpAndSettle();
      expect(find.text('分组'), findsOneWidget);
      expect(find.text('模型'), findsOneWidget);
      expect(find.text('多选'), findsNothing);
      expect(key('desktop-image-sample2'), findsNothing);
      container.read(desktopLibraryProvider.notifier).choose(null);
      await tester.pumpAndSettle();
      expect(
        key('desktop-image-sample2'),
        findsNothing,
        reason:
            'Open library is independent from later creation library changes',
      );
      final selected = container.read(galleryProvider).selectedId;
      await tester.tap(key('desktop-image-sample1'));
      await settleIo(tester);
      expect(key('desktop-image-viewer'), findsOneWidget);
      expect(
        find.text('2 / 2'),
        findsOneWidget,
        reason: 'Viewer navigation spans the displayed dates',
      );
      expect(container.read(galleryProvider).selectedId, selected);
      await tester.tap(key('desktop-image-close'));
      await tester.pumpAndSettle();
      expect(key('desktop-gallery-grid'), findsOneWidget);
      await tester.tap(key('desktop-gallery-up'));
      await tester.pumpAndSettle();
      expect(key('desktop-gallery-libraries'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'model, date and text filters intersect and remove hidden batch selections',
    (tester) async {
      await mount(tester);
      await openAll(tester);
      await holdImage(tester, 'sample0');
      await tester.tap(find.text('全选').first);
      await tester.pumpAndSettle();
      expect(find.text('已选 3 张'), findsOneWidget);
      await tester.tap(find.text('模型'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NAI 4.5 Full'));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 张'), findsOneWidget);
      expect(key('desktop-image-sample1'), findsNothing);
      await tester.enterText(key('desktop-gallery-search'), '102');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 张'), findsOneWidget);
      expect(key('desktop-image-sample2'), findsOneWidget);
      await tester.enterText(key('desktop-gallery-search'), '');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-gallery-date'));
      await tester.pumpAndSettle();
      expect(key('gallery-date-panel'), findsOneWidget);
      await tester.tap(key('gallery-date-kind-today'));
      await tester.pumpAndSettle();
      expect(find.text('已选 0 张'), findsOneWidget);
      expect(key('desktop-image-sample0'), findsOneWidget);
      expect(key('desktop-image-sample2'), findsNothing);
      expect(
        tester.widget<FilledButton>(key('gallery-batch-export')).onPressed,
        isNull,
      );
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(600, 650);
      await tester.pumpAndSettle();
      expect(key('desktop-gallery-folder'), findsNothing);
      expect(key('desktop-gallery-date').hitTestable(), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'group drilldown returns to the group wall then the library overview',
    (tester) async {
      await mount(tester);
      await openAll(tester);
      await tester.tap(find.text('分组'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('按角色'));
      await tester.pumpAndSettle();
      expect(find.text('猫猫'), findsOneWidget);
      expect(find.text('未归类'), findsOneWidget);
      await tester.tap(find.text('猫猫'));
      await tester.pumpAndSettle();
      expect(key('desktop-image-sample0'), findsOneWidget);
      expect(key('desktop-image-sample1'), findsOneWidget);
      expect(key('desktop-image-sample2'), findsNothing);
      await holdImage(tester, 'sample0');
      await tester.tap(find.text('全选').first);
      await tester.pumpAndSettle();
      expect(find.text('已选 2 张'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-gallery-up'));
      await tester.pumpAndSettle();
      expect(find.text('未归类'), findsOneWidget);
      await tester.tap(key('desktop-gallery-up'));
      await tester.pumpAndSettle();
      expect(key('desktop-gallery-libraries'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'browser batches export only selected images, keeps cancellation safe and deletes through confirmation',
    (tester) async {
      await mount(tester);
      await openAll(tester);
      await holdImage(tester, 'sample1');
      await tester.tap(key('gallery-batch-export'));
      await tester.pumpAndSettle();
      await tester.tap(key('gallery-export-browse'));
      await tester.pumpAndSettle();
      await tester.tap(key('gallery-export-submit'));
      await waitForIo(
        tester,
        () => exportFinished(tester),
        'export must verify its output, close the modal, and enable the batch controls',
      );
      final files = output.listSync().whereType<File>().toList();
      expect(files, hasLength(1));
      expect(files.single.path, contains('sample1'));
      expect(files.single.readAsBytesSync(), images[1].bytes);
      picker.path = null;
      await tester.tap(key('gallery-batch-export'));
      await tester.pumpAndSettle();
      await tester.tap(key('gallery-export-browse'));
      await tester.pumpAndSettle();
      await tester.tap(key('gallery-export-cancel'));
      await waitForIo(
        tester,
        () => exportFinished(tester),
        'canceling export must close its modal and release the batch controls',
      );
      expect(output.listSync().whereType<File>(), hasLength(1));
      await tester.tap(find.text('删除 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('删除 1 张作品?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('取消'),
        ),
      );
      await tester.pumpAndSettle();
      expect(container.read(galleryProvider).results, hasLength(3));
      await tester.tap(find.text('删除 (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await waitForIo(
        tester,
        () =>
            !container
                .read(galleryProvider)
                .results
                .any((r) => r.id == 'sample1') &&
            find.byType(AlertDialog).evaluate().isEmpty,
        'confirmed deletion must update gallery state and close its dialog',
      );
      expect(container.read(galleryProvider).results.map((r) => r.id), [
        'sample0',
        'sample2',
      ]);
      expect(key('desktop-gallery-grid'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'batch move uses the open library even after the creation library changes',
    (tester) async {
      final source = (await tester.runAsync(
        () => container.read(albumsProvider.notifier).create('来源图库'),
      ))!;
      final target = (await tester.runAsync(
        () => container.read(albumsProvider.notifier).create('目标图库'),
      ))!;
      await tester.runAsync(
        () => container
            .read(albumsProvider.notifier)
            .organize({'sample0'}, {source}),
      );
      await mount(tester);
      await tester.tap(key('desktop-library-card-$source'));
      await tester.pumpAndSettle();
      container.read(desktopLibraryProvider.notifier).choose(target);
      await tester.pumpAndSettle();
      await holdImage(tester, 'sample0');
      await tester.tap(find.text('移动 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('移动到图库'), findsOneWidget);
      await tester.tap(key('gallery-transfer-target-$target'));
      await tester.pumpAndSettle();
      final submit = key('gallery-transfer-submit');
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      await tester.tap(submit);
      await tester.pump();
      for (
        var i = 0;
        i < 200 && container.read(albumsProvider).contains(source, 'sample0');
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(
        container.read(albumsProvider).contains(source, 'sample0'),
        isFalse,
      );
      expect(
        container.read(albumsProvider).contains(target, 'sample0'),
        isTrue,
      );
      expect(key('desktop-image-sample0'), findsNothing);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-gallery-up'));
      await tester.pumpAndSettle();
      expect(key('desktop-gallery-libraries'), findsOneWidget);
      await finish(tester);
    },
  );
}
