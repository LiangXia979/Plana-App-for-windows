import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/platform/clipboard_image.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/prefs_store.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/gallery/desktop_image_save.dart';
import 'package:plana_app/features/gallery/albums/album_models.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/save_settings.dart';
import 'package:plana_app/features/gallery/widgets/result_canvas.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/inpaint/inpaint_ops.dart';
import 'package:plana_app/l10n/l10n.dart';

class _FolderPicker extends FilePicker {
  String? directory;
  int calls = 0;
  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async {
    calls++;
    return directory;
  }
}

class _RecordingGallery extends GalleryNotifier {
  String? savedId;

  @override
  GalleryState build() => const GalleryState(results: [], selectedId: null);

  @override
  Future<String> saveHistoryToLibrary(
    String id, {
    GallerySaveTarget? target,
  }) async {
    savedId = id;
    return 'saved-image';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late AppStores stores;
  late ProviderContainer container;
  late _FolderPicker picker;
  late ResultImage result;
  late List<Uint8List> clipboardWrites;
  var clipboardAccepts = true;
  Finder key(String value) => find.byKey(ValueKey(value));

  setUp(() {
    temp = Directory.systemTemp.createTempSync('plana_manual_save_');
    stores = AppStores.ephemeral();
    picker = _FolderPicker()..directory = temp.path;
    FilePicker.platform = picker;
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        prefsStoreProvider.overrideWithValue(PrefsStore.emptyForTest(temp)),
      ],
    );
    result = ResultImage(
      id: 'gen24',
      width: 32,
      height: 48,
      seed: 123,
      bytes: Uint8List.fromList(
        img.encodePng(img.Image(width: 32, height: 48)),
      ),
    );
    stores.gallery.initialResults = [result];
    clipboardWrites = [];
    clipboardAccepts = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DesktopClipboard.channel, (call) async {
          if (call.method == 'write') {
            final args = (call.arguments as Map).cast<String, Object?>();
            clipboardWrites.add(args['image']! as Uint8List);
            return clipboardAccepts;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DesktopClipboard.channel, null);
    container.dispose();
    stores.flushNow();
    temp.deleteSync(recursive: true);
  });

  test(
    'repeated and concurrent manual saves keep every file, preserve bytes and honor format',
    () async {
      final files = await Future.wait([
        for (var i = 0; i < 3; i++)
          saveDesktopImage(
            directory: temp.path,
            image: result,
            bytes: result.bytes!,
            settings: const SaveSettings(),
          ),
      ]);
      expect(files.map((f) => f.path).toSet().length, 3);
      for (final file in files) {
        expect(await file.readAsBytes(), result.bytes);
      }
      final jpg = await saveDesktopImage(
        directory: temp.path,
        image: result,
        bytes: result.bytes!,
        settings: const SaveSettings(format: SaveFormat.jpg),
      );
      expect(jpg.path.endsWith('.jpg'), isTrue);
      expect(img.decodeJpg(await jpg.readAsBytes()), isNotNull);
      expect(temp.listSync().any((f) => f.path.endsWith('.part')), isFalse);
      await expectLater(
        saveDesktopImage(
          directory: '${temp.path}/missing',
          image: result,
          bytes: result.bytes!,
          settings: const SaveSettings(),
        ),
        throwsA(isA<FileSystemException>()),
      );
    },
  );

