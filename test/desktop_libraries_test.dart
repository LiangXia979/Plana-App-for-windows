import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/ui/selection_bar.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/util/preview_cache.dart';
import 'package:plana_app/features/desktop/library_controls.dart';
import 'package:plana_app/features/vibe_library/vibe_detail_dialog.dart';
import 'package:plana_app/features/char_library/char_library.dart';
import 'package:plana_app/features/char_library/char_library_page.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/widgets/top_bar.dart';
import 'package:plana_app/features/vibe_library/local_vibe_folder.dart';
import 'package:plana_app/features/vibe_library/public_vibes.dart';
import 'package:plana_app/features/vibe_library/vibe_library.dart';
import 'package:plana_app/features/vibe_library/vibe_library_page.dart';

class _Vibes extends VibeLibrary {
  static late Uint8List preview;
  @override
  Future<List<VibeEntry>> build() async => [
    for (var i = 0; i < 9; i++)
      VibeEntry(
        id: '$i',
        name: '参考素材 ${i + 1}',
        fileName: 'unused',
        createdAt: 1750000000000,
        sizeBytes: 2411500,
        hasImage: i != 8,
        supportedModels: i == 8 ? const ['v4-5full'] : const [],
        tags: i == 5 ? const ['自然光'] : const [],
      ),
  ];
  @override
  File fileOf(VibeEntry e) => File('assets/app_icon.png');

  @override
  Future<VibeForGenerate?> loadForGenerate(
    VibeEntry e, {
    String? modelKey,
  }) async => (
    image: null,
    imageHash: null,
    encodedByModel: {'v4-5full': 'fixture'},
    fixedInfoExtracted: 1.0,
  );

  @override
  Future<Uint8List?> loadImageBytes(VibeEntry entry) async =>
      entry.hasImage ? preview : null;

  @override
  Future<List<({String modelKey, double? ie})>> encodingList(
    VibeEntry entry,
  ) async => [
    for (final model in entry.supportedModels) (modelKey: model, ie: .75),
  ];

  @override
  Future<void> updateMeta(
    String id, {
    String? name,
    double? defaultStrength,
    double? defaultInfoExtracted,
  }) async {
    state = AsyncData([
      for (final e in state.requireValue)
        if (e.id == id)
          e.copyWith(
            name: name,
            defaultStrength: defaultStrength,
            defaultInfoExtracted: defaultInfoExtracted,
          )
        else
          e,
    ]);
  }

  @override
  Future<void> toggleTag(String id, String tag) async {
    final tags = [...state.requireValue.firstWhere((e) => e.id == id).tags];
    if (!tags.remove(tag)) tags.add(tag);
    await setTags(id, tags);
  }

  @override
  Future<void> delete(String id) async {
    state = AsyncData(state.requireValue.where((e) => e.id != id).toList());
  }

  @override
  Future<void> setTags(String id, List<String> tags) async {
    state = AsyncData([
      for (final e in state.requireValue)
        e.id == id ? e.copyWith(tags: tags) : e,
    ]);
  }
}

class _Chars extends CharLibrary {
  @override
  Future<List<CharRefEntry>> build() async => const [];

  Completer<void>? readGate;

  void seed() => state = AsyncData([
    for (var i = 0; i < 20; i++)
      CharRefEntry(
        id: '$i',
        name: '参考图 $i',
        fileName: 'unused',
        createdAt: 20 - i,
      ),
  ]);

  @override
  File fileOf(CharRefEntry entry) => File('assets/app_icon.png');

  @override
  Future<Uint8List?> loadImageBytes(CharRefEntry e) async {
    await readGate?.future;
    return Uint8List.fromList([0]);
  }
}

class _TestSession extends BotSessionNotifier {
  @override
  Future<BotSession?> build() async => const BotSession(sessionId: 'test');
}

