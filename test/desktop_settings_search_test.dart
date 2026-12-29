import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/gen_settings.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/desktop/desktop_profile_page.dart';
import 'package:plana_app/features/desktop/desktop_shortcuts.dart';
import 'package:plana_app/features/gallery/save_settings.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/prompt_presets.dart';
import 'package:plana_app/features/profile/gen_settings_page.dart';
import 'package:plana_app/features/profile/manual/manual_search.dart';
import 'package:plana_app/features/profile/widgets/settings_anchor.dart';
import 'package:plana_app/features/profile/widgets/settings_ui.dart';
import 'package:plana_app/features/shell/shell_state.dart';
import 'package:plana_app/l10n/l10n.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

void main() {
  setUpAll(loadDesktopCaptureFonts);
  late ProviderContainer c;
  final capture = GlobalKey();
  Finder key(String name) => find.byKey(ValueKey(name));
  final search = key('profile-settings-search');
  Finder setting(SettingId id) =>
      find.byWidgetPredicate((w) => w is SettingAnchor && w.id == id);

  Future<void> mount(
    WidgetTester t, {
    Size size = const Size(1420, 900),
    double scale = 1,
    String language = 'zh',
  }) async {
    FlutterSecureStorage.setMockInitialValues({});
    final stores = AppStores.ephemeral();
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
      ],
    );
    addTearDown(() {
      c.dispose();
      stores.flushNow();
    });
    c.read(shellIndexProvider.notifier).select(kTabProfile);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    c
        .read(themeSettingsProvider.notifier)
        .patch((s) => s.copyWith(seedKey: 'sakura'));
    final theme = AppTheme.light(const Color(0xFFF5A9C1));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: Locale(language),
            supportedLocales: kSupportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            theme: theme.copyWith(
              platform: TargetPlatform.windows,
              textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const Scaffold(body: DesktopProfilePage()),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.pumpAndSettle();
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Future<void> type(WidgetTester t, String value) async {
    await t.enterText(search, value);
    await t.pumpAndSettle();
  }

  Future<void> enter(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
  }

  test(
    'shortcut storage rejects conflicts, protects editing and allows unbinding',
    () {
      const defaults = DesktopShortcuts();
      expect(
        defaults.conflict(
          DesktopCommand.generate,
          DesktopCommand.create.standard,
        ),
        DesktopCommand.create,
      );
      expect(
        allowedShortcut(
          const SingleActivator(LogicalKeyboardKey.keyV, control: true),
        ),
        isFalse,
      );
      expect(
        allowedShortcut(const SingleActivator(LogicalKeyboardKey.keyQ)),
        isFalse,
      );
      expect(
        allowedShortcut(
          const SingleActivator(LogicalKeyboardKey.f4, alt: true),
        ),
        isFalse,
      );
      final changed = defaults
          .replace(DesktopCommand.rename, null)
          .replace(DesktopCommand.generate, DesktopCommand.rename.standard);
      final keys = DesktopShortcuts.decode(changed.encode());
      expect(keys[DesktopCommand.rename], isNull);
      expect(shortcutLabel(keys[DesktopCommand.generate]!), 'F2');
      expect(DesktopShortcuts.decode('broken').isDefault, isTrue);
      expect(keys.bindings({DesktopCommand.rename: () {}}), isEmpty);
    },
  );

  testWidgets(
    'shortcut groups use settings labels and fixed keys come from the manual',
    (t) async {
      await mount(t);
      await type(t, '快捷键');
      await enter(t);
      expect(find.textContaining('点击按键组合'), findsNothing);
      for (final title in ['创作', '我的']) {
        final label = find.widgetWithText(SettingsLabel, title);
        expect(label, findsOneWidget);
        expect(
          find.ancestor(of: label, matching: find.byType(SettingsCard)),
          findsNothing,
        );
      }
      for (final command in DesktopCommand.values) {
        expect(key('shortcut-${command.name}'), findsOneWidget);
      }
      final fixed = key('fixed-shortcuts');
      final filter = key('fixed-shortcut-search');
      expect(filter, findsNothing);
      // Flutter decodes large asset bundles in an isolate, outside fake time.
      final rows = await t.runAsync(
        () => c.read(fixedShortcutsProvider.future),
      );
      await tap(t, fixed);
      await t.pumpAndSettle();
      final dialog = key('fixed-shortcut-dialog');
      expect(find.descendant(of: dialog, matching: filter), findsOneWidget);
      expect(
        find.descendant(of: fixed, matching: find.byType(ExpansionTile)),
        findsNothing,
      );
      await captureDesktop(t, capture, 'desktop-fixed-shortcuts');
      expect(rows!.length, greaterThanOrEqualTo(30));
      expect(
        rows.any(
          (row) =>
              row.keys.contains('中键') &&
              row.scope.contains('涂抹') &&
              row.scope.contains('打码') &&
              row.action.contains('平移'),
        ),
        isTrue,
      );
      expect(
        rows.any((row) => row.scope == '我的' && row.keys == 'Ctrl + K'),
        isFalse,
      );
      final prev = key('fixed-shortcut-prev');
      final next = key('fixed-shortcut-next');
      expect(t.widget<IconButton>(prev).onPressed, isNull);
      expect(find.text(rows.first.action), findsOneWidget);
      await tap(t, next);
      expect(find.text(rows.first.action), findsNothing);
      await tap(t, prev);
      expect(find.text(rows.first.action), findsOneWidget);
      for (
        var i = 0;
        i < rows.length && t.widget<IconButton>(next).onPressed != null;
        i++
      ) {
        await tap(t, next);
      }
      expect(t.widget<IconButton>(next).onPressed, isNull);
      expect(find.text(rows.last.action), findsOneWidget);
      final anchor = rows.firstWhere(
        (row) => find.text(row.action).evaluate().isNotEmpty,
      );
      t.view.physicalSize = const Size(1100, 540);
      await t.pumpAndSettle();
      expect(find.text(anchor.action), findsOneWidget);
      t.view.physicalSize = const Size(1420, 900);
      await t.pumpAndSettle();
      await t.enterText(filter, 'ctrl+k');
      await t.pumpAndSettle();
      expect(t.widget<IconButton>(prev).onPressed, isNull);
      expect(t.widget<IconButton>(next).onPressed, isNull);
      expect(find.text('聚焦法典搜索框'), findsOneWidget);
      expect(find.text('打开全文快速检索面板'), findsOneWidget);
      expect(find.text('删除选中的标注'), findsNothing);
      final scope = key('fixed-shortcut-scope');
      await tap(t, scope);
      await tap(t, find.text('提示词补全候选').hitTestable());
      expect(find.text('未找到匹配的快捷操作'), findsOneWidget);
      await t.enterText(filter, 'Enter');
      await t.pumpAndSettle();
      expect(find.text('连续插入词条并继续补全'), findsOneWidget);
      expect(find.text('确认或取消当前编辑'), findsNothing);
      expect(find.text('打开全文快速检索面板'), findsNothing);
      await tap(t, scope);
      await tap(t, find.text('全部场景').hitTestable());
      await t.enterText(filter, '删除选中的标注');
      await t.pumpAndSettle();
      expect(find.text('Delete / Backspace'), findsOneWidget);
      await t.enterText(filter, 'zz-unknown');
      await t.pumpAndSettle();
      expect(find.text('未找到匹配的快捷操作'), findsOneWidget);
      await tap(
        t,
        find.descendant(of: dialog, matching: find.byTooltip('清空搜索')),
      );
      expect(find.text(rows.first.action), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(dialog, findsNothing);
      await tap(t, fixed);
      await t.tapAt(const Offset(20, 20));
      await t.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(c.read(desktopShortcutsProvider).isDefault, isTrue);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('shortcut dialog fits a short window with large text', (t) async {
    await mount(t, size: const Size(1060, 540), scale: 1.4);
    await type(t, '快捷键');
    await enter(t);
    await t.runAsync(() => c.read(fixedShortcutsProvider.future));
    await tap(t, key('fixed-shortcuts'));
    await tap(t, key('fixed-shortcut-next'));
    await tap(t, find.byType(CloseButton));
    expect(key('fixed-shortcut-dialog'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'record settings shortcut, reject conflicts, cancel, unbind and restore',
    (t) async {
      await mount(t);
      await type(t, '快捷键');
      await enter(t);
      final button = key('shortcut-search');
      await captureDesktop(t, capture, 'desktop-shortcuts');
      await tap(t, button);
      await t.sendKeyEvent(LogicalKeyboardKey.f2);
      await t.pumpAndSettle();
      expect(find.textContaining('已占用这个快捷键'), findsOneWidget);
      await captureDesktop(t, capture, 'desktop-shortcut-conflict');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(c.read(desktopShortcutsProvider).isDefault, isTrue);
      await tap(t, button);
      await t.sendKeyEvent(LogicalKeyboardKey.f8);
      await t.pumpAndSettle();
      await tap(t, find.text('保存'));
      expect(
        find.descendant(of: button, matching: find.text('F8')),
        findsOneWidget,
      );
      expect(
        c.read(prefsStoreProvider).get(desktopShortcutsKey),
        contains('search'),
      );
      await t.sendKeyEvent(LogicalKeyboardKey.f8);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tap(t, button);
      await tap(t, find.text('解除绑定'));
      expect(c.read(desktopShortcutsProvider)[DesktopCommand.search], isNull);
      await tap(t, find.text('全部恢复默认'));
      expect(c.read(desktopShortcutsProvider).isDefault, isTrue);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('preset settings show compact official controls and whole cards', (
    t,
  ) async {
    await mount(t);
    await pumpUntilComplete(t, c.read(promptPresetsProvider.future));
    final presets = c.read(promptPresetsProvider.notifier);
    await pumpUntilComplete(
      t,
      presets.add(
        name: '画风测试',
        positive:
            'pink flower, hair ornament, cherry blossoms, soft lighting, pastel colors',
        suffixPositive: true,
      ),
    );
    await pumpUntilComplete(
      t,
      presets.add(
        name: '海边的黄昏',
        positive: 'coastal town, golden hour, sunlight, sea breeze',
        negative: 'text, watermark',
      ),
    );
    await tap(t, key('profile-section-presets'));
    final panel = key('preset-panel');
    BorderSide panelBorder() {
      final box = t.widget<Container>(panel).decoration! as BoxDecoration;
      return (box.border! as Border).top;
    }

    final neutral = BorderSide(
      color: Theme.of(t.element(panel)).colorScheme.outlineVariant,
    );
    expect(panelBorder(), neutral);
    expect(find.widgetWithText(SettingsLabel, '适用模型'), findsNothing);
    expect(
      find.descendant(
        of: panel,
        matching: find.byType(SegmentedButton<String>),
      ),
      findsNothing,
    );
    final firstModel = key('preset-model-NAI 5.0 Full');
    final lastModel = key('preset-model-NAI 4.5 Curated');
    expect(t.getSize(firstModel).height, lessThanOrEqualTo(50));
    expect(t.getTopLeft(firstModel).dy, t.getTopLeft(lastModel).dy);
    for (final item in [
      firstModel,
      lastModel,
      key('preset-view-full'),
      key('preset-copy-official'),
    ]) {
      expect(find.descendant(of: panel, matching: item), findsOneWidget);
    }
    expect(
      find.descendant(of: panel, matching: find.byIcon(Icons.circle)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('画风测试')),
      findsNothing,
    );
    expect(find.text('已关闭（无拼接）'), findsNothing);
    expect(find.byIcon(Icons.drag_indicator), findsNothing);
    await t.tap(lastModel);
    await t.pumpAndSettle();
    expect(c.read(generateProvider).params.model, 'NAI 4.5 Curated');
    expect(
      find.descendant(of: lastModel, matching: find.byIcon(Icons.circle)),
      findsOneWidget,
    );
    await t.tap(key('preset-negative-humanFocus'));
    await t.pumpAndSettle();
    expect(panelBorder(), neutral);
    final view = key('preset-view-full');
    final copy = key('preset-copy-official');
    final top = t.getTopLeft(key('preset-positive-standard')).dy;
    expect(t.getBottomRight(view).dy, lessThan(top));
    expect(t.getBottomRight(copy).dy, lessThan(top));
    expect(find.text('已启用'), findsNothing);
    await t.tap(view);
    await t.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);
    expect(find.byType(SelectableText), findsWidgets);
    await t.pump(const Duration(seconds: 1));
    await captureDesktop(t, capture, 'desktop-settings-presets');
    await t.tap(view);
    await t.pumpAndSettle();
    expect(find.text('查看全文'), findsOneWidget);
    await t.tap(copy);
    await t.pumpAndSettle();
    expect(key('prompt-preset-editor-dialog'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await tap(t, find.text('海边的黄昏'));
    expect(panelBorder(), neutral);
    expect(find.text('正在使用自定义'), findsNothing);
    expect(find.textContaining('已启用'), findsNothing);
    final saved = c.read(generateProvider).promptPresetId;
    c.read(generateProvider.notifier).setPromptPreset('none');
    await t.pumpAndSettle();
    await tap(t, key('preset-model-NAI 4.5 Curated'));
    expect(c.read(generateProvider).promptPresetId, saved);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'narrow preset settings keep all model cards reachable at large type',
    (t) async {
      await mount(t, size: const Size(720, 740), scale: 1.4);
      await pumpUntilComplete(t, c.read(promptPresetsProvider.future));
      await tap(t, key('profile-section-presets'));
      final first = key('preset-model-NAI 5.0 Full');
      final last = key('preset-model-NAI 4.5 Curated');
      expect(t.getTopLeft(first).dy, lessThan(t.getTopLeft(last).dy));
      expect(last.hitTestable(), findsOneWidget);
      await t.tap(last);
      await t.pumpAndSettle();
      expect(c.read(generateProvider).params.model, 'NAI 4.5 Curated');
      await t.pump(const Duration(seconds: 1));
      await captureDesktop(t, capture, 'desktop-settings-presets-narrow');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop grouping retains original appearance controls and provider module list',
    (t) async {
      await mount(t);
      expect(find.text('账户、创作偏好与应用设置'), findsNothing);
      final top = t.getTopLeft(search).dy;
      expect(top, lessThan(42));
      expect(top, lessThan(t.getTopLeft(find.text('账户与服务')).dy));
      final generation = key('profile-section-generation');
      final gallery = key('profile-section-gallerySave');
      expect(t.getCenter(generation).dy, lessThan(t.getCenter(gallery).dy));
      expect(
        t.getCenter(gallery).dy,
        lessThan(t.getCenter(key('profile-section-presets')).dy),
      );
      await tap(t, key('profile-section-appearance'));
      expect(setting(SettingId.promptSections), findsNothing);
      expect(setting(SettingId.collectSaved), findsNothing);
      final appearance = [
        SettingId.language,
        SettingId.themeMode,
        SettingId.themeColor,
        SettingId.textScale,
        SettingId.pageAlign,
        SettingId.showAssistant,
        SettingId.collapsiblePrompts,
        SettingId.blockEditorPlace,
        SettingId.workshopAnim,
      ];
      for (int i = 1; i < appearance.length; i++) {
        expect(
          t.getTopLeft(setting(appearance[i])).dy,
          greaterThan(t.getTopLeft(setting(appearance[i - 1])).dy),
        );
      }
      expect(find.byType(Slider), findsOneWidget);
      final cardWidth = t.getSize(setting(SettingId.language)).width;
      for (final control in [
        find.byType(SegmentedButton<ThemeMode>),
        key('appearance-text-scale'),
        find.byType(SegmentedButton<PageAlignment>),
      ]) {
        expect(t.getSize(control).width, greaterThan(cardWidth * .9));
      }
      await captureDesktop(t, capture, 'desktop-z12-appearance');
      await tap(t, generation);
      expect(find.text('生成通知'), findsNothing);
      expect(setting(SettingId.streamGen).hitTestable(), findsOneWidget);
      expect(setting(SettingId.saveFormat), findsNothing);
      expect(find.byType(ReorderableListView), findsOneWidget);
      expect(find.text('Vibe Transfer'), findsOneWidget);
      expect(find.text('提示词与导入规则'), findsOneWidget);
      expect(
        t.getTopLeft(setting(SettingId.modules)).dy,
        greaterThan(
          t.getTopLeft(setting(SettingId.foldAfterInspirationSave)).dy,
        ),
      );
      await captureDesktop(t, capture, 'desktop-z12-generation');
      await Scrollable.ensureVisible(
        t.element(setting(SettingId.modules)),
        alignment: 1,
      );
      await t.pumpAndSettle();
      await captureDesktop(t, capture, 'desktop-z12-modules');
      await tap(t, find.text('Anima'));
      await tap(t, gallery);
      expect(setting(SettingId.foldImageImports), findsNothing);
      expect(setting(SettingId.galleryGroupLayout), findsOneWidget);
      expect(find.text('图库布局与交互'), findsOneWidget);
      await captureDesktop(t, capture, 'desktop-z12-gallery');
      await tap(t, find.text('JPG 有损'));
      expect(c.read(saveSettingsProvider).value?.format, SaveFormat.jpg);
      expect(
        t
            .widget<SegmentedButton<SaveMeta>>(
              find.byType(SegmentedButton<SaveMeta>),
            )
            .onSelectionChanged,
        isNull,
      );
      expect(setting(SettingId.compressQuality), findsOneWidget);
      await tap(t, find.text('WebP'));
      expect(
        t
            .widget<SegmentedButton<SaveMeta>>(
              find.byType(SegmentedButton<SaveMeta>),
            )
            .onSelectionChanged,
        isNotNull,
      );
      await tap(t, generation);
      expect(find.text('Vibe Transfer'), findsNothing);
      expect(t.getTopLeft(search).dy, top);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Windows hides notification search without resetting the saved choice',
    (t) async {
      await mount(t);
      await pumpUntilComplete(
        t,
        c
            .read(genSettingsProvider.notifier)
            .patch((s) => s.copyWith(genNotify: false)),
      );
      await type(t, '生成通知');
      expect(find.text('没有匹配的设置'), findsOneWidget);
      expect(key('profile-result-genNotify'), findsNothing);
      await type(t, '流式生成');
      await enter(t);
      await tap(t, find.text('流式生成'));
      await pumpUntilComplete(t, c.read(appStoresProvider).prefs.idle);
      expect(c.read(genSettingsProvider).value!.genNotify, isFalse);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Android keeps the generation notification switch', (t) async {
    final stores = AppStores.ephemeral();
    final mobile = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(false),
      ],
    );
    addTearDown(() {
      mobile.dispose();
      stores.flushNow();
    });
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: mobile,
        child: MaterialApp(
          theme: AppTheme.light().copyWith(platform: TargetPlatform.android),
          home: const GenSettingsPage(),
        ),
      ),
    );
    await t.pumpAndSettle();
    final enabled = mobile.read(genSettingsProvider).value!.genNotify;
    await tap(t, find.text('生成通知'));
    await pumpUntilComplete(t, stores.prefs.idle);
    expect(mobile.read(genSettingsProvider).value!.genNotify, !enabled);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'settings search ranks labels and aliases, reveals without toggling and handles repeated searches',
    (t) async {
      await mount(t, size: const Size(1260, 710));
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await type(t, '折叠块');
      expect(key('profile-result-foldLibraryImports'), findsOneWidget);
      expect(key('profile-result-foldImageImports'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
      await enter(t);
      expect(
        key('appearance-fold-image-imports').hitTestable(),
        findsOneWidget,
      );
      expect(t.widget<TextField>(search).controller!.text, isEmpty);
      expect(c.read(themeSettingsProvider).foldImageImports, isTrue);
      expect(c.read(promptSectionsEnabledProvider), isTrue);
      await type(t, '暂存 退出');
      await tap(t, key('profile-result-tempExitPolicy'));
      expect(setting(SettingId.tempExitPolicy).hitTestable(), findsOneWidget);
      await type(t, '补全');
      expect(key('profile-result-completionPlace'), findsOneWidget);
      expect(key('profile-result-studioCompletionPlace'), findsOneWidget);
      await captureDesktop(t, capture, 'desktop-z12-search');
      await type(t, '副屏');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(key('appearance-studio-open-mode').hitTestable(), findsOneWidget);
      await captureDesktop(t, capture, 'desktop-z12-reveal');
      await t.pumpAndSettle();
      await type(t, '主题色');
      await enter(t);
      expect(setting(SettingId.themeColor).hitTestable(), findsOneWidget);
      await t.ensureVisible(key('appearance-workshop-draw-animation'));
      await t.pumpAndSettle();
      expect(setting(SettingId.themeColor).hitTestable(), findsNothing);
      await type(t, '主题色');
      await enter(t);
      expect(setting(SettingId.themeColor).hitTestable(), findsOneWidget);
      await type(t, '__no_hits__');
      expect(find.text('没有匹配的设置'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(key('profile-section-appearance'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'search respects IME composition and remains available in compact navigation',
    (t) async {
      await mount(t, size: const Size(620, 640), scale: 1.4);
      expect(key('profile-section-menu'), findsOneWidget);
      await type(t, '图库');
      t.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '图库',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(t.widget<TextField>(search).controller!.text, '图库');
      expect(key('profile-settings-results'), findsOneWidget);
      t.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '图库分组',
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      await t.pumpAndSettle();
      await tap(t, key('profile-result-galleryGroupLayout'));
      expect(
        key('appearance-gallery-group-layout').hitTestable(),
        findsOneWidget,
      );
      expect(key('profile-section-menu'), findsOneWidget);
      await type(t, '压缩质量');
      await enter(t);
      expect(setting(SettingId.saveFormat).hitTestable(), findsOneWidget);
      await type(t, '成块');
      await tap(t, key('profile-search-clear'));
      expect(key('profile-settings-results'), findsNothing);
      t.view.physicalSize = const Size(1130, 650);
      await t.pumpAndSettle();
      expect(key('profile-section-gallerySave'), findsOneWidget);
      expect(
        t.widget<ListTile>(key('profile-section-gallerySave')).selected,
        isTrue,
      );
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'category and conditional search results follow the active preferences',
    (t) async {
      await mount(t, size: const Size(1080, 640));
      await type(t, '图库与保存');
      await enter(t);
      expect(setting(SettingId.saveFormat), findsOneWidget);
      await type(t, '压缩质量');
      expect(key('profile-result-compressQuality'), findsNothing);
      await enter(t);
      await tap(t, find.text('JPG 有损'));
      await type(t, '压缩质量');
      expect(key('profile-result-compressQuality'), findsOneWidget);
      await enter(t);
      expect(setting(SettingId.compressQuality).hitTestable(), findsOneWidget);
      await type(t, '自动重试');
      await enter(t);
      await tap(t, find.text('限流后自动重试'));
      expect(c.read(genSettingsProvider).value?.retryOn429, isFalse);
      await type(t, '重试次数');
      expect(key('profile-result-retryCount'), findsNothing);
      expect(key('profile-result-retryOn429'), findsOneWidget);
      await enter(t);
      expect(setting(SettingId.retryOn429).hitTestable(), findsOneWidget);
      expect(c.read(genSettingsProvider).value?.retryOn429, isFalse);
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final language in ['en', 'ja']) {
    testWidgets('localized search and navigation ($language)', (t) async {
      await mount(t, language: language, size: const Size(930, 740));
      final l = t.element(search).l10n;
      await type(t, l.profileSaveFormat);
      await enter(t);
      expect(setting(SettingId.saveFormat).hitTestable(), findsOneWidget);
      await type(t, l.foldImageImports);
      await enter(t);
      expect(setting(SettingId.foldImageImports).hitTestable(), findsOneWidget);
      await type(t, l.studioOpenMode);
      await enter(t);
      expect(setting(SettingId.studioOpenMode).hitTestable(), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }
}