  Future<void> mount(
    WidgetTester tester, {
    bool empty = false,
    double width = 360,
    Locale? locale,
    double scale = 1,
  }) async {
    tester.view.physicalSize = Size(width, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: locale,
          supportedLocales: kSupportedLocales,
          localizationsDelegates: locale == null
              ? null
              : AppLocalizations.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Column(
              children: [
                ResultActions(
                  result: empty ? null : result,
                  canvasBar: CanvasActionBar.top,
                ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(
                        key: ValueKey('test-canvas'),
                        color: Colors.white,
                      ),
                      if (!empty && result.hasInpaintComparison)
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: ResultActions(
                            result: result,
                            canvasBar: CanvasActionBar.comparison,
                          ),
                        ),
                    ],
                  ),
                ),
                ResultActions(
                  result: empty ? null : result,
                  canvasBar: CanvasActionBar.bottom,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    stores.flushNow();
  }

  Future<void> drain(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Save on a history image archives it without opening a folder picker',
    (tester) async {
      final gallery = _RecordingGallery();
      container.dispose();
      container = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          galleryProvider.overrideWith(() => gallery),
        ],
      );
      result = ResultImage(
        id: 'history_1',
        width: 32,
        height: 48,
        seed: 123,
        bytes: result.bytes,
      );
      await mount(tester);
      expect(find.byTooltip('保存到当前标准图库。右键或长按打开保存设置。'), findsOneWidget);
      final folder = key('desktop-gallery-folder');
      final copy = key('canvas-copy-image');
      expect(tester.getSize(folder).height, tester.getSize(copy).height);
      expect(
        tester.widget<TextButton>(folder).style,
        tester.widget<TextButton>(copy).style,
      );
      await tester.tap(key('canvas-save'));
      await tester.pumpAndSettle();
      expect(picker.calls, 0);
      expect(gallery.savedId, result.id);
    },
  );

  testWidgets(
    'director results keep one way to continue processing without a misleading regenerate button',
    (tester) async {
      result = ResultImage(
        id: 'processed',
        width: 32,
        height: 48,
        seed: 0,
        badge: ResultBadge.director,
        bytes: result.bytes,
      );
      await mount(tester);
      expect(key('canvas-regenerate'), findsNothing);
      expect(
        tester.widget<TextButton>(key('canvas-director-tools')).onPressed,
        isNotNull,
      );
      expect(key('canvas-save').hitTestable(), findsOneWidget);
      expect(key('canvas-inpaint').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'all six canvas tools stay on one line with full, short or icon labels',
    (tester) async {
      for (final language in ['en', 'ja', 'zh']) {
        final locale = Locale(language);
        final l = lookupAppLocalizations(locale);
        await mount(tester, locale: locale, width: 1400, scale: 1.3);
        final bar = key('canvas-primary-tools');
        final buttons = find.descendant(
          of: bar,
          matching: find.byType(TextButton),
        );
        expect(buttons, findsNWidgets(6));
        final rowWidth = tester.getSize(bar).width;
        final height = tester.getSize(key('canvas-top-actions')).height;
        for (final width in [
          rowWidth.ceilToDouble() + 32,
          360.0,
          250.0,
          rowWidth.ceilToDouble() + 32,
        ]) {
          tester.view.physicalSize = Size(width, 600);
          await tester.pumpAndSettle();
          final labels = find.descendant(of: bar, matching: find.byType(Text));
          final wide = width > 360;
          final shortLabels = language == 'zh' && width == 360;
          expect(labels, wide || shortLabels ? findsNWidgets(6) : findsNothing);
          if (shortLabels) {
            expect(find.text(l.desktopBaseShort), findsOneWidget);
            expect(find.text(l.desktopSuperResShort), findsOneWidget);
          }
          expect(
            find.text(l.canvasDirectorLabel),
            wide ? findsOneWidget : findsNothing,
          );
          expect(
            find.text(l.canvasBaseImageLabel),
            wide ? findsOneWidget : findsNothing,
          );
          for (final button in buttons.evaluate()) {
            final tool = find.byWidget(button.widget);
            expect(
              tester.getCenter(tool).dy,
              closeTo(tester.getCenter(bar).dy, .01),
            );
            if (width >= 360) expect(tool.hitTestable(), findsOneWidget);
          }
          expect(tester.getSize(key('canvas-top-actions')).height, height);
          expect(find.byTooltip(l.desktopDirectorTools), findsOneWidget);
          expect(
            find.byTooltip('${l.baseImageAction}\n${l.useImageAsInput}'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'top and bottom actions fit the minimum canvas width; a remembered folder saves without another picker',
    (tester) async {
      await mount(tester);
      expect(tester.takeException(), isNull);
      final toolArea = tester.getRect(key('canvas-primary-tools'));
      expect(toolArea.center.dx, closeTo(180, .01));
      expect(key('canvas-use-base'), findsOneWidget);
      expect(key('canvas-director-tools'), findsOneWidget);
      expect(
        find.descendant(
          of: key('canvas-top-actions'),
          matching: key('canvas-copy-image'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: key('canvas-bottom-actions'),
          matching: key('canvas-copy-image'),
        ),
        findsOneWidget,
      );
      expect(key('canvas-use-base').hitTestable(), findsOneWidget);
      expect(
        tester.getRect(key('canvas-top-actions')).bottom,
        lessThanOrEqualTo(tester.getRect(key('test-canvas')).top),
      );
      expect(
        tester.getRect(key('canvas-bottom-actions')).top,
        greaterThanOrEqualTo(tester.getRect(key('test-canvas')).bottom),
      );
      await tester.tap(key('canvas-save-folder'));
      await drain(
        tester,
        () => container.read(desktopSaveDirectoryProvider) == temp.path,
      );
      expect(picker.calls, 1);
      for (var i = 1; i <= 2; i++) {
        await tester.tap(key('canvas-save'));
        await drain(
          tester,
          () =>
              temp.listSync().where((f) => f.path.endsWith('.png')).length ==
                  i &&
              tester.widget<OutlinedButton>(key('canvas-save')).onPressed !=
                  null,
        );
      }
      expect(picker.calls, 1);
      final prefs = await tester.runAsync(
        () => PrefsStore.open(temp, legacyRead: (_) async => null),
      );
      expect(prefs!.get(DesktopSaveDirectory.preferenceKey), temp.path);
      expect(container.read(galleryProvider).results.single.saved, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'canceling the first folder selection saves nothing and empty canvas disables image actions',
    (tester) async {
      picker.directory = null;
      await mount(tester);
      await tester.tap(key('canvas-save'));
      await tester.pumpAndSettle();
      expect(picker.calls, 1);
      expect(container.read(desktopSaveDirectoryProvider), isNull);
      expect(temp.listSync(), isEmpty);
      expect(container.read(galleryProvider).results.single.saved, isFalse);
      await mount(tester, empty: true);
      expect(
        tester.widget<TextButton>(key('canvas-inpaint')).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(key('canvas-use-base')).onPressed,
        isNull,
      );
      expect(key('canvas-regenerate'), findsNothing);
      expect(key('canvas-copy-image'), findsNothing);
      expect(key('canvas-save'), findsNothing);
      expect(
        tester.widget<TextButton>(key('canvas-save-folder')).onPressed,
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  Future<void> comparisonResult(
    WidgetTester tester, {
    String id = 'gen25',
  }) async {
    final mask = MaskGrid(32, 48)..paintDot(12, 12, 8);
    final png = await tester.runAsync(() => maskToPng(mask));
    result = ResultImage(
      id: id,
      width: 32,
      height: 48,
      seed: 123,
      badge: ResultBadge.inpaint,
      bytes: result.bytes,
      input: GenerateState.initial().copyWith(
        inpaint: InpaintJob(
          image: result.bytes!,
          mask: png!,
          strength: .7,
          grid: mask.encode(),
        ),
      ),
    );
  }

  testWidgets(
    'old result button holds with mouse or keyboard and survives minimum width',
    (tester) async {
      await comparisonResult(tester);
      await mount(tester);
      expect(find.text('旧的'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final oldButton = tester.getRect(key('canvas-compare-old'));
      final canvas = tester.getRect(key('test-canvas'));
      expect(oldButton.right, closeTo(canvas.right - 12, .01));
      expect(oldButton.bottom, closeTo(canvas.bottom - 12, .01));
      expect(
        oldButton.bottom,
        lessThan(tester.getRect(key('canvas-regenerate')).top),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(key('canvas-compare-old')),
        kind: ui.PointerDeviceKind.mouse,
      );
      await drain(tester, () => container.read(comparePreviewProvider) != null);
      expect(container.read(comparePreviewProvider)?.resultId, 'gen25');
      await gesture.up();
      await tester.pump();
      expect(container.read(comparePreviewProvider), isNull);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await drain(tester, () => container.read(comparePreviewProvider) != null);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(container.read(comparePreviewProvider), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'released or navigated comparison cannot appear after asynchronous loading',
    (tester) async {
      await comparisonResult(tester);
      await mount(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(key('canvas-compare-old')),
      );
      await gesture.up();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      expect(container.read(comparePreviewProvider), isNull);

      final held = await tester.startGesture(
        tester.getCenter(key('canvas-compare-old')),
      );
      await drain(tester, () => container.read(comparePreviewProvider) != null);
      await comparisonResult(tester, id: 'gen26');
      await mount(tester);
      expect(container.read(comparePreviewProvider), isNull);
      await held.up();
      await tester.pump();
      expect(container.read(comparePreviewProvider), isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('画布顶栏能把这张图复制到系统剪贴板', (tester) async {
    await mount(tester);
    await tester.tap(key('canvas-copy-image'));
    await tester.pumpAndSettle();

    expect(clipboardWrites, [result.bytes]);
    expect(find.text('图片已按图库默认保存设置复制'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('系统写不进剪贴板时如实报错,不谎报成功', (tester) async {
    clipboardAccepts = false;
    await mount(tester);
    await tester.tap(key('canvas-copy-image'));
    await tester.pumpAndSettle();

    expect(clipboardWrites, [result.bytes]);
    expect(find.text('图片已按图库默认保存设置复制'), findsNothing);
    expect(find.textContaining('复制失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
