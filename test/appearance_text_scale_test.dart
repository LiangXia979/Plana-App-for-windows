import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/prefs_store.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/core/ui/theme_swatches.dart';
import 'package:plana_app/features/profile/appearance_page.dart';
import 'package:plana_app/features/profile/gen_settings_page.dart';
import 'package:plana_app/features/profile/gallery_save_page.dart';
import 'package:plana_app/features/profile/widgets/settings_anchor.dart';
import 'package:plana_app/l10n/l10n.dart';
import 'package:plana_app/main.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

/// Use the production app's theme and builder with a small settings route.
class _App extends ConsumerWidget {
  const _App({this.systemScaler, this.home = const _Page()});
  final Widget home;

  final TextScaler? systemScaler;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = const PlanaApp().build(context, ref) as MaterialApp;
    return MaterialApp(
      theme: app.theme,
      darkTheme: app.darkTheme,
      themeMode: app.themeMode,
      builder: systemScaler == null
          ? app.builder
          : (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: systemScaler),
              child: Builder(
                builder: (context) => app.builder!(context, child),
              ),
            ),
      home: home,
    );
  }
}

class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        const Text(
          'Text outside settings',
          key: ValueKey('outside-text'),
          style: TextStyle(fontSize: 14, height: 1),
        ),
        const TextField(key: ValueKey('draft')),
        TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => const AlertDialog(
              content: Text('Dialog text', key: ValueKey('dialog-text')),
            ),
          ),
          child: const Text('Open dialog'),
        ),
        const Expanded(child: AppearancePage()),
      ],
    ),
  );
}

class _SystemScaler extends TextScaler {
  const _SystemScaler();

  @override
  double scale(double fontSize) =>
      fontSize < 20 ? fontSize * 1.2 : fontSize * 1.1;

