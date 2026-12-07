import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/util/png_meta.dart';
import 'package:plana_app/features/import/image_metadata.dart';
import 'package:plana_app/features/generate/models.dart' show samplers;
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/save_settings.dart';
import 'package:plana_app/features/gallery/result_clipboard.dart';
import 'package:plana_app/features/tools/metadata_draft.dart';
import 'package:plana_app/features/tools/metadata_export_templates.dart';
import 'package:plana_app/features/tools/metadata_processing.dart';
import 'package:plana_app/features/tools/metadata_tool_page.dart';
import 'support/pump_until.dart';

class _Picker extends FilePicker {
  late Uint8List bytes;
  String? path;
  String? directory;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([
    PlatformFile(
      name: 'sample.png',
      path: path,
      size: bytes.length,
      bytes: bytes,
    ),
  ]);
  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => directory;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FilePicker original;
  late _Picker picker;
  late Directory temp;
  late AppStores stores;
  setUpAll(() async {
    FilePicker.platform = _Picker();
    if (Platform.isWindows) {
      await (FontLoader('MaterialIcons')..addFont(
            File(
              '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
      await (FontLoader('Microsoft YaHei')..addFont(
            File(
              r'C:\Windows\Fonts\msyh.ttc',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  setUp(() async {
    original = FilePicker.platform;
    picker = _Picker();
    picker.bytes = await writeCustomMetadataPng(
      await File('assets/app_icon.png').readAsBytes(),
      '1girl, white hair, cherry blossoms',
    );
    FilePicker.platform = picker;
    temp = Directory.systemTemp.createTempSync('plana_metadata_ui_');
    stores = AppStores.ephemeral();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('gal'),
      (_) async =>
          throw StateError('Desktop export must not use the phone gallery'),
    );
  });
  tearDown(() async {
    stores.flushNow();
    FilePicker.platform = original;
    // FileImage decodes finish off-thread; Windows may briefly retain a read
    // handle after the last thumbnail unmounts. Only retry that sharing error.
    for (var attempt = 0; ; attempt++) {
      try {
        await temp.delete(recursive: true);
        break;
      } on FileSystemException catch (error) {
        if (error.osError?.errorCode != 32 || attempt >= 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('gal'),
      null,
    );
  });

  final capture = GlobalKey();
  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1120, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          desktopModeProvider.overrideWithValue(true),
          appStoresProvider.overrideWithValue(stores),
        ],
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light().copyWith(
              textTheme: AppTheme.light().textTheme.apply(
                fontFamily: 'Microsoft YaHei',
              ),
            ),
            home: const Scaffold(
              body: SingleChildScrollView(
                key: PageStorageKey('desktop-tools-scroll'),
                padding: EdgeInsets.all(24),
                child: MetadataToolView(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tapIO(WidgetTester tester, Finder target, {File? output}) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(target);
      if (output != null) {
        for (
          var i = 0;
          i < 100 && (!output.existsSync() || output.lengthSync() == 0);
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await tester.pump();
    });
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> nameTemplate(WidgetTester tester, String name) async {
    await tester.enterText(key('metadata-template-name'), name);
    await tester.pump();
    await tapVisible(tester, find.widgetWithText(FilledButton, '保存'));
  }

  Future<void> screenshot(
    WidgetTester tester,
    String name, {
    bool showHeading = true,
  }) async {
    if (Platform.environment['PLANA_DESKTOP_CAPTURE'] != '1') return;
    if (showHeading) await tester.ensureVisible(find.text('单张处理'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        'build/windows-validation/$name.png',
      ).writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets(
    'removing the current image clears its draft and keeps the file and output folder',
    (tester) async {
      final source = File('${temp.path}/source.png')
        ..writeAsBytesSync(picker.bytes);
      picker.path = source.path;
      await mount(tester);
      final remove = key('metadata-remove-image');
      expect(tester.widget<OutlinedButton>(remove).onPressed, isNull);
      await tapIO(tester, key('metadata-select-image'));
      final container = ProviderScope.containerOf(tester.element(remove));
      container
          .read(metadataDraftProvider.notifier)
          .setOutputDirectory(temp.path);
      expect(container.read(metadataDraftProvider).imagePath, source.path);
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(remove).onPressed, isNull);
      expect(container.read(metadataDraftProvider).imagePath, isNull);
      expect(container.read(metadataDraftProvider).fields['prompt'], isEmpty);
      expect(container.read(metadataDraftProvider).outputDirectory, temp.path);
      expect(find.text(source.path), findsNothing);
      expect(source.readAsBytesSync(), orderedEquals(picker.bytes));
      stores.flushNow();
      await tester.pumpWidget(const SizedBox());
      await mount(tester);
      expect(tester.widget<OutlinedButton>(remove).onPressed, isNull);
      expect(find.text(source.path), findsNothing);
    },
  );

  testWidgets(
    'batch strip leaves vertical wheel to the page and supports Shift wheel, drag and arrows',
    (tester) async {
      final input = Directory('${temp.path}/strip')..createSync();
      for (var i = 0; i < 20; i++) {
        File(
          '${input.path}/image${i.toString().padLeft(2, '0')}.png',
        ).writeAsBytesSync(picker.bytes);
      }
      // The compact header leaves this page unscrollable in taller windows.
      await mount(tester, size: const Size(1120, 850));
      // Load fixture thumbnails outside FakeAsync before scrolling exposes
      // them, so file reads can finish even if a card immediately unmounts.
      await tester.runAsync(() async {
        final context = tester.element(find.byType(MetadataToolView));
        for (final file in input.listSync().whereType<File>()) {
          if (!context.mounted) return;
          await precacheImage(
            ResizeImage(FileImage(file), width: 240),
            context,
          );
        }
      });
      await tester.tap(find.text('批量处理'));
      await tester.pumpAndSettle();
      picker.directory = input.path;
      await tapIO(tester, key('metadata-browse-input'));
      final scrollbar = key('metadata-preview-scrollbar');
      final controller = tester.widget<Scrollbar>(scrollbar).controller!;
      expect(controller.offset, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.offset, 148);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一张（→）'));
      await tester.pumpAndSettle();
      expect(controller.offset, 148);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.offset, 296);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(controller.offset, 148);

      controller.jumpTo(0);
      await tester.pumpAndSettle();
      final rect = tester.getRect(scrollbar);
      final thumb = await tester.startGesture(
        Offset(rect.left + 30, rect.bottom - 4),
        kind: ui.PointerDeviceKind.mouse,
      );
      await thumb.moveBy(const Offset(200, 0));
      await tester.pump();
      await thumb.up();
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(300));

      controller.jumpTo(0);
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(
        rect.center,
        kind: ui.PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(-20, 0));
      await tester.pump();
      await drag.moveBy(const Offset(-180, 0));
      await tester.pump(const Duration(milliseconds: 300));
      await drag.up();
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(100));
      expect(find.byType(Dialog), findsNothing);
      final beforeWheel = controller.offset;
      final page = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byKey(const PageStorageKey('desktop-tools-scroll')),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final beforePageWheel = page.pixels;
      expect(page.maxScrollExtent, greaterThan(0));
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: rect.center,
          scrollDelta: const Offset(0, 80),
          kind: ui.PointerDeviceKind.mouse,
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.offset, beforeWheel);
      expect(page.pixels, greaterThan(beforePageWheel));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final pageBeforeShift = page.pixels;
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(scrollbar),
          scrollDelta: const Offset(0, 80),
          kind: ui.PointerDeviceKind.mouse,
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(controller.offset, closeTo(beforeWheel + 80, .1));
      expect(page.pixels, pageBeforeShift);
      expect(find.text('图片预览 · 20 张 · 已选 20'), findsOneWidget);

      await tester.tap(key('metadata-input-directory'));
      await tester.pumpAndSettle();
      final beforeEditing = controller.offset;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      expect(controller.offset, beforeEditing);
      await screenshot(tester, 'windows17-metadata-strip');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      // Images exposed by scrolling may still be finishing their file reads.
      await tester.runAsync(() async {
        for (
          var i = 0;
          i < 50 && PaintingBinding.instance.imageCache.pendingImageCount > 0;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
    },
  );

  testWidgets(
    'sampler filters typed names and always opens the full list below the arrow',
    (tester) async {
      await mount(tester, size: const Size(900, 640));
      final field = key('metadata-field-sampler');
      final toggle = key('metadata-sampler-toggle');
      final menu = key('metadata-sampler-options');
      final seed = key('metadata-field-seed');
      String value() => tester.widget<TextField>(field).controller!.text;

      await Scrollable.ensureVisible(tester.element(field), alignment: 1);
      await tester.pumpAndSettle();
      expect(value(), 'k_euler_ancestral');
      await tester.tap(toggle, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final anchor = tester.getRect(field);
      final panel = tester.getRect(menu);
      expect(panel.left, closeTo(anchor.left, 1));
      expect(panel.width, closeTo(anchor.width, 1));
      expect(panel.top, closeTo(anchor.bottom, 3));
      expect(panel.height, greaterThanOrEqualTo(80));
      expect(panel.bottom, lessThanOrEqualTo(640));
      Iterable<String?> menuLabels() => tester
          .widgetList<Text>(
            find.descendant(of: menu, matching: find.byType(Text)),
          )
          .map((label) => label.data);
      expect(menuLabels(), orderedEquals(samplers));
      expect(find.text('DPM++ SDE').hitTestable(), findsOneWidget);
      await screenshot(tester, 'metadata-sampler-dropdown', showHeading: false);

      await tester.enterText(field, 'dpm++');
      await tester.pumpAndSettle();
      expect(
        menuLabels(),
        orderedEquals(['DPM++ 2S A', 'DPM++ 2M SDE', 'DPM++ 2M', 'DPM++ SDE']),
      );
      await tester.enterText(field, 'my_sampler_v3');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的采样器'), findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(value(), 'my_sampler_v3');
      expect(menuLabels(), orderedEquals(samplers));
      await tester.tap(find.text('Euler').hitTestable());
      await tester.pumpAndSettle();
      expect(value(), 'k_euler');
      expect(menu, findsNothing);

      await tester.enterText(field, 'K_DpMpP_2s');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(value(), 'k_dpmpp_2s_ancestral');
      expect(menu, findsNothing);

      await tester.enterText(field, 'custom-A/2');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(value(), 'custom-A/2');
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(seed);
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(value(), 'custom-A/2');
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(value(), 'custom-A/2');
      await tester.pumpWidget(const SizedBox());
      await pumpUntilComplete(tester, stores.flushForExit());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'closing the app preserves unfinished single-image edits independently of gallery transfers',
    (tester) async {
      final source = File('${temp.path}/sample.png')
        ..writeAsBytesSync(picker.bytes);
      picker.path = source.path;
      await pumpUntilComplete(
        tester,
        stores.prefs.write(
          key: 'save_settings',
          value: '{"meta":"custom","customPrompt":"旧版提示词"}',
        ),
      );
      await mount(tester);
      String field(String name) => tester
          .widget<TextField>(key('metadata-field-$name'))
          .controller!
          .text;
      expect(field('prompt'), '旧版提示词');
      await tapIO(tester, key('metadata-select-image'));
      await tester.enterText(key('metadata-field-prompt'), '正向, cat');
      await tester.enterText(key('metadata-field-uc'), '负向, blur');
      await tester.enterText(key('metadata-field-sampler'), 'custom-A/2');
      await tester.tap(key('metadata-field-seed'));
      await tester.ensureVisible(find.text('SMEA'));
      await tester.tap(find.text('SMEA'));
      await tester.pump();
      await tester.tap(find.text('SMEA Dynamic'));
      await tester.ensureVisible(find.text('更多参数'));
      await tester.tap(find.text('更多参数'));
      await tester.pumpAndSettle();
      await tester.enterText(key('metadata-field-strength'), '0.42');
      await tester.enterText(key('metadata-output-directory'), temp.path);
      // Close with an unfinished numeric edit, before the autosave timer fires.
      await tester.enterText(key('metadata-field-steps'), '');
      await tester.pumpWidget(const SizedBox());
      await pumpUntilComplete(tester, stores.flushForExit());
      stores = (await tester.runAsync(
        () => AppStores.open(rootOverride: stores.desktopOutput.root.parent),
      ))!;
      await mount(tester);
      await pumpUntil(tester, () => find.text('完整信息与导入').evaluate().isNotEmpty);
      expect(field('prompt'), '正向, cat');
      expect(field('uc'), '负向, blur');
      expect(field('sampler'), 'custom-A/2');
      expect(field('steps'), '');
      expect(field('strength'), '0.42');
      expect(
        tester
            .widget<TextField>(key('metadata-output-directory'))
            .controller!
            .text,
        temp.path,
      );
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'SMEA Dynamic'))
            .selected,
        isTrue,
      );
      final container = ProviderScope.containerOf(
        tester.element(key('desktop-metadata-tool')),
        listen: false,
      );
      Future<Uint8List> transfer(SaveFormat format) async {
        final settings = await container.read(saveSettingsProvider.future);
        return (await prepareImageTransfer(
          load: () async => picker.bytes,
          settings: Future.value(settings.copyWith(format: format)),
        )).bytes;
      }

      await tester.runAsync(() async {
        final original = await extractImageMetadata(
          await transfer(SaveFormat.png),
        );
        expect(original?.prompt, '旧版提示词');
      });
      await tester.enterText(key('metadata-field-steps'), '41');
      await tester.enterText(key('metadata-field-seed'), '123456');
      final single = File('${temp.path}/sample_custom.png');
      await tapIO(tester, key('metadata-write-single'), output: single);
      await tapVisible(tester, key('metadata-save-as-template'));
      await nameTemplate(tester, 'Signature');
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tapVisible(tester, key('metadata-remove-image'));
      expect(field('prompt'), isEmpty);
      await tester.runAsync(() async {
        final expected = metadataComment(
          await extractImageMetadata(await single.readAsBytes()),
        );
        expect(expected, containsPair('sampler', 'custom-A/2'));
        expect(expected, containsPair('steps', 41));
        expect(expected, containsPair('seed', 123456));
        expect(expected, containsPair('strength', .42));
        expect(expected, containsPair('sm_dyn', true));
        expect(expected, containsPair('prompt', '正向, cat'));
        expect(expected, containsPair('uc', '负向, blur'));
        for (final format in [SaveFormat.png, SaveFormat.webp]) {
          final actual = await extractImageMetadata(await transfer(format));
          expect(metadataComment(actual), expected, reason: format.name);
        }
      });
      await tester.pumpWidget(const SizedBox());
      await pumpUntilComplete(tester, stores.flushForExit());
    },
  );

  testWidgets(
    'manage named templates, switch the active one and explicitly copy to single image',
    (tester) async {
      await mount(tester);
      final exportTab = find.text('导出模板').first;
      final prompt = key('metadata-field-prompt');
      String promptText() => tester.widget<TextField>(prompt).controller!.text;
      expect(
        tester.getCenter(exportTab).dx,
        greaterThan(tester.getCenter(find.text('批量处理')).dx),
      );
      await tester.enterText(prompt, 'signature');
      await tapVisible(tester, key('metadata-save-as-template'));
      await nameTemplate(tester, 'Signature');
      await tester.enterText(prompt, 'single draft');
      await tapVisible(tester, exportTab);
      final selector = key('metadata-template-selector');
      expect(selector, findsOneWidget);
      expect(promptText(), 'signature');
      final c = ProviderScope.containerOf(tester.element(selector));
      await tapVisible(tester, find.byTooltip('新建模板'));
      await tester.enterText(key('metadata-template-name'), ' Signature ');
      await tester.pump();
      expect(find.text('已有同名模板'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNull,
      );
      await nameTemplate(tester, 'Empty');
      expect(promptText(), isEmpty);
      await tester.enterText(prompt, 'second signature');
      await tapVisible(tester, find.byTooltip('重命名模板'));
      await nameTemplate(tester, 'Alternate');
      expect(c.read(metadataExportTemplatesProvider).active.name, 'Alternate');
      await screenshot(tester, 'metadata-named-export-templates');
      await tapVisible(tester, selector);
      final anchor = tester.getRect(selector);
      final first = tester.getRect(key('metadata-template-selector-option-0'));
      expect(anchor.width, 320);
      expect(first.left, closeTo(anchor.left, 2));
      expect(first.width, closeTo(anchor.width, 2));
      expect(first.top, greaterThanOrEqualTo(anchor.bottom));
      await screenshot(
        tester,
        'metadata-fixed-template-menu',
        showHeading: false,
      );
      await tapVisible(tester, find.text('Signature').hitTestable().last);
      expect(promptText(), 'signature');
      await tapVisible(tester, find.text('单张处理'));
      expect(promptText(), 'single draft');
      await tapVisible(tester, key('metadata-apply-template'));
      expect(promptText(), 'signature');
      await tapVisible(tester, exportTab);
      await tapVisible(tester, find.byTooltip('删除模板'));
      await tapVisible(tester, find.text('取消'));
      expect(c.read(metadataExportTemplatesProvider).entries, hasLength(3));
      await tapVisible(tester, find.byTooltip('删除模板'));
      await tapVisible(tester, find.widgetWithText(FilledButton, '删除'));
      expect(c.read(metadataExportTemplatesProvider).active.name, 'Alternate');
      expect(promptText(), 'second signature');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await pumpUntilComplete(tester, stores.flushForExit());
    },
  );

  testWidgets(
    'the template menu scrolls within the window and dismisses without changing the active template',
    (tester) async {
      await mount(tester, size: const Size(440, 640));
      await tapVisible(tester, find.text('导出模板'));
      final selector = key('metadata-template-selector');
      final c = ProviderScope.containerOf(tester.element(selector));
      final store = c.read(metadataExportTemplatesProvider.notifier);
      for (var i = 1; i <= 20; i++) {
        store.add('Template $i', MetadataDraft(fields: MetadataDraft.defaults));
      }
      await tester.pumpAndSettle();
      await tapVisible(tester, selector);
      final selected = key('metadata-template-selector-option-20');
      final scroll = find
          .ancestor(of: selected, matching: find.byType(SingleChildScrollView))
          .first;
      final panel = tester.getRect(scroll);
      final field = tester.getRect(selector);
      expect(panel.top, greaterThanOrEqualTo(field.bottom));
      expect(panel.height, lessThanOrEqualTo(280));
      expect(panel.width, closeTo(field.width, 2));
      expect(panel.right, lessThanOrEqualTo(440));
      await tester.ensureVisible(selected);
      expect(selected.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(selected, findsNothing);
      expect(c.read(metadataExportTemplatesProvider).selected, 20);
      await tapVisible(tester, selector);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(selected, findsNothing);
      expect(c.read(metadataExportTemplatesProvider).selected, 20);
      tester.widget<OutlinedButton>(selector).focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(selected, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(selected, findsNothing);
      expect(c.read(metadataExportTemplatesProvider).selected, 19);
      await tester.pumpWidget(const SizedBox());
      await pumpUntilComplete(tester, stores.flushForExit());
    },
  );

  testWidgets('advanced parameters adapt to the form width and retain edits', (
    tester,
  ) async {
    await mount(tester);
    final advanced = find.text('更多参数');
    final schedule = key('metadata-field-noise_schedule');
    final rescale = key('metadata-field-cfg_rescale');
    final strength = key('metadata-field-strength');
    final noise = key('metadata-field-noise');
    await tester.ensureVisible(advanced);
    final scheme = Theme.of(tester.element(advanced)).colorScheme;
    Color? chipFill(String label) {
      final chip = find.widgetWithText(FilterChip, label);
      final ink = find.descendant(of: chip, matching: find.byType(Ink)).first;
      return (tester.widget<Ink>(ink).decoration! as ShapeDecoration).color;
    }

    expect(chipFill('SMEA'), scheme.surfaceContainerLow);
    expect(chipFill('SMEA Dynamic'), scheme.surfaceContainerLow);
    await tester.tap(find.widgetWithText(FilterChip, 'SMEA'));
    await tester.pumpAndSettle();
    expect(chipFill('SMEA'), isNot(scheme.surfaceContainerLow));
    expect(chipFill('SMEA Dynamic'), scheme.surfaceContainerLow);
    await tester.tap(find.widgetWithText(FilterChip, 'SMEA Dynamic'));
    await tester.pumpAndSettle();
    expect(chipFill('SMEA Dynamic'), chipFill('SMEA'));
    await tester.tap(find.widgetWithText(FilterChip, 'SMEA'));
    await tester.pumpAndSettle();
    expect(chipFill('SMEA Dynamic'), scheme.surfaceContainerLow);
    final moreButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '更多参数'),
    );
    expect(moreButton.style!.foregroundColor!.resolve({}), scheme.onSurface);
    final smea = tester.getRect(find.text('SMEA'));
    expect(tester.getCenter(advanced).dy, closeTo(smea.center.dy, 2));
    expect(tester.getRect(advanced).left, greaterThan(smea.right));
    expect(schedule, findsNothing);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    await tester.ensureVisible(schedule);
    final titleStyle = tester.widget<Text>(find.text('生成参数')).style;
    for (final name in ['噪声调度', 'CFG Rescale', '重绘强度', '噪声强度']) {
      expect(tester.widget<Text>(find.text(name)).style, titleStyle);
    }
    expect(
      tester.getRect(schedule).left,
      tester.getRect(key('metadata-field-steps')).left,
    );
    expect(
      tester.getRect(noise).right,
      closeTo(tester.getRect(key('metadata-field-sampler')).right, .01),
    );
    for (final field in [rescale, strength, noise]) {
      expect(tester.getTopLeft(field).dy, tester.getTopLeft(schedule).dy);
    }
    await screenshot(tester, 'toolbox-metadata-advanced', showHeading: false);
    await tester.tap(schedule);
    await tester.pumpAndSettle();
    await tester.tap(find.text('karras'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(schedule).controller!.text, 'karras');
    await tester.enterText(schedule, 'custom-schedule');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.ensureVisible(advanced);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    expect(schedule, findsNothing);
    await tester.tap(advanced);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(schedule).controller!.text,
      'custom-schedule',
    );
    expect(tester.getSize(schedule).height, lessThan(80));
    tester.view.physicalSize = const Size(540, 650);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(schedule).dy, tester.getTopLeft(rescale).dy);
    expect(
      tester.getTopLeft(strength).dy,
      greaterThan(tester.getBottomLeft(schedule).dy),
    );
    expect(tester.getTopLeft(strength).dy, tester.getTopLeft(noise).dy);
    tester.view.physicalSize = const Size(350, 650);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(rescale).dy,
      greaterThan(tester.getBottomLeft(schedule).dy),
    );
    expect(
      tester.widget<TextField>(schedule).controller!.text,
      'custom-schedule',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'single image reads hidden parameters, retains edits across tabs and exports a copy to the chosen folder',
    (tester) async {
      await mount(tester);
      await tapIO(tester, key('metadata-select-image'));
      expect(find.text('完整信息与导入'), findsOneWidget);
      expect(
        tester.widget<TextField>(key('metadata-field-prompt')).controller!.text,
        '1girl, white hair, cherry blossoms',
      );
      await tester.enterText(key('metadata-field-prompt'), '樱花, 猫娘');
      await tester.enterText(key('metadata-field-uc'), 'bad quality');
      await tester.ensureVisible(key('metadata-field-seed'));
      await tester.enterText(key('metadata-field-seed'), '4294967295');
      await tester.ensureVisible(find.text('批量处理'));
      await tester.tap(find.text('批量处理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('单张处理'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('metadata-field-prompt')).controller!.text,
        '樱花, 猫娘',
      );
      await tapIO(tester, key('metadata-write-single'));
      expect(temp.listSync(), isEmpty);
      picker.directory = temp.path;
      await tapIO(tester, key('metadata-browse-output'));
      final output = File('${temp.path}/sample_custom.png');
      await tapIO(tester, key('metadata-write-single'), output: output);
      expect(find.text('已导出 1 张'), findsOneWidget);
      expect(find.text('打开输出文件夹'), findsOneWidget);
      await tester.runAsync(() async {
        final result = (await extractImageMetadata(
          await output.readAsBytes(),
        ))!;
        expect(result.prompt, '樱花, 猫娘');
        expect(result.negativePrompt, 'bad quality');
        expect(result.seed, '4294967295');
        expect(
          (await extractImageMetadata(picker.bytes))!.prompt,
          '1girl, white hair, cherry blossoms',
        );
      });
      await screenshot(tester, 'windows14-metadata-single');
      tester.view.physicalSize = const Size(540, 650);
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('metadata-write-single'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'batch previews sit between the folders and custom exports use the active template',
    (tester) async {
      final input = Directory('${temp.path}/input')..createSync();
      final output = Directory('${temp.path}/output')..createSync();
      final a = File('${input.path}/a.png')..writeAsBytesSync(picker.bytes);
      File('${input.path}/b.png').writeAsBytesSync(picker.bytes);
      final removed = File('${input.path}/c.png')
        ..writeAsBytesSync(picker.bytes);
      await mount(tester);
      await tester.enterText(
        key('metadata-field-prompt'),
        'unrelated single image',
      );
      await tapVisible(tester, find.text('导出模板'));
      await tester.enterText(key('metadata-field-prompt'), 'batch prompt');
      await tester.enterText(key('metadata-field-uc'), 'batch negative');
      await tester.ensureVisible(find.text('批量处理'));
      await tester.tap(find.text('批量处理'));
      await tester.pumpAndSettle();
      picker.directory = input.path;
      await tapIO(tester, key('metadata-browse-input'));
      expect(key('metadata-thumbnail-a.png'), findsOneWidget);
      expect(key('metadata-thumbnail-b.png'), findsOneWidget);
      expect(find.text('图片预览 · 3 张 · 已选 3'), findsOneWidget);
      final remove = find.byTooltip('从本批次移除 c.png');
      final imageRect = tester.getRect(key('metadata-thumbnail-c.png'));
      expect(tester.getCenter(remove).dx, greaterThan(imageRect.center.dx));
      expect(tester.getCenter(remove).dy, lessThan(imageRect.center.dy));
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(key('metadata-thumbnail-c.png'), findsNothing);
      expect(find.text('图片预览 · 2 张 · 已选 2'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<RawImage>(
              find.descendant(
                of: key('metadata-thumbnail-a.png'),
                matching: find.byType(RawImage),
              ),
            )
            .image,
        isNotNull,
      );
      expect(
        tester.getRect(key('metadata-input-directory')).bottom,
        lessThan(tester.getRect(key('metadata-batch-previews')).top),
      );
      expect(
        tester.getRect(key('metadata-batch-previews')).bottom,
        lessThan(tester.getRect(key('metadata-output-directory')).top),
      );
      expect(find.textContaining('metadata_stripped'), findsOneWidget);
      picker.directory = output.path;
      await tapIO(tester, key('metadata-browse-output'));
      await tester.ensureVisible(find.byType(SwitchListTile));
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(find.textContaining('metadata_edited'), findsOneWidget);
      final c = ProviderScope.containerOf(
        tester.element(key('metadata-start-batch')),
      );
      c.read(metadataExportTemplatesProvider.notifier).editFields({
        'noise': '-1',
      });
      await tapVisible(tester, key('metadata-start-batch'));
      expect(key('metadata-template-selector'), findsOneWidget);
      expect(find.text('请输入不小于 0 的数值'), findsOneWidget);
      await tester.enterText(key('metadata-field-noise'), '0.2');
      await tapVisible(tester, find.text('批量处理'));
      expect(find.text('图片预览 · 2 张 · 已选 2'), findsOneWidget);
      await screenshot(tester, 'windows14-metadata-batch');
      final exported = File('${output.path}/metadata_edited/b_custom.png');
      await tapIO(tester, key('metadata-start-batch'), output: exported);
      expect(find.text('已导出 2 张'), findsOneWidget);
      await tester.runAsync(() async {
        final meta = (await extractImageMetadata(
          await exported.readAsBytes(),
        ))!;
        expect(meta.prompt, 'batch prompt');
        expect(meta.negativePrompt, 'batch negative');
        expect(await a.readAsBytes(), picker.bytes);
        expect(await removed.readAsBytes(), picker.bytes);
        expect(
          await File('${output.path}/metadata_edited/c_custom.png').exists(),
          false,
        );
      });
      tester.view.physicalSize = const Size(540, 650);
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('metadata-batch-previews'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'history picker reads a single image and appends deduplicated batches without changing the gallery',
    (tester) async {
      final memoryImage = ResultImage(
        id: 'history_101',
        width: 512,
        height: 512,
        seed: 1,
        bytes: picker.bytes,
      );
      const diskImage = ResultImage(
        id: 'history_102',
        width: 512,
        height: 512,
        seed: 2,
      );
      stores.gallery.initialResults = [memoryImage, diskImage];
      stores.gallery.initialSelectedId = diskImage.id;
      final source = stores.gallery.imageFileForPreview(diskImage.id);
      source.parent.createSync(recursive: true);
      source.writeAsBytesSync(picker.bytes);
      await mount(tester);
      await tapIO(tester, key('metadata-history-single'));
      expect(key('history-image-picker'), findsOneWidget);
      await tapIO(tester, key('history-image-history_101'));
      expect(
        tester.widget<TextField>(key('metadata-field-prompt')).controller!.text,
        '1girl, white hair, cherry blossoms',
      );
      expect(find.text('history_101.png'), findsOneWidget);
      await tester.tap(find.text('批量处理'));
      await tester.pumpAndSettle();
      await tapIO(tester, key('metadata-history-batch'));
      await tester.tap(key('history-image-history_101'));
      await tester.tap(key('history-image-history_102'));
      await tester.pumpAndSettle();
      await tapIO(tester, key('history-confirm-selection'));
      expect(key('metadata-thumbnail-history_101.png'), findsOneWidget);
      expect(key('metadata-thumbnail-history_102.png'), findsOneWidget);
      expect(find.text('图片预览 · 2 张 · 已选 2'), findsOneWidget);
      await tester.tap(find.byTooltip('从本批次移除 history_101.png'));
      await tester.pumpAndSettle();
      expect(key('metadata-thumbnail-history_101.png'), findsNothing);
      expect(find.text('图片预览 · 1 张 · 已选 1'), findsOneWidget);
      await tapIO(tester, key('metadata-history-batch'));
      await tester.tap(key('history-image-history_101'));
      await tester.pumpAndSettle();
      await tapIO(tester, key('history-confirm-selection'));
      expect(find.text('图片预览 · 2 张 · 已选 2'), findsOneWidget);
      // History-only batches must ask where to export; cancel keeps the selection.
      picker.directory = null;
      await tapIO(tester, key('metadata-start-batch'));
      expect(find.text('已导出 2 张'), findsNothing);
      expect(find.text('图片预览 · 2 张 · 已选 2'), findsOneWidget);
      picker.directory = temp.path;
      final output = File('${temp.path}/metadata_stripped/history_102_clean.png');
      await tapIO(tester, key('metadata-start-batch'), output: output);
      expect(find.text('已导出 2 张'), findsOneWidget);
      await tester.runAsync(() async {
        expect(await extractImageMetadata(await output.readAsBytes()), isNull);
        expect(await source.readAsBytes(), picker.bytes);
        expect(
          await stores.gallery.imageFileForPreview(memoryImage.id).exists(),
          isFalse,
        );
        expect(
          await File(
            '${temp.path}/metadata_stripped/history_101_clean.png',
          ).exists(),
          isTrue,
        );
      });
      // Folder scans and refreshes keep the images appended from history.
      final folder = Directory('${temp.path}/input')..createSync();
      File('${folder.path}/folder.png').writeAsBytesSync(picker.bytes);
      picker.directory = folder.path;
      await tapIO(tester, key('metadata-browse-input'));
      expect(find.text('图片预览 · 3 张 · 已选 3'), findsOneWidget);
      expect(
        ProviderScope.containerOf(
          tester.element(key('desktop-metadata-tool')),
          listen: false,
        ).read(galleryProvider).selectedId,
        diskImage.id,
      );
      await screenshot(tester, 'windows15-metadata-history-batch');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
