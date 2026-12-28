import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/util/image_pick.dart';
import 'package:plana_app/features/assistant/widgets/image_annotation.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

void main() {
  setUpAll(loadDesktopCaptureFonts);
  final capture = GlobalKey();
  final source = PickedImage(
    'test.png',
    Uint8List.fromList(
      img.encodePng(
        img.Image(width: 600, height: 400, numChannels: 4)
          ..clear(img.ColorRgba8(70, 130, 195, 255))
          ..setPixelRgba(2, 1, 0, 0, 0, 0),
      ),
    ),
  );
  PickedImage? output;
  Finder key(String value) => find.byKey(ValueKey('annotation-$value'));
  Finder getEditor() => find.byKey(const ValueKey('assistant-annotation'));

  Future<void> open(
    WidgetTester tester, {
    PickedImage? image,
    bool compact = false,
  }) async {
    output = null;
    tester.view.physicalSize = compact
        ? const Size(470, 550)
        : const Size(1260, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = compact
        ? AppTheme.dark()
        : AppTheme.light(const Color(0xffb03c64));
    await tester.pumpWidget(
      RepaintBoundary(
        key: capture,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
            platform: TargetPlatform.windows,
            textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(compact ? 1.35 : 1)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () async {
                    output = await showAssistantImageAnnotation(
                      context,
                      image ?? source,
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await pumpUntil(
      tester,
      () =>
          key('image').evaluate().isNotEmpty ||
          find.text('这张参考图暂时无法读取').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String name) async {
    await t.pump();
    await t.tap(key(name));
    if (name == 'save') return;
    await t.pumpAndSettle();
  }

  Offset pos(WidgetTester t, double x, double y) {
    final r = t.getRect(key('image'));
    return r.topLeft + Offset(x * r.width, y * r.height);
  }

  Future<void> drag(WidgetTester t, Offset start, Offset end) async {
    final g = await t.startGesture(start, kind: PointerDeviceKind.mouse);
    await g.moveTo(end);
    await g.up();
    await t.pump();
  }

  Future<void> shape(
    WidgetTester t,
    String which,
    Offset from,
    Offset to,
  ) async {
    await tap(t, 'shapes');
    await tap(t, which);
    await drag(t, from, to);
  }

  Future<void> shortcut(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(key);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pump();
  }

  Future<void> waitForSave(WidgetTester t) async {
    await pumpUntil(t, () => getEditor().evaluate().isEmpty);
    await t.pumpAndSettle();
    expect(output, isNotNull);
  }

  // In the wide fixture the side margin is inside the canvas viewport.
  Offset margin(WidgetTester t) {
    final canvas = t.getRect(key('canvas'));
    final image = t.getRect(key('image'));
    expect(image.left, greaterThan(canvas.left));
    return Offset((image.left + canvas.left) / 2, image.center.dy);
  }

  testWidgets(
    'clean side margin click exits, including after undo and changing tools',
    (t) async {
      await open(t);
      await t.tapAt(margin(t));
      await t.pumpAndSettle();
      expect(getEditor(), findsNothing);
      expect(output, isNull);

      await open(t);
      await drag(t, pos(t, .15, .25), pos(t, .55, .25));
      await tap(t, 'undo');
      await tap(t, 'eraser');
      await t.tapAt(margin(t));
      await t.pumpAndSettle();
      expect(getEditor(), findsNothing);
      expect(output, isNull);
    },
  );

  testWidgets(
    'cancel keeps the drawing and a second margin click can save the edited image',
    (t) async {
      await open(t);
      await drag(t, pos(t, .3, .4), pos(t, .6, .4));
      await t.tapAt(margin(t));
      await t.pumpAndSettle();
      expect(key('exit'), findsOneWidget);
      expect(output, isNull);
      final save = t.getRect(key('exit-save'));
      final discard = t.getRect(find.text('放弃'));
      final cancel = t.getRect(find.text('取消'));
      expect(save.right, lessThan(discard.left));
      expect(discard.right, lessThan(cancel.left));
      await captureDesktop(t, capture, 'assistant-annotation-exit-wide');
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(getEditor(), findsOneWidget);
      expect(t.widget<FilledButton>(key('save')).onPressed, isNotNull);
      await t.tapAt(margin(t));
      await t.pumpAndSettle();
      await t.tap(key('exit-save'));
      await waitForSave(t);
      final png = img.decodePng(output!.bytes)!;
      expect(png.getPixel(255, 160).r, greaterThan(190));
      expect(img.decodePng(source.bytes)!.getPixel(255, 160).r, 70);
    },
  );

  testWidgets(
    'discard from the lower grey area exits without changing the draft',
    (t) async {
      await open(t, compact: true);
      await drag(t, pos(t, .1, .4), pos(t, .5, .4));
      final toolbar = t.getRect(key('toolbar'));
      await t.tapAt(Offset(20, toolbar.center.dy));
      await t.pumpAndSettle();
      expect(key('exit'), findsOneWidget);
      await captureDesktop(t, capture, 'assistant-annotation-exit');
      await t.tap(find.text('放弃'));
      await t.pumpAndSettle();
      expect(getEditor(), findsNothing);
      expect(output, isNull);
    },
  );

  testWidgets(
    'only a background tap exits, not a menu dismissal, toolbar tap or drag',
    (t) async {
      await open(t);
      final outside = margin(t);
      await tap(t, 'palette');
      await t.tapAt(outside);
      await t.pumpAndSettle();
      expect(key('width-1'), findsNothing);
      expect(getEditor(), findsOneWidget);
      await tap(t, 'shapes');
      await t.tapAt(outside);
      await t.pumpAndSettle();
      expect(key('ellipse'), findsNothing);
      expect(getEditor(), findsOneWidget);
      await t.tapAt(t.getTopLeft(key('toolbar')) + const Offset(25, 4));
      await tap(t, 'select');
      await t.tapAt(pos(t, .5, .5));
      await drag(t, outside, outside + const Offset(0, 80));
      await t.sendKeyDownEvent(LogicalKeyboardKey.space);
      await t.tapAt(outside);
      await t.sendKeyUpEvent(LogicalKeyboardKey.space);
      await t.pumpAndSettle();
      expect(getEditor(), findsOneWidget);
      await tap(t, 'pen');
      await drag(t, pos(t, .25, .5), outside);
      await t.pumpAndSettle();
      expect(key('exit'), findsNothing);
      await tap(t, 'select');
      await t.tapAt(outside);
      await t.pumpAndSettle();
      expect(key('exit'), findsOneWidget);
      await t.tap(find.text('放弃'));
      await t.pumpAndSettle();
      expect(getEditor(), findsNothing);
    },
  );

  testWidgets(
    'zoom and pan keep source pixels aligned, undo redo and Ctrl+S export a transparent PNG',
    (t) async {
      await open(t);
      final anchor = pos(t, .43, .35);
      await t.sendEventToBinding(
        PointerScrollEvent(
          position: anchor,
          scrollDelta: const Offset(0, -300),
        ),
      );
      await t.pump();
      expect(t.getSize(key('image')).width, greaterThan(1400));
      expect((pos(t, .43, .35) - anchor).distance, lessThan(1));
      const pan = Offset(54, 61);
      await t.sendKeyDownEvent(LogicalKeyboardKey.space);
      await drag(t, anchor, anchor + pan);
      await t.sendKeyUpEvent(LogicalKeyboardKey.space);
      expect((pos(t, .43, .35) - anchor - pan).distance, lessThan(1));
      await drag(t, pos(t, .3, .35), pos(t, .6, .35));
      await tap(t, 'fit');
      await shortcut(t, LogicalKeyboardKey.keyZ);
      expect(t.widget<FilledButton>(key('save')).onPressed, isNull);
      await shortcut(t, LogicalKeyboardKey.keyY);
      await shortcut(t, LogicalKeyboardKey.keyS);
      await waitForSave(t);
      final png = img.decodePng(output!.bytes)!;
      expect((png.width, png.height), (600, 400));
      expect(png.getPixel(258, 140).r, greaterThan(190));
      expect(png.getPixel(258, 155).r, 70);
      expect(png.getPixel(2, 1).a, 0);
      expect(img.decodePng(source.bytes)!.getPixel(258, 140).r, 70);
    },
  );

  testWidgets(
    'move, recolor, delete and erase objects after re-opening without touching original bytes',
    (t) async {
      await open(t);
      await shape(t, 'rectangle', pos(t, .25, .2), pos(t, .55, .6));
      await shape(t, 'line', pos(t, .2, .75), pos(t, .7, .75));
      await tap(t, 'save');
      await waitForSave(t);
      final edited = output!;
      await open(t, image: edited);
      await tap(t, 'select');
      await drag(t, pos(t, .4, .2), pos(t, .4, .3));
      await tap(t, 'palette');
      await tap(t, 'color-4');
      await tap(t, 'width-3');
      await t.tapAt(const Offset(12, 12));
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      await t.pump();
      await tap(t, 'undo');
      await tap(t, 'eraser');
      await t.tapAt(pos(t, .5, .75));
      await t.pump();
      await tap(t, 'save');
      await waitForSave(t);
      final marked = img.decodePng(output!.bytes)!;
      expect(marked.getPixel(240, 120).b, greaterThan(215));
      expect(marked.getPixel(240, 80).b, 195);
      expect(marked.getPixel(300, 300).b, 195);
      final before = img.decodePng(edited.bytes)!;
      expect(before.getPixel(240, 80).r, greaterThan(190));
      await open(t, image: output!);
      await tap(t, 'restore');
      await tap(t, 'save');
      await waitForSave(t);
      expect(output, same(source));
    },
  );

  testWidgets(
    'drag toolbar, edit text, undo discard and cancel at high text scale',
    (t) async {
      await open(t, compact: true);
      final start = t.getCenter(key('toolbar'));
      await t.drag(key('grip'), const Offset(0, -100));
      await t.pumpAndSettle();
      expect(t.getCenter(key('toolbar')).dy, lessThan(start.dy - 50));
      await tap(t, 'text');
      await t.tapAt(pos(t, .28, .15));
      await t.pumpAndSettle();
      await t.enterText(key('label'), '日落');
      await tap(t, 'confirm');
      await tap(t, 'select');
      await t.tapAt(pos(t, .285, .16));
      await t.pumpAndSettle();
      await tap(t, 'edit');
      expect(find.text('日落'), findsOneWidget);
      await t.enterText(key('label'), '晴空');
      await tap(t, 'confirm');
      await tap(t, 'undo');
      await captureDesktop(t, capture, 'assistant-annotation-compact');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(getEditor(), findsOneWidget);
      await tap(t, 'close');
      await t.tap(find.text('放弃'));
      await t.pumpAndSettle();
      expect(output, isNull);
      expect(getEditor(), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'comments, ellipses and arrows are rendered together at the WebP source resolution',
    (t) async {
      final art = PickedImage(
        '双子座.webp',
        File('assets/workshop/covers/3.webp').readAsBytesSync(),
      );
      await open(t, image: art);
      await shape(t, 'ellipse', pos(t, .185, .771), pos(t, .37, .9));
      await shape(t, 'arrow', pos(t, .52, .925), pos(t, .364, .861));
      await tap(t, 'comment');
      await t.tapAt(pos(t, .59, .545));
      await t.pumpAndSettle();
      await t.enterText(key('label'), '耳朵加一点高光');
      await tap(t, 'confirm');
      await tap(t, 'select');
      await drag(t, pos(t, .49, .495), pos(t, .46, .387));
      await tap(t, 'pen');
      await captureDesktop(t, capture, 'assistant-annotation-editor');
      await tap(t, 'palette');
      await captureDesktop(t, capture, 'assistant-annotation-colors');
      await t.tapAt(const Offset(12, 12));
      await t.pumpAndSettle();
      await tap(t, 'save');
      await waitForSave(t);
      expect(output!.name, '双子座.png');
      final edited = img.decodePng(output!.bytes)!;
      expect((edited.width, edited.height), (708, 1062));
      // Sample the bubble background across a region, independent of the
      // glyphs drawn by the test font or the installed Windows CJK font.
      int bubbleArea(int top) {
        var red = 0;
        for (var y = top; y < top + 32; y++) {
          for (var x = 230; x < 330; x++) {
            final pixel = edited.getPixel(x, y);
            if (pixel.r > 190 && pixel.g < 100) red++;
          }
        }
        return red;
      }

      expect(bubbleArea(391), greaterThan(800));
      expect(bubbleArea(507), lessThan(100));
      for (final (x, y) in [(.185, .835), (.46, .90), (.59, .545)]) {
        final pixel = edited.getPixel(
          (x * edited.width).round(),
          (y * edited.height).round(),
        );
        expect(pixel.r, greaterThan(190));
        expect(pixel.g, lessThan(100));
      }
    },
  );

  testWidgets('invalid image can be closed without replacing the attachment', (
    t,
  ) async {
    await open(t, image: PickedImage('bad.png', Uint8List(12)));
    expect(t.widget<FilledButton>(key('save')).onPressed, isNull);
    await tap(t, 'close');
    expect(getEditor(), findsNothing);
    expect(output, isNull);
  });
}
