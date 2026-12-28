import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'support/automation_notice.dart';
import 'support/pump_until.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/assistant_models.dart';
import 'package:plana_app/features/assistant/assistant_page.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/assistant/widgets/inline_images.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/shell/shell_state.dart';

const _message = AssistantMsg(
  id: 'reply',
  role: MsgRole.ai,
  text: '生成结果',
  at: 1,
  imageIds: ['older', 'generated'],
);

class _Assistant extends AssistantNotifier {
  final generated = <String>[];
  @override
  AssistantState build() => const AssistantState(msgs: [_message]);
  void clear() => state = const AssistantState();
  @override
  Future<void> generateFrom(
    String msgId, {
    String? canvasId,
    bool automatic = false,
  }) async => generated.add(msgId);
}

class _Canvas extends GenerateNotifier {
  @override
  GenerateState build() => GenerateState.initial();
}

class _Settings extends AssistantSettingsNotifier {
  @override
  Future<AssistantSettings> build() async => const AssistantSettings(
    introVersion: kAssistantIntroVersion,
    libraryScope: LibraryScope.none,
  );
}

void main() {
  final original = Uint8List.fromList(
    img.encodePng(
      img.Image(width: 60, height: 90)..clear(img.ColorRgb8(30, 90, 160)),
    ),
  );
  final thumbnail = Uint8List.fromList(
    img.encodePng(
      img.Image(width: 12, height: 18)..clear(img.ColorRgb8(160, 90, 30)),
    ),
  );
  late AppStores stores;
  late ProviderContainer container;
  late WidgetTester activeTester;
  var isDesktop = true;
  Completer<Uint8List?>? originalRead;
  final preview = find.byKey(const ValueKey('reference-image-preview'));
  final previewPixels = find.byKey(const ValueKey('reference-preview-image'));
  Finder inlineImage() => find.descendant(
    of: find.byType(InlineImages),
    matching: find.byType(Image),
  );

  ResultImage result(String id, {Uint8List? bytes}) =>
      ResultImage(id: id, width: 60, height: 90, seed: 1, bytes: bytes);

  setUp(() async {
    stores = await storesWithAutomationNotice();
    isDesktop = true;
    originalRead = null;
    stores.gallery.initialResults = [
      result('generated', bytes: original),
      result('older', bytes: thumbnail),
      result('canvas', bytes: thumbnail),
    ];
    stores.gallery.initialSelectedId = 'canvas';
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWith((ref) => isDesktop),
        assistantBotAuthorizedProvider.overrideWithValue(true),
        assistantEndpointProvider.overrideWithValue(null),
        assistantProvider.overrideWith(_Assistant.new),
        generateProvider.overrideWith(_Canvas.new),
        assistantSettingsProvider.overrideWith(_Settings.new),
        agentModelsProvider.overrideWith((ref) async => const AgentModelList()),
        galleryThumbProvider.overrideWith((ref, id) async => thumbnail),
        galleryImageProvider.overrideWith(
          (ref, id) => originalRead?.future ?? stores.gallery.readImage(id),
        ),
      ],
    );
  });

  Future<void> cleanFixture() async {
    await activeTester.pumpWidget(const SizedBox());
    container.dispose();
    stores.flushNow();
    var idle = false;
    unawaited(
      Future.wait([
        stores.assistant.idle,
        stores.workspace.idle,
        stores.gallery.idle,
        stores.ledger.idle,
        stores.desktopOutput.idle,
      ]).then((_) => idle = true),
    );
    // Gallery selection on the old/mobile path can queue a real disk write
    // from the fake test clock. Drain both clocks rather than await one while
    // freezing the other, including after an intentionally failing assertion.
    for (var i = 0; i < 200 && !idle; i++) {
      await activeTester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await activeTester.pump();
    }
    expect(idle, isTrue, reason: 'Temporary store queues did not drain');
    final root = stores.desktopOutput.root.parent;
    expect(
      root.path.startsWith(
        '${Directory.systemTemp.path}${Platform.pathSeparator}plana_stores',
      ),
      isTrue,
    );
    root.deleteSync(recursive: true);
  }

  void previewTest(String name, WidgetTesterCallback body) {
    testWidgets(name, (tester) async {
      activeTester = tester;
      try {
        await body(tester);
      } finally {
        await cleanFixture();
      }
    });
  }

  Future<void> mount(
    WidgetTester tester, {
    bool embedded = false,
    bool desktop = true,
  }) async {
    activeTester = tester;
    isDesktop = desktop;
    container
        .read(shellIndexProvider.notifier)
        .select(embedded ? kTabCreate : kTabAssistant);
    tester.view.physicalSize = const Size(1200, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final page = AssistantPage(embedded: embedded);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(
            platform: desktop ? TargetPlatform.windows : TargetPlatform.android,
          ),
          home: Scaffold(
            body: embedded
                ? Row(
                    children: [
                      const Expanded(child: SizedBox()),
                      SizedBox(width: 350, child: page),
                    ],
                  )
                : page,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(inlineImage());
    await tester.pumpAndSettle();
  }

  for (final embedded in [false, true]) {
    previewTest(
      'single click previews original and keeps conversation and canvas, embedded=$embedded',
      (tester) async {
        await mount(tester, embedded: embedded);
        final gallery = container.read(galleryProvider);
        final canvas = container.read(generateProvider);
        final navigation = container.read(shellIndexProvider);
        final input = find.widgetWithText(TextField, '想画什么、想改哪里…');
        await tester.enterText(input, '保留这条草稿');
        await tester.ensureVisible(inlineImage());
        await tester.tap(inlineImage());
        await tester.pumpAndSettle();
        expect(preview, findsOneWidget);
        expect(
          (tester.widget<Image>(previewPixels).image as MemoryImage).bytes,
          orderedEquals(original),
        );
        expect(container.read(shellIndexProvider), navigation);
        expect(container.read(galleryProvider), same(gallery));
        expect(container.read(generateProvider), same(canvas));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(preview, findsNothing);
        expect(find.text('保留这条草稿'), findsOneWidget);
        expect(find.text('生成结果'), findsOneWidget);
        expect(container.read(shellIndexProvider), navigation);
        expect(container.read(galleryProvider), same(gallery));
        expect(tester.takeException(), isNull);
      },
    );
  }

  previewTest(
    'generated image margins follow zoom and pan without dismissing on drag',
    (tester) async {
      await mount(tester);
      final gallery = container.read(galleryProvider);
      await tester.tap(inlineImage());
      await tester.pumpAndSettle();
      final frame = find.descendant(
        of: previewPixels,
        matching: find.byType(RawImage),
      );
      await pumpUntil(tester, () => frame.evaluate().isNotEmpty);
      final viewer = find.byType(InteractiveViewer);
      final view = tester.getRect(viewer);
      final point = view.centerLeft + Offset(view.width * .2, 0);
      await tester.dragFrom(
        point,
        const Offset(80, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(preview, findsOneWidget);

      await tester.tapAt(view.center, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(view.center, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final transform = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      expect(transform.value.getMaxScaleOnAxis(), greaterThan(1));
      // Zoom fills the old margin with image pixels. Panning exposes it again.
      await tester.tapAt(point, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(preview, findsOneWidget);
      await tester.dragFrom(
        view.center,
        const Offset(360, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(preview, findsOneWidget);
      await tester.tapAt(point, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(preview, findsNothing);
      expect(container.read(galleryProvider), same(gallery));
      expect(container.read(shellIndexProvider), kTabAssistant);
    },
  );

  previewTest(
    'closing an unchanged annotation returns to the generated image before closing the preview',
    (tester) async {
      await mount(tester, embedded: true);
      await tester.tap(inlineImage());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('assistant-annotate-copy')));
      final image = find.byKey(const ValueKey('annotation-image'));
      await pumpUntil(tester, () => image.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(90, 250), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(image, findsNothing);
      expect(preview, findsOneWidget);
      final view = tester.getRect(find.byType(InteractiveViewer));
      await tester.tapAt(
        view.centerRight - const Offset(20, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(preview, findsNothing);
      expect(find.text('生成结果'), findsOneWidget);
      expect(container.read(shellIndexProvider), kTabCreate);
    },
  );

  previewTest(
    'annotate a result as a new attachment without changing gallery selection',
    (tester) async {
      await mount(tester, embedded: true);
      final conversation = container.read(assistantProvider);
      final gallery = container.read(galleryProvider);
      final canvas = container.read(generateProvider);
      await tester.tap(inlineImage());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('assistant-annotate-copy')));
      final image = find.byKey(const ValueKey('annotation-image'));
      await pumpUntil(tester, () => image.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.dragFrom(tester.getCenter(image), const Offset(66, 0));
      await tester.pump();
      await tester.tapAt(const Offset(90, 250));
      await tester.pumpAndSettle();
      final saveCopy = find.byKey(const ValueKey('annotation-exit-save'));
      expect(
        find.descendant(of: saveCopy, matching: find.text('添加到草稿')),
        findsOneWidget,
      );
      await tester.tap(saveCopy);
      await pumpUntil(tester, () => preview.evaluate().isEmpty);
      await tester.pumpAndSettle();
      expect(find.text('已添加 1 张图片'), findsOneWidget);
      expect(container.read(assistantProvider), same(conversation));
      expect(container.read(galleryProvider), same(gallery));
      expect(container.read(generateProvider), same(canvas));
      expect(container.read(shellIndexProvider), kTabCreate);
    },
  );

  previewTest('repeated clicks while loading open only one original preview', (
    tester,
  ) async {
    originalRead = Completer<Uint8List?>();
    stores.gallery.initialResults = [result('generated'), result('canvas')];
    await mount(tester);
    expect(
      ((tester.widget<Image>(inlineImage()).image as ResizeImage).imageProvider
              as MemoryImage)
          .bytes,
      orderedEquals(thumbnail),
    );
    await tester.tap(inlineImage());
    await tester.pump();
    await tester.tap(inlineImage());
    await tester.pump();
    expect(preview, findsNothing);
    originalRead!.complete(original);
    await tester.pumpAndSettle();
    expect(preview, findsOneWidget);
    expect(
      (tester.widget<Image>(previewPixels).image as MemoryImage).bytes,
      orderedEquals(original),
    );
    await tester.tap(find.byTooltip('关闭预览'));
    await tester.pumpAndSettle();
    expect(preview, findsNothing);
    expect(container.read(shellIndexProvider), kTabAssistant);
    expect(container.read(galleryProvider).selectedId, 'canvas');
    expect(tester.takeException(), isNull);
  });

  for (final fails in [false, true]) {
    previewTest(
      'unavailable original reports failure and stays in chat, readThrows=$fails',
      (tester) async {
        originalRead = Completer<Uint8List?>();
        stores.gallery.initialResults = [result('generated'), result('canvas')];
        await mount(tester);
        await tester.tap(inlineImage());
        await tester.pump();
        if (fails) {
          originalRead!.completeError(
            const FileSystemException('Synthetic missing image'),
          );
        } else {
          originalRead!.complete(null);
        }
        await tester.pumpAndSettle();
        expect(preview, findsNothing);
        expect(find.text('原图暂时无法读取'), findsOneWidget);
        expect(container.read(shellIndexProvider), kTabAssistant);
        expect(container.read(galleryProvider).selectedId, 'canvas');
        expect(tester.takeException(), isNull);
      },
    );
  }

  previewTest(
    'removing message during original read does not open a late dialog',
    (tester) async {
      originalRead = Completer<Uint8List?>();
      stores.gallery.initialResults = [result('generated'), result('canvas')];
      await mount(tester);
      await tester.tap(inlineImage());
      await tester.pump();
      (container.read(assistantProvider.notifier) as _Assistant).clear();
      await tester.pumpAndSettle();
      originalRead!.complete(original);
      await tester.pumpAndSettle();
      expect(preview, findsNothing);
      expect(container.read(shellIndexProvider), kTabAssistant);
      expect(container.read(galleryProvider).selectedId, 'canvas');
      expect(tester.takeException(), isNull);
    },
  );

  previewTest('switching pages during image loading cancels the late preview', (
    tester,
  ) async {
    originalRead = Completer<Uint8List?>();
    stores.gallery.initialResults = [result('generated'), result('canvas')];
    await mount(tester);
    await tester.tap(inlineImage());
    await tester.pump();
    container.read(shellIndexProvider.notifier).select(kTabInspiration);
    originalRead!.complete(original);
    await tester.pumpAndSettle();
    expect(preview, findsNothing);
    expect(container.read(shellIndexProvider), kTabInspiration);
    expect(container.read(galleryProvider).selectedId, 'canvas');
    expect(tester.takeException(), isNull);
  });

  previewTest(
    'regenerate button sends only its message action without opening preview',
    (tester) async {
      await mount(tester, embedded: true);
      await tester.tap(find.byTooltip('重新生成'));
      await tester.pumpAndSettle();
      expect(
        (container.read(assistantProvider.notifier) as _Assistant).generated,
        ['reply'],
      );
      expect(preview, findsNothing);
      expect(container.read(shellIndexProvider), kTabCreate);
      expect(container.read(galleryProvider).selectedId, 'canvas');
      expect(tester.takeException(), isNull);
    },
  );

  previewTest('mobile keeps its existing gallery navigation', (tester) async {
    await mount(tester, desktop: false);
    await tester.tap(inlineImage());
    await tester.pumpAndSettle();
    expect(preview, findsNothing);
    expect(container.read(shellIndexProvider), kTabGallery);
    expect(container.read(galleryProvider).selectedId, 'generated');
    expect(tester.takeException(), isNull);
  });
}
