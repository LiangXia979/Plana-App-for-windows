import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/editor/editor_models.dart';
import 'package:plana_app/features/editor/editor_settings.dart';
import 'package:plana_app/features/editor/widgets/tag_panel.dart';

void main() {
  Future<void> mount(
    WidgetTester tester,
    Widget panel, {
    double width = 320,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: panel),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  TagPanel single(
    String raw, {
    ValueChanged<double>? onSetMult,
    VoidCallback? onToggle,
  }) => TagPanel(
    tok: parseToks(raw).single,
    weightStep: .1,
    onSetMult: onSetMult ?? (_) {},
    onToggleDisabled: onToggle ?? () {},
    onClear: () {},
    onDelete: () {},
  );

  testWidgets(
    'single and batch actions share one row, with save beside copy for a selection',
    (tester) async {
      final events = <String>[];
      final batch = BatchPanel(
        count: 2,
        mult: 1.5,
        canWeight: true,
        canDisable: true,
        anyEnabled: true,
        onWrap: (_) {},
        onClose: () {},
        onCopy: () => events.add('copy'),
        onSaveInspiration: () => events.add('save'),
        onStepMult: (up) => events.add(up ? '+' : '-'),
        onClearWeight: () => events.add('reset'),
        onToggleDisabled: () => events.add('hide'),
        onDelete: () => events.add('delete'),
      );
      for (final width in [360.0, 270.0, 195.0]) {
        await mount(tester, single('1.5::blue eyes::'), width: width);
        expect(find.byTooltip('存为灵感块'), findsNothing);
        expect(
          tester.getSize(find.byType(TagPanel)).height,
          lessThanOrEqualTo(40),
        );
        await mount(tester, batch, width: width);
        expect(
          tester.getSize(find.byType(BatchPanel)).height,
          lessThanOrEqualTo(40),
        );
        expect(find.text('×1.5'), findsOneWidget);
        expect(find.text('[ ]'), findsNothing);
        expect(find.text('已选 2 项'), findsNothing);
        final icons = [
          Icons.remove,
          Icons.add,
          Icons.visibility_off_outlined,
          Icons.delete_outline,
          Icons.language,
          Icons.restart_alt,
          Icons.content_copy,
          Icons.library_add_outlined,
        ];
        final centers = [
          for (final icon in icons) tester.getCenter(find.byIcon(icon)),
        ];
        for (var i = 1; i < centers.length; i++) {
          expect(centers[i].dy, closeTo(centers[0].dy, .01));
          expect(centers[i].dx, greaterThan(centers[i - 1].dx));
        }
        for (final icon in icons) {
          if (icon != Icons.language) await tester.tap(find.byIcon(icon));
        }
        expect(events, ['-', '+', 'hide', 'delete', 'reset', 'copy', 'save']);
        events.clear();
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('single tag keeps its own weight, wiki and disabled state', (
    tester,
  ) async {
    double? value;
    var toggled = false;
    await mount(
      tester,
      single('1.2::blue eyes::', onSetMult: (v) => value = v),
    );
    await tester.tap(find.byIcon(Icons.add));
    expect(value, closeTo(1.3, .00001));
    expect(find.byIcon(Icons.language), findsOneWidget);
    await mount(tester, single('{{blue eyes}}'));
    expect(find.text('×1.1'), findsOneWidget);
    await mount(tester, single('~blue eyes~', onToggle: () => toggled = true));
    expect(
      tester
          .widgetList<RepeatBtn>(find.byType(RepeatBtn))
          .every((w) => !w.enabled),
      isTrue,
    );
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    expect(toggled, isTrue);
  });

  test(
    'legacy layout settings can be read without restoring the old panel',
    () {
      for (final oldValue in [false, true]) {
        final settings = EditorSettings.fromJson({
          'compactTagPanel': oldValue,
          'weightStep': .25,
        });
        expect(settings.weightStep, .25);
        expect(settings.toJson(), isNot(contains('compactTagPanel')));
      }
    },
  );
}