  @override
  double get textScaleFactor => 1.2;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopCaptureFonts);
  late AppStores stores;
  late ProviderContainer container;

  setUp(() {
    stores = AppStores.ephemeral();
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
      ],
    );
  });
  tearDown(() {
    container.dispose();
  });

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> revealFromTop(WidgetTester tester, Finder target) async {
    final list = find
        .descendant(
          of: find.byType(SettingsList),
          matching: find.byType(Scrollable),
        )
        .first;
    tester.state<ScrollableState>(list).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(target, 200, scrollable: list);
  }

  Future<void> settlePrefs(WidgetTester tester) =>
      pumpUntilComplete(tester, stores.prefs.idle);

  Future<ThemeSettings> reloadTheme(WidgetTester tester) async {
    await settlePrefs(tester);
    return (await tester.runAsync(() async {
      final prefs = await PrefsStore.open(
        stores.desktopOutput.root.parent,
        legacyRead: (_) async => null,
      );
      return loadThemeSettings(prefs);
    }))!;
  }

  Future<void> mount(
    WidgetTester tester, {
    TextScaler? systemScaler,
    Widget home = const _Page(),
  }) async {
    tester.view.physicalSize = const Size(700, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _App(systemScaler: systemScaler, home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<GlobalKey> mountSettings(
    WidgetTester tester, {
    Widget page = const AppearancePage(),
  }) async {
    final capture = GlobalKey();
    await mount(
      tester,
      home: RepaintBoundary(
        key: capture,
        child: Builder(
          builder: (context) {
            final theme = Theme.of(context);
            return Theme(
              data: theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
              ),
              child: page,
            );
          },
        ),
      ),
    );
    return capture;
  }

  testWidgets(
    'compact saved size layout is optional and remembers its appearance switch',
    (tester) async {
      await mountSettings(tester);
      final toggle = key('appearance-compact-size-presets');
      await revealFromTop(tester, toggle);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(key('appearance-collapse-prompts')).dy,
        lessThan(tester.getTopLeft(toggle).dy),
      );
      expect(
        tester.getTopLeft(key('appearance-quick-inspiration')).dy,
        greaterThan(tester.getTopLeft(toggle).dy),
      );
      expect(container.read(themeSettingsProvider).compactSizePresets, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).compactSizePresets, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).compactSizePresets, isFalse);
    },
  );

  testWidgets(
    'font setting updates the app, keeps drafts and survives reload',
    (tester) async {
      await mount(tester);
      final before = tester.getSize(key('outside-text')).height;
      await tester.enterText(key('draft'), 'cat, outdoors');
      final slider = key('appearance-text-scale');
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      final position = tester.getRect(slider);
      await tester.tapAt(Offset(position.right - 24, position.center.dy));
      await tester.pumpAndSettle();
      expect(container.read(themeSettingsProvider).textScale, 1.4);
      expect(tester.getSize(key('outside-text')).height, greaterThan(before));
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: key('draft'),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        'cat, outdoors',
      );
      final restored = await reloadTheme(tester);
      expect(restored.textScale, 1.4);
      final restart = ProviderContainer(
        overrides: [themeInitProvider.overrideWithValue(restored)],
      );
      expect(restart.read(themeSettingsProvider).textScale, 1.4);
      restart.dispose();

      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();
      var scaler = MediaQuery.textScalerOf(tester.element(key('dialog-text')));
      expect(scaler.scale(14), closeTo(19.6, .001));
      container
          .read(themeSettingsProvider.notifier)
          .patch((settings) => settings.copyWith(textScale: .8));
      await tester.pumpAndSettle();
      expect(key('dialog-text'), findsOneWidget);
      scaler = MediaQuery.textScalerOf(tester.element(key('dialog-text')));
      expect(scaler.scale(14), closeTo(11.2, .001));
      Navigator.of(tester.element(key('dialog-text'))).pop();
      await tester.pumpAndSettle();
      await revealFromTop(tester, key('appearance-text-scale-reset'));
      await tester.pumpAndSettle();
      await tester.tap(key('appearance-text-scale-reset'));
      await tester.pumpAndSettle();
      expect(container.read(themeSettingsProvider).textScale, 1);
      expect(tester.getSize(key('outside-text')).height, before);
      expect((await reloadTheme(tester)).textScale, 1);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'floating and Material pastel swatches choose different saved themes',
    (tester) async {
      final capture = await mountSettings(tester);
      tester.view.physicalSize = const Size(1240, 940);
      await tester.pumpAndSettle();
      final floatPink = find.byTooltip('浮卡 樱浅粉');
      final seedPink = find.byTooltip('樱浅粉');
      final palette = find.byType(ThemeSwatches);
      expect(
        find.descendant(of: palette, matching: find.byType(Text)),
        findsNothing,
      );
      final colors = find.descendant(
        of: palette,
        matching: find.byType(ThemeSwatch),
      );
      expect(colors, findsNWidgets(28));
      final dots = [for (var i = 0; i < 28; i++) tester.getRect(colors.at(i))];
      expect(dots[0].left, closeTo(dots[10].left, 1));
      expect(dots.take(10).every((r) => r.top == dots.first.top), isTrue);
      expect(dots.skip(10).every((r) => r.top > dots.first.bottom), isTrue);
      await tester.ensureVisible(floatPink);
      await tester.tap(floatPink);
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).seedKey, 'float:sakura');
      tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(AppearancePage),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .jumpTo(0);
      await tester.pumpAndSettle();
      await captureDesktop(tester, capture, 'pastel-theme-palette');
      await tester.ensureVisible(seedPink);
      await tester.tap(seedPink);
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).seedKey, 'sakura');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'inspiration category menu and horizontal scroll persist across restarts',
    (tester) async {
      await mount(tester);
      final setting = key('appearance-inspiration-category-bar');
      await tester.scrollUntilVisible(
        setting,
        300,
        scrollable: find
            .descendant(
              of: find.byType(AppearancePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      final more = find.descendant(of: setting, matching: find.text('更多菜单'));
      final scroll = find.descendant(of: setting, matching: find.text('横向滚动'));
      expect(
        (await reloadTheme(tester)).inspirationCategoryBar,
        InspirationCategoryBarMode.more,
      );
      await tester.tap(scroll);
      await tester.pumpAndSettle();
      expect(
        (await reloadTheme(tester)).inspirationCategoryBar,
        InspirationCategoryBarMode.scroll,
      );
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(
        (await reloadTheme(tester)).inspirationCategoryBar,
        InspirationCategoryBarMode.more,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('star orbit is below inspiration and survives restart', (
    tester,
  ) async {
    final capture = await mountSettings(tester);
    final row = key('appearance-workshop-draw-animation');
    await revealFromTop(tester, row);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(row).dy,
      greaterThan(tester.getTopLeft(key('appearance-tag-match')).dy),
    );
    final toggle = find.descendant(of: row, matching: find.byType(Switch));
    expect(ThemeSettings.fromJson({}).workshopDrawAnimation, isTrue);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await captureDesktop(tester, capture, 'workshop-orbit-setting');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final restored = await reloadTheme(tester);
    expect(restored.workshopDrawAnimation, isFalse);
    expect(restored.foldLibraryImports, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'image imports inherit the old switch once and then persist independently',
    (tester) async {
      final old = ThemeSettings.fromJson({'foldLibraryImports': false});
      expect(old.foldImageImports, isFalse);
      expect(old.copyWith(foldLibraryImports: true).foldImageImports, isFalse);
      expect(ThemeSettings.fromJson({}).foldImageImports, isTrue);
      final capture = await mountSettings(
        tester,
        page: const GenSettingsPage(),
      );
      final row = key('appearance-fold-image-imports');
      await revealFromTop(tester, row);
      await Scrollable.ensureVisible(tester.element(row), alignment: .38);
      await tester.pumpAndSettle();
      expect(find.text('图片导入时自动成块'), findsOneWidget);
      await captureDesktop(tester, capture, 'image-import-setting');
      final toggle = find.descendant(of: row, matching: find.byType(Switch));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final updated = await reloadTheme(tester);
      expect(updated.foldImageImports, isFalse);
      expect(updated.foldLibraryImports, isTrue);
      expect(ThemeSettings.fromJson(updated.toJson()), updated);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('large prompt editor window is opt-in and persists separately', (
    tester,
  ) async {
    final capture = await mountSettings(tester);
    final mode = key('appearance-studio-open-mode');
    final completion = key('appearance-studio-completion-placement');
    await Scrollable.ensureVisible(tester.element(mode), alignment: .35);
    await tester.pumpAndSettle();
    expect(find.text('页面生成后返回创作'), findsNothing);
    expect(find.text('独立窗口生成后返回主窗'), findsNothing);
    final modeY = tester.getCenter(mode).dy;
    expect(tester.getCenter(completion).dy, lessThan(modeY));
    expect(ThemeSettings.fromJson({}).studioSeparateWindow, isFalse);
    expect(tester.widget<SegmentedButton<bool>>(mode).selected, {false});
    await tester.tap(find.descendant(of: mode, matching: find.text('独立窗口')));
    await tester.pumpAndSettle();
    final saved = await reloadTheme(tester);
    expect(saved.studioSeparateWindow, isTrue);
    expect(saved.studioPageReturn, isTrue);
    expect(saved.studioWindowReturn, isFalse);
    expect(find.text('页面生成后返回创作'), findsNothing);
    expect(find.text('独立窗口生成后返回主窗'), findsNothing);
    expect(ThemeSettings.fromJson(saved.toJson()), saved);
    await captureDesktop(tester, capture, 'studio-window-setting');

    // Switching the opening mode must preserve both editor toolbar choices.
    container
        .read(themeSettingsProvider.notifier)
        .patch(
          (s) => s.withStudioReturn(false, false).withStudioReturn(true, true),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: mode, matching: find.text('页面')));
    await tester.pumpAndSettle();
    final restored = await reloadTheme(tester);
    expect(restored.studioSeparateWindow, isFalse);
    expect(restored.studioPageReturn, isFalse);
    expect(restored.studioWindowReturn, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'gallery group navigation persists independently of inspiration',
    (tester) async {
      final capture = await mountSettings(
        tester,
        page: const GallerySavePage(),
      );
      final row = key('appearance-gallery-group-layout');
      await revealFromTop(tester, row);
      await Scrollable.ensureVisible(tester.element(row), alignment: .72);
      await tester.pumpAndSettle();
      await captureDesktop(tester, capture, 'z11-settings');
      expect((await reloadTheme(tester)).galleryGroupSidebar, isFalse);
      for (final sidebar in [true, false]) {
        final button = find.descendant(
          of: row,
          matching: find.text(sidebar ? '左侧分组栏' : '横向滚动'),
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        final saved = await reloadTheme(tester);
        expect(saved.galleryGroupSidebar, sidebar);
        expect(saved.inspirationCategoryBar, InspirationCategoryBarMode.more);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('manual library imports have their own persistent switch', (
    tester,
  ) async {
    final capture = await mountSettings(tester, page: const GenSettingsPage());
    final row = key('appearance-fold-library-imports');
    await revealFromTop(tester, row);
    await tester.pumpAndSettle();
    final toggle = find.descendant(of: row, matching: find.byType(Switch));
    expect(ThemeSettings.fromJson({}).foldLibraryImports, isTrue);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final restored = await reloadTheme(tester);
    expect(restored.foldLibraryImports, isFalse);
    expect(restored.foldAfterInspirationSave, isTrue);
    await captureDesktop(tester, capture, 'manual-library-import-setting');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect((await reloadTheme(tester)).foldLibraryImports, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'prompt completion placement uses a two-way control and survives restart',
    (tester) async {
      final capture = await mountSettings(tester);
      final block = key('appearance-block-editor-placement');
      final setting = key('appearance-completion-placement');
      await tester.scrollUntilVisible(
        setting,
        250,
        scrollable: find
            .descendant(
              of: find.byType(AppearancePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(block).dy,
        lessThan(tester.getCenter(setting).dy),
      );
      expect(
        tester.getCenter(block).dy,
        greaterThan(tester.getCenter(find.text('编辑器布局')).dy),
      );
      expect(tester.widget<SegmentedButton<bool>>(block).selected, {false});
      await tester.ensureVisible(block);
      expect(tester.getSize(block), tester.getSize(setting));
      await tester.tap(find.descendant(of: block, matching: find.text('固定侧面')));
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).blockEditorFixedToSide, isTrue);
      expect(ThemeSettings.fromJson({}).blockEditorFixedToSide, isFalse);
      await tester.ensureVisible(setting);
      expect(tester.widget<SegmentedButton<bool>>(setting).selected, {false});
      await tester.tap(
        find.descendant(of: setting, matching: find.text('固定侧面')),
      );
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).completionFixedToSide, isTrue);
      await captureDesktop(tester, capture, 'sidebar-completion-setting');
      await tester.tap(find.descendant(of: setting, matching: find.text('跟随')));
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).completionFixedToSide, isFalse);
      expect(ThemeSettings.fromJson({}).completionFixedToSide, isFalse);
      final studio = key('appearance-studio-completion-placement');
      await tester.ensureVisible(studio);
      await tester.pumpAndSettle();
      expect(tester.widget<SegmentedButton<bool>>(studio).selected, {true});
      await tester.tap(find.descendant(of: studio, matching: find.text('跟随')));
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).studioCompletionFixedToSide, isFalse);
      await tester.ensureVisible(setting);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: setting, matching: find.text('固定侧面')),
      );
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).completionFixedToSide, isTrue);
      expect((await reloadTheme(tester)).studioCompletionFixedToSide, isFalse);
      expect(ThemeSettings.fromJson({}).studioCompletionFixedToSide, isTrue);
      expect((await reloadTheme(tester)).blockEditorFixedToSide, isTrue);
      await captureDesktop(tester, capture, 'studio-completion-settings');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'auto-fold after saving an inspiration persists from the creation settings',
    (tester) async {
      await mount(tester, home: const GenSettingsPage());
      final setting = key('appearance-fold-after-inspiration-save');
      await tester.scrollUntilVisible(
        setting,
        300,
        scrollable: find
            .descendant(
              of: find.byType(GenSettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      final toggle = find.descendant(
        of: setting,
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).foldAfterInspirationSave, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect((await reloadTheme(tester)).foldAfterInspirationSave, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'album drag settings align with adjacent rows and keep their control usable when narrow',
    (tester) async {
      final capture = await mountSettings(
        tester,
        page: const GallerySavePage(),
      );
      final controls = key('gallery-drag-feel');
      Future<void> revealControl() async {
        await tester.scrollUntilVisible(
          controls,
          250,
          scrollable: find
              .descendant(
                of: find.byType(GallerySavePage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
      }

      await revealControl();
      final title = find.text('拖动跟手曲线');
      final hint = find.text('调整拖动图库卡片时相邻卡片让位、松手后卡片归位的动画。');
      final otherTitle = find.text(l10nNow.temporaryCollectSaved);
      final otherHint = find.text(l10nNow.temporaryCollectHint);
      final otherIcon = find
          .descendant(
            of: key('appearance-saved-gallery'),
            matching: find.byType(Icon),
          )
          .first;
      expect(tester.getTopLeft(title).dx, tester.getTopLeft(otherTitle).dx);
      expect(tester.getTopLeft(hint).dx, tester.getTopLeft(otherHint).dx);
      expect(
        tester.widget<Text>(title).style,
        tester.widget<Text>(otherTitle).style,
      );
      expect(
        tester.widget<Text>(hint).style,
        tester.widget<Text>(otherHint).style,
      );
      final icon = find.byIcon(Icons.open_with);
      expect(tester.getTopLeft(icon).dx, tester.getTopLeft(otherIcon).dx);
      expect(
        tester.widget<Icon>(icon).size,
        tester.widget<Icon>(otherIcon).size,
      );
      expect(
        tester.getTopLeft(controls).dx,
        greaterThan(tester.getTopRight(title).dx),
      );
      await Scrollable.ensureVisible(tester.element(controls), alignment: .55);
      await tester.pumpAndSettle();
      await captureDesktop(tester, capture, 'gallery-appearance-controls');
      await tester.tap(find.text('微弹'));
      await tester.pumpAndSettle();
      expect(
        (await reloadTheme(tester)).galleryDragFeel,
        GalleryDragFeel.bouncy,
      );

      tester.view.physicalSize = const Size(360, 700);
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(textScale: 1.4));
      await tester.pumpAndSettle();
      await revealControl();
      expect(
        tester.getTopLeft(controls).dy,
        greaterThan(tester.getBottomLeft(hint).dy),
      );
      expect(tester.takeException(), isNull);
      await settlePrefs(tester);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('app font size preserves the system scaling curve', (
    tester,
  ) async {
    container
        .read(themeSettingsProvider.notifier)
        .patch((settings) => settings.copyWith(textScale: 1.25));
    await mount(tester, systemScaler: const _SystemScaler());
    final scaler = MediaQuery.textScalerOf(tester.element(key('outside-text')));
    expect(scaler.scale(14), closeTo(14 * 1.2 * 1.25, .001));
    expect(scaler.scale(28), closeTo(28 * 1.1 * 1.25, .001));
    await settlePrefs(tester);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'maximum app font size leaves settings usable in a narrow window',
    (tester) async {
      container
          .read(themeSettingsProvider.notifier)
          .patch((settings) => settings.copyWith(textScale: 1.4));
      await mount(tester);
      tester.view.physicalSize = const Size(360, 650);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        key('appearance-text-scale'),
        250,
        scrollable: find
            .descendant(
              of: find.byType(AppearancePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(key('appearance-text-scale').hitTestable(), findsOneWidget);
      await tester.ensureVisible(key('appearance-text-scale-reset'));
      await tester.pumpAndSettle();
      await tester.tap(key('appearance-text-scale-reset'));
      await tester.pumpAndSettle();
      expect(container.read(themeSettingsProvider).textScale, 1);
      await settlePrefs(tester);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
}
