import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/ui_prefs.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/ui/image_drop.dart';
import 'package:plana_app/core/util/image_pick.dart';
import 'package:plana_app/features/inspiration/public_tags.dart';
import 'package:plana_app/features/inspiration/tag_editor_page.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'package:plana_app/features/inspiration/widgets/category_sheets.dart';
import 'package:plana_app/features/inspiration/widgets/tag_card.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final capture = GlobalKey();
  late Directory root;
  late AppStores stores;
  late ProviderContainer container;
  late TagCategoryDef custom;
  Finder key(String name) => find.byKey(ValueKey(name));

  setUpAll(loadDesktopCaptureFonts);
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('plana_category_desktop_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (_) async => root.path,
    );
    stores = AppStores.ephemeral();
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        publicTagsProvider.overrideWith((ref, cat) async => []),
      ],
    );
    await container.read(tagLibraryProvider.future);
    custom = await container
        .read(tagLibraryProvider.notifier)
        .addCategory(
          label: '服装',
          iconName: 'Shirt',
          layout: TagCardLayout.portrait,
        );
  });
  tearDown(() {
    container.dispose();
    stores.flushNow();
    syncCustomTagCategories(const []);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    root.deleteSync(recursive: true);
  });

  Future<void> mount(WidgetTester tester, {bool dark = false}) async {
    tester.view.physicalSize = const Size(1100, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = dark ? AppTheme.dark() : AppTheme.light();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme.copyWith(
              platform: TargetPlatform.windows,
              textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    TextButton(
                      onPressed: () => showCategoryManagerSheet(context),
                      child: const Text('管理类别'),
                    ),
                    TextButton(
                      onPressed: () => showTagEditor(
                        context,
                        cat: TagCategory.character,
                        categories: [
                          TagCategory.character,
                          custom.key,
                          TagCategory.other,
                        ],
                        lastPageKey: 'sectionSave',
                        draft: (
                          name: '测试条目',
                          positive: 'blue dress, ribbon',
                          negative: 'bad hands',
                          tags: ['常用'],
                        ),
                      ),
                      child: const Text('编辑条目'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await pumpUntilComplete(
      tester,
      container.read(tagLibraryProvider.notifier).settled,
    );
    await pumpUntilComplete(tester, stores.flushForExit());
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'category manager creates a text category and protects builtin rows',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('管理类别'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('删除'), findsNWidgets(3)); // scene, other and custom
      await tester.tap(find.text('新建类别'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '创建类别'))
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), '服装');
      await tester.pump();
      expect(find.text('已有同名类别'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '动作');
      await tester.pumpAndSettle();
      await tester.tap(find.text('无图'));
      await tester.pumpAndSettle();
      final preview = key('category-tab-preview');
      expect(
        find.descendant(of: preview, matching: find.text('动作')),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Icons.wb_sunny_outlined));
      await tester.pump();
      expect(
        find.descendant(
          of: preview,
          matching: find.byIcon(Icons.wb_sunny_outlined),
        ),
        findsOneWidget,
      );
      await captureDesktop(tester, capture, 'category-create-dialog');
      await tester.tap(find.text('创建类别'));
      await pumpUntil(
        tester,
        () => container.read(tagLibraryProvider).value!.customDefs.length == 2,
      );
      await tester.pumpAndSettle();
      expect(
        container.read(tagLibraryProvider).value!.customDefs.last.hasPreview,
        isFalse,
      );
      await captureDesktop(tester, capture, 'category-manager-dialog');
      final added = container
          .read(tagLibraryProvider)
          .requireValue
          .customDefs
          .last;
      final row = find.byKey(ValueKey(added.webId));
      final order = container
          .read(tagLibraryProvider)
          .requireValue
          .visibleTabKeys;
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('上移')),
      );
      await tester.pumpAndSettle();
      expect(
        container
            .read(tagLibraryProvider)
            .requireValue
            .visibleTabKeys
            .indexOf(added.webId),
        order.indexOf(added.webId) - 1,
      );
      await tester.tap(find.descendant(of: row, matching: find.text('动作')));
      await tester.pumpAndSettle();
      expect(find.text('编辑类别'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '招手');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: row, matching: find.text('动作')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('编辑')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '招手');
      await tester.pump();
      await tester.tap(find.text('保存'));
      await pumpUntil(
        tester,
        () =>
            container
                .read(tagLibraryProvider)
                .requireValue
                .customDefs
                .last
                .label ==
            '招手',
      );
      expect(
        container
            .read(tagLibraryProvider)
            .requireValue
            .customDefs
            .last
            .iconName,
        'Sun',
      );
      await finish(tester);
    },
  );

  testWidgets(
    'category names limit committed characters after Windows IME selection',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('管理类别'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建类别'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.showKeyboard(field);
      final name = tester.widget<TextField>(field).controller!;
      final create = find.widgetWithText(FilledButton, '创建类别');
      final preview = key('category-tab-preview');
      void update(String text, {int? composingFrom}) {
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
            composing: composingFrom == null
                ? TextRange.empty
                : TextRange(start: composingFrom, end: text.length),
          ),
        );
      }

      const spelling = "a'san'da'wang'da'da";
      update('夏日$spelling', composingFrom: 2);
      await tester.pump();
      expect(name.value.composing.textInside(name.text), spelling);
      expect(find.text('2 / 8'), findsOneWidget);
      expect(
        find.descendant(of: preview, matching: find.text('夏日')),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(create).onPressed, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      update('夏日阿三大王大大');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(field, findsOneWidget);
      expect(name.text, '夏日阿三大王大大');
      expect(find.text('8 / 8'), findsOneWidget);

      name.selection = TextSelection(
        baseOffset: 0,
        extentOffset: name.text.length,
      );
      update(spelling, composingFrom: 0);
      await tester.pump();
      expect(name.text, spelling);
      const candidate = '灵感类别输入测试完成';
      update(candidate, composingFrom: 0);
      await tester.pump();
      expect(name.text, candidate);
      expect(tester.widget<FilledButton>(create).onPressed, isNull);
      // Windows can end composition with an otherwise identical editing value.
      update(candidate);
      await tester.pump();
      const result = '灵感类别输入测试';
      expect(name.text, result);
      expect(name.selection, TextSelection.collapsed(offset: result.length));
      expect(
        find.descendant(of: preview, matching: find.text(result)),
        findsOneWidget,
      );
      await tester.tap(create);
      await pumpUntil(
        tester,
        () =>
            container
                .read(tagLibraryProvider)
                .requireValue
                .customDefs
                .last
                .label ==
            result,
      );
      await finish(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'category rename pastes over a full name without splitting a grapheme',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('管理类别'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('角色'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.enterText(field, '一二三四五六七八');
      final name = tester.widget<TextField>(field).controller!;
      name.selection = TextSelection(
        baseOffset: 0,
        extentOffset: name.text.length,
      );
      const expected = '春夏秋冬风花雪👩‍🎨';
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': '$expected月光'} : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester
          .state<EditableTextState>(find.byType(EditableText))
          .pasteText(SelectionChangedCause.keyboard);
      await tester.pump();
      expect(name.text, expected);
      expect(name.selection, TextSelection.collapsed(offset: expected.length));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpUntil(
        tester,
        () =>
            container
                .read(tagLibraryProvider)
                .requireValue
                .labels['character'] ==
            expected,
      );
      await finish(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'category rows drag immediately and the overflowing list scrolls independently',
    (tester) async {
      final notifier = container.read(tagLibraryProvider.notifier);
      for (var i = 0; i < 12; i++) {
        await pumpUntilComplete(
          tester,
          notifier.addCategory(
            label: '分类$i',
            iconName: 'Sun',
            layout: TagCardLayout.square,
          ),
        );
      }
      await mount(tester);
      await tester.tap(find.text('管理类别'));
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<Scrollbar>(key('category-manager-scrollbar'))
          .controller!;
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      final footerAt = tester.getCenter(find.text('新建类别'));
      final current = container
          .read(tagLibraryProvider)
          .requireValue
          .visibleTabKeys;
      final row = find.byKey(ValueKey(current.first));
      final next = find.byKey(ValueKey(current[1]));
      expect(find.byIcon(Icons.drag_indicator), findsNothing);
      final start = tester.getTopLeft(row) + const Offset(58, 20);
      final distance = tester.getTopLeft(next).dy - tester.getTopLeft(row).dy;
      final drag = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      for (var step = 1; step <= 8; step++) {
        await drag.moveTo(start + Offset(0, distance * step / 8));
        await tester.pump(const Duration(milliseconds: 8));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(
        container.read(tagLibraryProvider).requireValue.visibleTabKeys.take(2),
        [current[1], current.first],
      );
      expect(find.byType(TextField), findsNothing);
      final listRect = tester.getRect(key('category-manager-scrollbar'));
      final thumb = await tester.startGesture(
        Offset(listRect.right - 4, listRect.top + 12),
        kind: PointerDeviceKind.mouse,
      );
      await thumb.moveBy(Offset(0, listRect.height - 32));
      await thumb.up();
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(tester.getCenter(find.text('新建类别')), footerAt);
      await captureDesktop(tester, capture, 'category-manager-scroll');
      await tester.tap(find.text('新建类别'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('返回管理'));
      await tester.pumpAndSettle();
      expect(key('category-manager-scrollbar'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await finish(tester);
    },
  );

  testWidgets(
    'category switch keeps one desktop dialog, draft, tags and dropped preview',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('编辑条目'));
      await tester.pumpAndSettle();
      final bytes = Uint8List.fromList(
        img.encodePng(
          img.fill(
            img.Image(width: 24, height: 32, numChannels: 4),
            color: img.ColorRgba8(60, 120, 210, 255),
          ),
        ),
      );
      final region = tester.widget<ImageDropRegion>(
        key('tag-preview-image-drop'),
      );
      await region.onDrop!([
        PickedImage('cover.png', bytes),
      ], ImageDropPayload.image(name: 'cover.png', load: () async => bytes));
      await tester.pumpAndSettle();
      await tester.tap(key('tag-editor-category'));
      await tester.pumpAndSettle();
      final title = tester.getRect(key('tag-editor-category'));
      final firstOption = tester.getRect(
        key('tag-editor-destination-character'),
      );
      expect(
        firstOption.top,
        inInclusiveRange(title.bottom, title.bottom + 24),
      );
      expect(firstOption.left, closeTo(title.left, 12));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('tag-editor-dialog'), findsOneWidget);
      expect(key('tag-editor-destination-character'), findsNothing);
      await tester.tap(key('tag-editor-category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('服装'));
      await tester.pumpAndSettle();
      expect(key('tag-editor-dialog'), findsOneWidget);
      expect(find.text('新建服装'), findsOneWidget);
      expect(find.widgetWithText(TextField, '测试条目'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'blue dress, ribbon'),
        findsOneWidget,
      );
      expect(find.byType(Image), findsWidgets);
      await captureDesktop(tester, capture, 'batch9-category-editor');
      tester.view.physicalSize = const Size(520, 760);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await captureDesktop(tester, capture, 'batch9-category-editor-narrow');
      tester.view.physicalSize = const Size(1100, 850);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await pumpUntil(
        tester,
        () => container.read(tagLibraryProvider).value!.entries.isNotEmpty,
      );
      await pumpUntil(
        tester,
        () => key('tag-editor-dialog').evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      final saved = container.read(tagLibraryProvider).value!.entries.single;
      expect(saved.category, custom.key);
      expect(saved.negative, 'bad hands');
      expect(saved.tags, ['常用']);
      expect(File(saved.previews.single).readAsBytesSync(), bytes);
      expect(
        container.read(uiPrefsProvider).lastPages['sectionSave'],
        custom.webId,
      );
      expect(key('tag-editor-dialog'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'text-only categories render prompts instead of image placeholders',
    (tester) async {
      final def = TagCategoryDef.custom(
        id: 'c_text',
        label: '动作',
        iconName: 'Hand',
        layout: TagCardLayout.none,
      );
      syncCustomTagCategories([def]);
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 240,
            height: 200,
            child: TagCard(
              entry: TagEntry(
                id: 'a',
                category: def.key,
                name: '招手',
                positive: 'waving, smile',
              ),
              selected: false,
              isPublic: false,
              onTap: () {},
              onLongPress: () {},
            ),
          ),
        ),
      );
      expect(find.byType(TagCardPreview), findsNothing);
      expect(find.text('waving, smile'), findsOneWidget);
      await finish(tester);
    },
  );
}