class _Folder extends VibeFolderLibrary {
  @override
  Future<VibeFolderState> build() async => VibeFolderState(
    directory: 'D:\\示例素材\\Vibe',
    entries: [
      for (var i = 0; i < 5; i++)
        FolderVibe(
          source: 'unused',
          fingerprint: '0',
          ordinal: i,
          id: 'folder-$i',
          name: i == 0 ? '本地文件示例' : '文件 $i',
          hasImage: false,
          models: [i == 1 ? 'v4full' : 'v4-5full'],
          strength: .6,
          infoExtracted: 1,
        ),
    ],
  );
  @override
  Future<void> refresh() async {}
}

class _CaptureBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

void main() {
  if (Platform.environment['PLANA_DESKTOP_CAPTURE'] == '1') {
    _CaptureBinding();
  } else {
    TestWidgetsFlutterBinding.ensureInitialized();
  }
  setUpAll(() async {
    _Vibes.preview = await File(
      'examples/inspiration-previews/greenhouse.png',
    ).readAsBytes();
    if (Platform.isWindows) {
      for (final font in [
        ('Microsoft YaHei', r'C:\Windows\Fonts\msyh.ttc'),
        ('monospace', r'C:\Windows\Fonts\consola.ttf'),
        (
          'MaterialIcons',
          '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf',
        ),
      ]) {
        await (FontLoader(font.$1)
              ..addFont(File(font.$2).readAsBytes().then(ByteData.sublistView)))
            .load();
      }
    }
  });
  late ProviderContainer container;
  final capture = GlobalKey();
  setUp(() {
    container = ProviderContainer(
      overrides: [
        desktopModeProvider.overrideWithValue(true),
        appStoresProvider.overrideWithValue(AppStores.ephemeral()),
        vibeLibraryProvider.overrideWith(_Vibes.new),
        charLibraryProvider.overrideWith(_Chars.new),
        botSessionProvider.overrideWith(_TestSession.new),
        publicVibesProvider.overrideWith(
          (ref) async => [
            for (var i = 0; i < 5; i++)
              PublicVibeMeta(
                id: 'p$i',
                filename: 'p$i',
                name: '公共 $i',
                hasImage: false,
                supportedModels: [i == 1 ? 'v4full' : 'v4-5full'],
                thumbnailUrl: '',
              ),
          ],
        ),
        vibeFolderProvider.overrideWith(_Folder.new),
        filePreviewProvider.overrideWith(
          (ref, path) async => 'assets/app_icon.png',
        ),
      ],
    );
  });
  tearDown(() => container.dispose());

  Future<void> mount(WidgetTester tester, Widget page, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = AppTheme.light(Colors.teal);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
            platform: TargetPlatform.windows,
            textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
          ),
          builder: (_, child) => RepaintBoundary(key: capture, child: child!),
          home: page,
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> screenshot(WidgetTester tester, String name) async {
    if (Platform.environment['PLANA_DESKTOP_CAPTURE'] != '1') return;
    await tester.runAsync(() async {
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/windows-validation/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
    'desktop libraries use small responsive cards and an inline folder source',
    (tester) async {
      await mount(tester, const VibeLibraryPage(), const Size(1280, 800));
      expect(find.text('本地文件夹'), findsOneWidget);
      final grid = tester.widget<GridView>(find.byType(GridView).first);
      expect(
        grid.gridDelegate,
        isA<SliverGridDelegateWithMaxCrossAxisExtent>(),
      );
      await screenshot(tester, 'vibe-library-desktop');
      tester.view.physicalSize = const Size(1920, 1080);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(GridView).first).left, 20);
      expect(tester.getRect(find.byType(GridView).first).width, 1880);
      expect(
        tester.getRect(find.byType(TextField).first).right,
        greaterThan(1850),
      );
      await screenshot(tester, 'windows15-vibe-maximized');
      await tester.tap(find.text('本地文件夹'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();
      expect(find.text('本地文件示例'), findsOneWidget);
      expect(find.text('更换文件夹'), findsOneWidget);
      await screenshot(tester, 'vibe-folder-desktop');
      tester.view.physicalSize = const Size(880, 640);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('示例预览'));
      await tester.pumpAndSettle();
      await screenshot(tester, 'vibe-library-samples');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      container.read(appStoresProvider).flushNow();
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'empty character library shows independent aspect-ratio examples',
    (tester) async {
      await mount(tester, const CharLibraryPage(), const Size(1280, 800));
      expect(find.text('蓝调小猫'), findsOneWidget);
      expect(container.read(charLibraryProvider).requireValue, isEmpty);
      expect(container.read(generateProvider).charRefs, isEmpty);
      await screenshot(tester, 'character-library-samples');
      tester.view.physicalSize = const Size(1920, 1080);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(GridView).first).left, 20);
      expect(tester.getRect(find.byType(GridView).first).width, 1880);
      expect(
        tester.getRect(find.byType(TextField).first).right,
        lessThan(tester.getRect(find.widgetWithText(TextButton, '示例预览')).left),
      );
      await screenshot(tester, 'windows15-character-library-maximized');
      tester.view.physicalSize = const Size(880, 640);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      container.read(appStoresProvider).flushNow();
      await tester.pump(const Duration(seconds: 1));
    },
  );

  for (final source in ['reference', 'vibe', 'folder', 'public']) {
    testWidgets(
      '$source library supports mouse sweeps and menus over card controls',
      (tester) async {
        final reference = source == 'reference';
        await mount(
          tester,
          reference ? const CharLibraryPage() : const VibeLibraryPage(),
          const Size(1280, 760),
        );
        if (reference) {
          (container.read(charLibraryProvider.notifier) as _Chars).seed();
        } else if (source == 'folder' || source == 'public') {
          await tester.tap(find.text(source == 'folder' ? '本地文件夹' : '公共库'));
        }
        await tester.pumpAndSettle();
        Finder tile(int i) => find.byKey(
          ValueKey(switch (source) {
            'reference' => 'reference-card-$i',
            'vibe' => 'vibe-card-$i',
            'folder' => 'folder-vibe-unused#$i',
            _ => 'public-vibe-p$i',
          }),
        );
        Finder inDock(String label) => find.descendant(
          of: find.byType(LibrarySelectionDock),
          matching: find.text(label),
        );
        expect(find.byType(LibrarySelectionDock), findsNothing);
        Future<void> sweep(int from, int to) async {
          final start = tester.getCenter(tile(from));
          final mouse = await tester.startGesture(
            start,
            kind: PointerDeviceKind.mouse,
          );
          await mouse.moveBy(const Offset(24, 0));
          await mouse.moveTo(tester.getCenter(tile(to)));
          await mouse.up();
          await tester.pumpAndSettle();
        }

        await sweep(0, 2);
        // Folder and public each contain an incompatible middle card.
        final count = reference || source == 'vibe' ? 3 : 2;
        expect(inDock('已选 $count 项'), findsOneWidget);
        expect(inDock('确认选择 ($count)'), findsOneWidget);
        final front = find.descendant(
          of: tile(0),
          matching: find.byType(LibraryCardSurface),
        );
        final surface = tester.widget<Material>(
          find.descendant(of: front, matching: find.byType(Material)).first,
        );
        final scheme = Theme.of(tester.element(front)).colorScheme;
        expect(surface.color, scheme.surfaceContainerLowest);
        expect(
          (surface.shape! as RoundedRectangleBorder).side,
          BorderSide(color: scheme.primary, width: 2),
        );
        expect(
          find.descendant(
            of: tile(0),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.color == scheme.primary.withValues(alpha: .18),
            ),
          ),
          findsNothing,
        );
        expect(inDock('删除'), count == 3 ? findsOneWidget : findsNothing);
        expect(inDock('标签'), source == 'vibe' ? findsOneWidget : findsNothing);
        expect(inDock('打包'), source == 'vibe' ? findsOneWidget : findsNothing);
        if (!reference && source != 'vibe') {
          expect(container.read(generateProvider).vibes, isEmpty);
        }
        await screenshot(tester, 'library-selection-$source');

        if (source == 'vibe') {
          final star = find.byKey(const ValueKey('vibe-favorite-3'));
          final bounds = tester.getRect(tile(3));
          expect(tester.getCenter(star).dy, lessThan(bounds.top + 32));
          expect(tester.getCenter(star).dx, greaterThan(bounds.right - 32));
          await tester.tap(star);
          await tester.pumpAndSettle();
          expect(container.read(vibeLibraryProvider).requireValue[3].tags, [
            '收藏',
          ]);
          expect(inDock('已选 3 项'), findsOneWidget);
          await tester.tap(
            star,
            buttons: kSecondaryMouseButton,
            kind: PointerDeviceKind.mouse,
          );
        } else {
          await tester.tapAt(
            tester.getBottomRight(tile(3)) - const Offset(18, 19),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
        }
        await tester.pumpAndSettle();
        final menu = find.byType(PopupMenuItem<String>);
        expect(menu, findsWidgets);
        expect(
          find.descendant(
            of: menu,
            matching: find.text(switch (source) {
              'reference' => '重命名',
              'vibe' => '编辑标签',
              'folder' => '本次置顶',
              _ => '收藏到本地',
            }),
          ),
          findsOneWidget,
        );
        expect(inDock('已选 $count 项'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(680, 480);
        await tester.pumpAndSettle();
        final grid = tester.widget<GridView>(find.byType(GridView).first);
        final scroll = grid.controller!;
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        final last = tile(switch (source) {
          'reference' => 19,
          'vibe' => 8,
          _ => 4,
        });
        expect(
          tester.getBottomLeft(last).dy,
          lessThanOrEqualTo(tester.getTopLeft(inDock('已选 $count 项')).dy),
        );
        expect(
          tester.widget<AppBar>(find.byType(AppBar)).scrolledUnderElevation,
          0,
        );
        if (reference || source == 'vibe') {
          await screenshot(tester, 'library-scroll-$source');
        }
        scroll.jumpTo(0);
        tester.view.physicalSize = const Size(1280, 760);
        await tester.pumpAndSettle();
        // Sweeping back from a selected card removes the range.
        await sweep(2, 0);
        expect(find.byType(LibrarySelectionDock), findsNothing);
        expect(container.read(generateProvider).charRefs, isEmpty);
        expect(container.read(generateProvider).vibes, isEmpty);
        expect(tester.takeException(), isNull);

        if (reference) {
          final chars = container.read(charLibraryProvider.notifier) as _Chars;
          chars.readGate = Completer<void>();
          await sweep(0, 2);
          expect(inDock('已选 3 项'), findsOneWidget);
          await tester.tap(inDock('取消选择'));
          chars.readGate!.complete();
          await tester.pumpAndSettle();
          expect(container.read(generateProvider).charRefs, isEmpty);
          expect(find.byType(LibrarySelectionDock), findsNothing);
        }
        await tester.pumpWidget(const SizedBox());
        container.read(appStoresProvider).flushNow();
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets(
    'Vibe details open from the card menu and edit the same library entry',
    (tester) async {
      await mount(tester, const VibeLibraryPage(), const Size(1200, 760));
      final dialog = find.byType(VibeDetailDialog);
      Finder inside(Finder finder) =>
          find.descendant(of: dialog, matching: finder);
      Finder label(String text) => inside(find.text(text));
      final card = find.byKey(const ValueKey('vibe-card-0'));
      VibeEntry saved() => container
          .read(vibeLibraryProvider)
          .requireValue
          .firstWhere((e) => e.id == '0');
      Future<void> open(String id) async {
        final tile = find.byKey(ValueKey('vibe-card-$id'));
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(
          tile,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('详情与参数'));
        await tester.pumpAndSettle();
      }

      await tester.runAsync(
        () => precacheImage(MemoryImage(_Vibes.preview), tester.element(card)),
      );
      await open('0');
      final paper = find
          .descendant(of: dialog, matching: find.byType(Material))
          .first;
      expect(tester.getCenter(paper).dx, closeTo(600, 1));
      final preview = inside(find.byType(Image));
      final sliders = inside(find.byType(Slider));
      expect(
        tester.getRect(preview).right,
        lessThan(tester.getRect(sliders.first).left),
      );
      expect(tester.widget<Image>(preview).fit, BoxFit.cover);
      expect(
        tester.widget<RawImage>(inside(find.byType(RawImage))).image,
        isNotNull,
      );
      await tester.tap(label('查看完整比例'));
      await tester.pumpAndSettle();
      expect(tester.widget<Image>(preview).fit, BoxFit.contain);
      await tester.tap(label('铺满预览'));
      await tester.tap(inside(find.byTooltip('重命名')));
      await tester.pumpAndSettle();
      final name = inside(find.byType(TextField)).first;
      await tester.enterText(name, '温室自然光');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(saved().name, '温室自然光');
      await tester.tap(inside(find.byTooltip('重命名')));
      await tester.pumpAndSettle();
      await tester.enterText(name, '取消改名');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(label('温室自然光'), findsOneWidget);

      await tester.tap(inside(find.widgetWithText(FilterChip, '收藏')));
      await tester.pumpAndSettle();
      expect(saved().tags, contains(kVibeFavoriteTag));
      await tester.tap(inside(find.widgetWithText(FilterChip, '自然光')));
      await tester.pumpAndSettle();
      expect(saved().tags, contains('自然光'));
      await tester.tap(label('添加到生成'));
      await tester.pumpAndSettle();
      expect(label('已在生成面板中'), findsOneWidget);
      expect(container.read(generateProvider).vibes.single.sourceId, '0');
      await screenshot(tester, 'vibe-detail-desktop');
      await tester.tap(label('已在生成面板中'));
      await tester.pumpAndSettle();
      expect(container.read(generateProvider).vibes, isEmpty);

      final rail = tester.getRect(sliders.first);
      await tester.tapAt(Offset(rail.left + rail.width * .28, rail.center.dy));
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(saved().defaultStrength, closeTo(.28, .04));
      await open('0');
      expect(
        tester.widget<Slider>(sliders.first).value,
        saved().defaultStrength,
      );
      await tester.tap(inside(find.byTooltip('重置 0.60')));
      await tester.pumpAndSettle();
      expect(saved().defaultStrength, closeTo(.6, .001));

      tester.view.physicalSize = const Size(480, 570);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(preview).bottom,
        lessThan(tester.getRect(sliders.first).top),
      );
      expect(tester.getRect(label('添加到生成')).bottom, lessThan(570));
      await screenshot(tester, 'vibe-detail-narrow');
      await tester.tap(inside(find.byTooltip('关闭')));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(card, findsOneWidget);

      tester.view.physicalSize = const Size(1200, 900);
      await tester.pumpAndSettle();
      await open('8');
      expect(sliders, findsOneWidget);
      expect(label('IE 0.75'), findsOneWidget);
      expect(label('查看完整比例'), findsNothing);
      expect(inside(find.textContaining('随编码固定')), findsOneWidget);
      await tester.tap(label('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除').last);
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(
        container
            .read(vibeLibraryProvider)
            .requireValue
            .any((e) => e.id == '8'),
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      container.read(appStoresProvider).flushNow();
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('desktop model menu is anchored and applies selected model', (
    tester,
  ) async {
    await mount(
      tester,
      const Scaffold(body: SizedBox(width: 360, child: GenerateTopBar())),
      const Size(880, 640),
    );
    await tester.tap(find.byKey(const ValueKey('desktop-model-dropdown')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    final choice = find.widgetWithText(MenuItemButton, 'NAI 4.5 Curated');
    expect(choice, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(choice, findsNothing);
    await tester.tap(find.byKey(const ValueKey('desktop-model-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(container.read(generateProvider).params.model, 'NAI 4.5 Curated');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    container.read(appStoresProvider).flushNow();
    await tester.pump(const Duration(seconds: 1));
  });
}
