import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/res_presets.dart';
import 'package:plana_app/features/generate/widgets/resolution_sheet.dart';
import 'package:plana_app/l10n/l10n.dart';
import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

void main() {
  late AppStores stores;
  late ProviderContainer c;
  final capture = GlobalKey();
  setUpAll(loadDesktopCaptureFonts);
  setUp(() {
    stores = AppStores.ephemeral();
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
      ],
    );
  });
  tearDown(() {
    c.dispose();
    stores.flushNow();
  });
  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> mount(
    WidgetTester tester, {
    Size viewport = const Size(1280, 850),
    Locale locale = const Locale('zh'),
    double textScale = 1,
    Color? seed,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    c.read(generateProvider.notifier).setSize(832, 1216);
    final theme = AppTheme.light(seed);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: textScale,
              maxScaleFactor: textScale,
              child: child!,
            ),
            theme: theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomLeft,
                child: SizedBox(
                  width: 320,
                  child: MediaQuery(
                    data: const MediaQueryData(size: Size(320, 700)),
                    child: Builder(
                      builder: (context) => TextButton(
                        onPressed: () => showResolutionSheet(context),
                        child: const Text('打开分辨率'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开分辨率'));
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'resolution popover anchors above its button and applies presets',
    (tester) async {
      await mount(tester);
      expect(find.byType(BottomSheet), findsNothing);
      final surface = key('desktop-popover');
      final rect = tester.getRect(surface);
      expect(rect.width, 340);
      expect(rect.left, 12);
      expect(rect.bottom, lessThan(tester.getTopLeft(find.text('打开分辨率')).dy));
      expect(
        tester.widget<ModalBarrier>(find.byType(ModalBarrier).last).color?.a ??
            0,
        0,
      );
      await captureDesktop(tester, capture, 'windows16-resolution-presets');
      expect(key('resolution-confirm'), findsNothing);
      await tester.tap(find.text('横图').hitTestable());
      await tester.pumpAndSettle();
      expect(c.read(generateProvider).params.width, 1216);
      expect(c.read(generateProvider).params.height, 832);
      expect(key('desktop-popover'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'manual dimensions truncate decimals before snapping, swap and validate',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      await captureDesktop(tester, capture, 'windows16-resolution-custom');
      await tester.enterText(key('resolution-width'), '863.9');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('resolution-width')).controller!.text,
        '832',
      );
      await tester.tap(key('resolution-width'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(
        tester.widget<TextField>(key('resolution-width')).controller!.text,
        '896',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        tester.widget<TextField>(key('resolution-width')).controller!.text,
        '832',
      );
      await tester.enterText(key('resolution-height'), '1024.8');
      // Confirm without submitting the text field must still use the draft.
      await tester.tap(key('resolution-confirm'));
      await tester.pumpAndSettle();
      expect(c.read(generateProvider).params.width, 832);
      expect(c.read(generateProvider).params.height, 1024);
      await tester.tap(find.text('打开分辨率'));
      await tester.pumpAndSettle();
      await tester.enterText(key('resolution-width'), 'NaN');
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(key('resolution-confirm')).onPressed,
        isNull,
      );
      await tester.enterText(key('resolution-width'), '3072');
      await tester.enterText(key('resolution-height'), '3072');
      await tester.pumpAndSettle();
      expect(find.text('超出像素上限'), findsNothing);
      expect(find.text('超限'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(key('resolution-confirm')).onPressed,
        isNull,
      );
      await tester.enterText(key('resolution-width'), '832');
      await tester.enterText(key('resolution-height'), '1216');
      await tester.tap(find.byTooltip('交换宽高').hitTestable());
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('resolution-width')).controller!.text,
        '1216',
      );
      expect(
        tester.widget<TextField>(key('resolution-height')).controller!.text,
        '832',
      );
      tester.view.physicalSize = const Size(720, 500);
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('resolution-confirm'));
      await tester.tap(key('resolution-confirm'));
      await tester.pumpAndSettle();
      expect(c.read(generateProvider).params.width, 1216);
      expect(c.read(generateProvider).params.height, 832);
      await finish(tester);
    },
  );

  testWidgets(
    'wheel steps the hovered dimension without scrolling or applying the panel',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      await tester.tap(key('resolution-width'));
      final panel = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: key('resolution-panel'),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final scrollOffset = panel.pixels;
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(key('resolution-height')),
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pump();
      expect(
        tester.widget<TextField>(key('resolution-width')).controller!.text,
        '832',
      );
      expect(
        tester.widget<TextField>(key('resolution-height')).controller!.text,
        '1280',
      );
      expect(panel.pixels, scrollOffset);
      expect(containerSize(c), (832, 1216));
      await tester.enterText(key('resolution-width'), '64');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        tester.widget<TextField>(key('resolution-width')).controller!.text,
        '64',
      );
      await tester.enterText(key('resolution-width'), '3072');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(
        tester.widget<TextField>(key('resolution-width')).controller!.text,
        '3072',
      );
      expect(
        tester.widget<FilledButton>(key('resolution-confirm')).onPressed,
        isNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(containerSize(c), (832, 1216));
      await finish(tester);
    },
  );

  testWidgets(
    'all preset tabs apply immediately and saved delete targets only the top corner',
    (tester) async {
      await tester.runAsync(() async {
        await c.read(resPresetsProvider.notifier).add(3072, 960);
        await c.read(resPresetsProvider.notifier).add(896, 1152);
      });
      await mount(tester);
      final builtinSize = tester.getSize(key('832x1216'));
      for (final (group, card, w, h) in [
        ('大图', '1472x1472', 1472, 1472),
        ('壁纸', '1920x1088', 1920, 1088),
        ('我的', '3072x960', 3072, 960),
      ]) {
        final before = containerSize(c);
        await tester.tap(find.text(group));
        await tester.pumpAndSettle();
        expect(containerSize(c), before);
        expect(key('resolution-confirm'), findsNothing);
        if (group == '我的') {
          final rect = tester.getRect(key(card));
          expect(rect.size, builtinSize);
          final trash = find.descendant(
            of: key(card),
            matching: find.byTooltip('删除尺寸预设'),
          );
          expect(tester.getTopRight(trash).dx, closeTo(rect.right, 4));
          expect(tester.getTopRight(trash).dy, closeTo(rect.top, 4));
          await captureDesktop(tester, capture, 'resolution-personal-cards');
          await tester.tap(
            find.descendant(
              of: key('896x1152'),
              matching: find.byTooltip('删除尺寸预设'),
            ),
          );
          await tester.pumpAndSettle();
          expect(containerSize(c), before);
          expect(key('896x1152'), findsNothing);
        }
        await tester.tap(key(card));
        await tester.pumpAndSettle();
        expect(key('resolution-panel'), findsNothing);
        expect(containerSize(c), (w, h));
        await tester.tap(find.text('打开分辨率'));
        await tester.pumpAndSettle();
      }
      expect(key('3072x960'), findsOneWidget);
      await tester.tap(find.byTooltip('删除尺寸预设'));
      await tester.pumpAndSettle();
      expect(find.text('我的'), findsNothing);
      expect(containerSize(c), (3072, 960));
      expect(key('resolution-width'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'classic saved cards rename, pin, delete and undo from the pointer menu',
    (tester) async {
      final store = c.read(resPresetsProvider.notifier);
      await tester.runAsync(() async {
        await store.add(960, 1600);
        await store.add(1280, 1792);
      });
      await mount(tester);
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      final card = key('1280x1792');
      Future<void> choose(String action) async {
        await tester.tapAt(
          tester.getCenter(card),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(c.read(resPresetsProvider), hasLength(2));
        await tester.tap(find.text(action).hitTestable());
        await tester.pumpAndSettle();
      }

      await choose('重命名');
      final input = key('resolution-preset-name');
      await tester.enterText(input, '临时输入');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(input, findsNothing);
      expect(store.find(1280, 1792)!.name, '竖图');
      await choose('重命名');
      const name = '高清立绘和双人构图使用的特别长的预设名称';
      await tester.enterText(input, name);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final label = tester.widget<Text>(
        find.descendant(
          of: card,
          matching: find.byWidgetPredicate((w) => w is Text && w.data == name),
        ),
      );
      expect(label.maxLines, 1);
      expect(label.overflow, TextOverflow.ellipsis);
      await choose('置顶');
      expect(store.find(1280, 1792)!.pinned, isTrue);
      expect(
        tester.getTopLeft(card).dx,
        lessThan(tester.getTopLeft(key('960x1600')).dx),
      );
      await choose('取消置顶');
      expect(store.find(1280, 1792)!.pinned, isFalse);
      await choose('置顶');
      await choose('删除');
      expect(card, findsNothing);
      await pumpUntil(
        tester,
        () => find.text('撤销').hitTestable().evaluate().isNotEmpty,
      );
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(store.find(1280, 1792)!.pinned, isTrue);
      expect(store.find(1280, 1792)!.name, name);
      expect(containerSize(c), (832, 1216));
      await finish(tester);
    },
  );

  testWidgets(
    'compact saved cards keep the header and footer fixed while filtering and scrolling',
    (tester) async {
      final store = c.read(resPresetsProvider.notifier);
      await tester.runAsync(() async {
        for (final (w, h) in [
          (1280, 1792),
          (2048, 1216),
          (960, 1600),
          (1024, 2176),
          (1728, 1792),
          (1088, 2304),
          (832, 2432),
        ]) {
          await store.add(w, h);
        }
        for (var i = 6; i <= 24; i++) {
          await store.add(64 * i, 1024);
        }
        await store.rename(1280, 1792, '高清立绘');
        await store.rename(2048, 1216, '双人宽画布');
        await store.rename(960, 1600, '手机锁屏');
        await store.togglePin(1280, 1792);
        await store.togglePin(2048, 1216);
      });
      c
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(compactSizePresets: true));
      await mount(
        tester,
        viewport: const Size(380, 640),
        seed: const Color(0xffa54168),
      );
      c.read(generateProvider.notifier).setSize(1280, 1792);
      await tester.pump();
      final tab = find.widgetWithText(TextButton, '我的');
      expect(
        find.descendant(of: tab, matching: find.byType(Text)),
        findsOneWidget,
      );
      await tester.tap(tab);
      await tester.pumpAndSettle();
      final first = key('1280x1792');
      final second = key('2048x1216');
      expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
      expect(
        tester.getTopLeft(first).dx,
        lessThan(tester.getTopLeft(second).dx),
      );
      expect(
        tester.getTopLeft(key('960x1600')).dy,
        greaterThan(tester.getTopLeft(first).dy),
      );
      final detail = find.text('5:7 · 1280×1792');
      expect(tester.widget<Text>(detail).maxLines, 1);
      expect(
        tester.getTopLeft(find.text('高清立绘')).dy,
        lessThan(tester.getTopLeft(detail).dy),
      );
      await captureDesktop(tester, capture, 'resolution-compact-saved-presets');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(second));
      await tester.pumpAndSettle();
      for (final action in ['取消置顶', '重命名', '删除']) {
        expect(
          find.descendant(of: second, matching: find.byTooltip(action)),
          findsOneWidget,
        );
      }
      await mouse.removePointer();
      await tester.pumpAndSettle();
      final grid = key('resolution-saved-grid-all');
      final footer = find.text('2.29 MP · 5:7');
      final tabTop = tester.getTopLeft(tab);
      final footerTop = tester.getTopLeft(footer);
      await tester.drag(grid, const Offset(0, -440));
      await tester.pumpAndSettle();
      expect(first.hitTestable(), findsNothing);
      expect(tester.getTopLeft(tab), tabTop);
      expect(tester.getTopLeft(footer), footerTop);
      await tester.tap(key('resolution-filter-square'));
      await tester.pumpAndSettle();
      expect(key('1024x1024'), findsOneWidget);
      expect(first, findsNothing);
      await tester.tap(key('resolution-filter-portrait'));
      await tester.pumpAndSettle();
      expect(first.hitTestable(), findsOneWidget);
      expect(second, findsNothing);
      await tester.tap(key('960x1600'));
      await tester.pumpAndSettle();
      expect(containerSize(c), (960, 1600));
      expect(key('desktop-popover'), findsNothing);
      await finish(tester);
    },
  );

  for (final locale in [const Locale('en'), const Locale('ja')]) {
    testWidgets(
      'compact ${locale.languageCode} cards can be renamed in a short window with enlarged type',
      (tester) async {
        final l = lookupAppLocalizations(locale);
        final store = c.read(resPresetsProvider.notifier);
        await tester.runAsync(() => store.add(960, 1600));
        c
            .read(themeSettingsProvider.notifier)
            .patch((s) => s.copyWith(compactSizePresets: true));
        await mount(
          tester,
          viewport: const Size(260, 256),
          locale: locale,
          textScale: 1.4,
        );
        final tab = find.widgetWithText(TextButton, l.sizeMine);
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(key('resolution-filter-all'), findsNothing);
        final card = key('960x1600');
        final title = find.descendant(
          of: card,
          matching: find.text(l.sizePortrait),
        );
        await tester.ensureVisible(title);
        await tester.pumpAndSettle();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        await mouse.moveTo(tester.getCenter(title));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: card, matching: find.byTooltip(l.rename)),
        );
        await tester.pumpAndSettle();
        await tester.enterText(key('resolution-preset-name'), '手机');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await mouse.removePointer();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: card,
            matching: find.byWidgetPredicate(
              (w) => w is Text && w.data == '手机',
            ),
          ),
          findsOneWidget,
        );
        expect(store.find(960, 1600)!.name, '手机');
        await finish(tester);
      },
    );
  }

  testWidgets(
    'compact custom grid sits above save, status and dimension controls',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      final grid = tester.getRect(key('resolution-canvas'));
      final save = tester.getRect(key('resolution-save-preset'));
      final status = tester.getRect(find.text('免费'));
      final width = tester.getRect(key('resolution-width'));
      final height = tester.getRect(key('resolution-height'));
      final apply = tester.getRect(key('resolution-confirm'));
      expect(grid.width, lessThanOrEqualTo(176));
      expect(grid.center.dx, closeTo(save.center.dx, 1));
      expect(grid.bottom, lessThan(save.top));
      expect(save.width, greaterThan(grid.width));
      expect(save.bottom, lessThan(status.top));
      expect(status.bottom, lessThan(width.top));
      expect(width.center.dy, closeTo(height.center.dy, 1));
      expect(height.right, lessThan(apply.left));
      expect(tester.getSize(key('resolution-panel')).height, lessThan(440));
      await tester.enterText(key('resolution-width'), '3072');
      await tester.enterText(key('resolution-height'), '3072');
      await tester.pumpAndSettle();
      expect(find.text('超限'), findsOneWidget);
      for (final label in ['缩到上限', '缩到免费']) {
        final match = find.widgetWithText(FilledButton, label);
        expect(
          find.descendant(of: match, matching: find.byIcon(Icons.compress)),
          findsOneWidget,
        );
        final shape = tester
            .widget<FilledButton>(match)
            .style!
            .shape!
            .resolve({});
        expect(
          (shape! as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(10),
        );
      }
      await captureDesktop(tester, capture, 'resolution-fit-buttons');
      await tester.tap(find.text('缩到上限'));
      await tester.pumpAndSettle();
      expect(find.text('超限'), findsNothing);
      await tester.tap(find.text('缩到免费'));
      await tester.pumpAndSettle();
      expect(find.text('免费'), findsOneWidget);
      await tester.tapAt(
        grid.topLeft + Offset(grid.width * .5, grid.height * .25),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('resolution-width')).controller!.text,
        '1536',
      );
      expect(
        tester.widget<TextField>(key('resolution-height')).controller!.text,
        '768',
      );
      expect(containerSize(c), (832, 1216));
      await tester.tap(key('resolution-confirm'));
      await tester.pumpAndSettle();
      expect(containerSize(c), (1536, 768));
      await finish(tester);
    },
  );
  testWidgets('Escape and outside click discard unconfirmed dimensions', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.text('大图'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(key('desktop-popover'), findsNothing);
    expect(c.read(generateProvider).params.width, 832);
    await tester.tap(find.text('打开分辨率'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    await tester.enterText(key('resolution-width'), '1024');
    await tester.tapAt(const Offset(900, 50));
    await tester.pumpAndSettle();
    expect(key('desktop-popover'), findsNothing);
    expect(c.read(generateProvider).params.width, 832);
    await finish(tester);
  });
}

(int, int) containerSize(ProviderContainer container) {
  final p = container.read(generateProvider).params;
  return (p.width, p.height);
}
