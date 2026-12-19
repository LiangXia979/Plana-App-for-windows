import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/inspiration/widgets/desktop_tag_filter_bar.dart';
import 'package:plana_app/features/inspiration/widgets/tag_filter_chips.dart';

void main() {
  setUpAll(() async {
    // Real narrow glyphs expose the feedback loop hidden by uniform Ahem.
    await (FontLoader('TagFilterTest')..addFont(
          File(
            'test/fixtures/fonts/tag_filter_test.ttf',
          ).readAsBytes().then(ByteData.sublistView),
        ))
        .load();
  });

  final tags = [for (var i = 0; i < 40; i++) 'tag-$i'];
  final picked = <InspirationTagFilter>[];
  Finder chip(String label) => find.widgetWithText(ChoiceChip, label);
  Finder getStrip() => find.byKey(const ValueKey('inspiration-tag-strip'));

  void prepare(WidgetTester tester) {
    picked.clear();
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> mount(
    WidgetTester tester, {
    required double width,
    required List<String> tags,
    String? selected,
    double textScale = 1.05,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light().copyWith(
          textTheme: AppTheme.light().textTheme.apply(
            fontFamily: 'TagFilterTest',
          ),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: DesktopTagFilterBar(
                tags: tags,
                filter: InspirationTagFilter(tags: {?selected}),
                onChanged: picked.add,
                onManage: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(
      const Duration(milliseconds: 20),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 2),
    );
    expect(tester.takeException(), isNull);
  }

  void expectVisible(WidgetTester tester, String tag) {
    final viewport = tester.getRect(getStrip());
    final selected = tester.getRect(chip(tag));
    expect(chip(tag).hitTestable(), findsOneWidget);
    expect(selected.left, greaterThanOrEqualTo(viewport.left - .5));
    expect(selected.right, lessThanOrEqualTo(viewport.right + .5));
  }

  testWidgets(
    'tag overflow never moves the filters or the content below them',
    (tester) async {
      prepare(tester);
      double? center;
      double? bottom;
      for (final pool in [tags.take(2).toList(), tags, tags.take(1).toList()]) {
        await mount(tester, width: 1320, tags: pool);
        final custom = tester.getCenter(chip('tag-0')).dy;
        final bar = tester.getRect(find.byType(DesktopTagFilterBar));
        center ??= custom;
        bottom ??= bar.bottom;
        expect(custom, closeTo(center, .5));
        expect(bar.bottom, closeTo(bottom, .5));
        expect(tester.getCenter(chip('全部')).dy, closeTo(custom, .5));
        expect(tester.getCenter(chip('收藏')).dy, closeTo(custom, .5));
        final track = find.ancestor(
          of: getStrip(),
          matching: find.byType(Scrollbar),
        );
        expect(tester.widget<Scrollbar>(track).thumbVisibility, pool == tags);
      }
    },
  );

  testWidgets('long and short tags settle across narrow overflow boundaries', (
    tester,
  ) async {
    prepare(tester);
    const longTag = 'a very very long long very very long tag';
    for (final scale in [1.0, 1.05, 1.47]) {
      for (final width in [250.0, 270.0, 290.0, 310.0, 330.0, 350.0]) {
        await mount(
          tester,
          width: width,
          tags: const [longTag, 'i'],
          textScale: scale,
        );
        expect(chip(longTag).hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('resizing and scaling keep the active tag completely visible', (
    tester,
  ) async {
    prepare(tester);
    await mount(tester, width: 1200, tags: tags);
    await mount(tester, width: 1200, tags: tags, selected: 'tag-20');
    for (final scale in [1.05, 1.47, .84]) {
      for (final width in [300.0, 530.0, 900.0, 1200.0]) {
        await mount(
          tester,
          width: width,
          tags: tags,
          selected: 'tag-20',
          textScale: scale,
        );
        expectVisible(tester, 'tag-20');
      }
    }
  });

  testWidgets(
    'restored selection and changed tag pools reveal the active tag',
    (tester) async {
      prepare(tester);
      await mount(tester, width: 900, tags: tags, selected: 'tag-20');
      expectVisible(tester, 'tag-20');
      await mount(
        tester,
        width: 900,
        tags: tags.sublist(15),
        selected: 'tag-20',
      );
      expectVisible(tester, 'tag-20');
      await mount(tester, width: 900, tags: tags, selected: 'tag-20');
      expectVisible(tester, 'tag-20');
    },
  );

  testWidgets(
    'selected sidebar tags scroll with the wheel over chips and track',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 330,
                child: SelectedInspirationTags(
                  tags: tags.toSet(),
                  onChanged: (_) => fail('wheel changed selection'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final view = find.byType(SingleChildScrollView);
      final scroll = tester.widget<SingleChildScrollView>(view).controller!;
      final rect = tester.getRect(view);
      for (final (position, delta) in [
        (tester.getCenter(find.byType(InputChip).first), 100.0),
        (Offset(rect.center.dx, rect.bottom - 4), -100.0),
      ]) {
        final before = scroll.offset;
        await tester.sendEventToBinding(
          PointerScrollEvent(position: position, scrollDelta: Offset(0, delta)),
        );
        await tester.pumpAndSettle();
        expect(scroll.offset, before + delta);
      }
    },
  );

  testWidgets(
    'wheel over desktop tags, favorites or the track scrolls directly',
    (tester) async {
      prepare(tester);
      await mount(tester, width: 1320, tags: tags);
      final scroll = tester
          .widget<SingleChildScrollView>(getStrip())
          .controller!;
      final rect = tester.getRect(getStrip());
      for (final (position, delta) in [
        (tester.getCenter(chip('tag-0')), 100.0),
        (Offset(rect.center.dx, rect.bottom - 4), 60.0),
        (tester.getCenter(chip('收藏')), -80.0),
      ]) {
        final before = scroll.offset;
        await tester.sendEventToBinding(
          PointerScrollEvent(position: position, scrollDelta: Offset(0, delta)),
        );
        await tester.pumpAndSettle();
        expect(scroll.offset, before + delta);
      }
      expect(picked, isEmpty);
    },
  );

  testWidgets('manual browsing is preserved through ordinary parent rebuilds', (
    tester,
  ) async {
    prepare(tester);
    await mount(tester, width: 300, tags: tags, selected: 'tag-20');
    final scroll = tester.widget<SingleChildScrollView>(getStrip()).controller!;
    final initial = scroll.offset;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(getStrip()),
        scrollDelta: const Offset(0, -60),
      ),
    );
    await tester.pumpAndSettle();
    expect(scroll.offset, initial - 60);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(getStrip()),
        scrollDelta: const Offset(0, -5000),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await mount(tester, width: 300, tags: [...tags], selected: 'tag-20');
    expect(scroll.offset, 0);
    expect(chip('tag-20').hitTestable(), findsNothing);
    await tester.drag(
      getStrip(),
      const Offset(-120, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    final viewport = tester.getRect(getStrip());
    await tester.dragFrom(
      Offset(viewport.left + 8, viewport.bottom - 4),
      const Offset(100, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(picked, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
