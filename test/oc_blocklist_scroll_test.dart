import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/inspiration/external/oc_blocklist_view.dart';
import 'package:plana_app/features/inspiration/external/oc_blocks.dart';
import 'package:plana_app/features/inspiration/external/oc_catalog.dart';
import 'package:plana_app/features/inspiration/external/oc_sources.dart';
import 'package:plana_app/features/inspiration/widgets/inspiration_entry_card.dart';

class _Covers implements OcRepository {
  final starts = <String>[];
  final image = File(
    'examples/inspiration-previews/coastal-station.png',
  ).absolute.path;

  @override
  Future<String?> characterCover(
    OcSource source,
    OcCharacter c, {
    OcRead? schedule,
  }) async {
    await schedule!(() async {
      starts.add(c.id);
      return Uint8List(0);
    });
    return image;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'blacklist loads visible OC covers when the thumb is released or held still for three seconds',
    (tester) async {
      final covers = _Covers();
      final chars = [
        for (var i = 0; i < 90; i++)
          OcCharacter('$i', 'Name $i', 'Author ${i ~/ 2}', [], [], [
            OcForm('form', 'Day', null, '', ['image.png'], []),
          ]),
      ];
      final source = OcSource(
        Uri.parse('https://example.invalid/'),
        'Atlas',
        OcCatalog('Atlas', chars, true, 'release'),
        true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [ocRepositoryProvider.overrideWithValue(covers)],
          child: MaterialApp(
            theme: AppTheme.light().copyWith(platform: TargetPlatform.windows),
            home: Scaffold(
              body: OcBlocklistView(
                source: source,
                saved: const OcBlockRule(),
                rule: const OcBlockRule(),
                search: '',
                columns: (_) => 2,
                onChanged: (_) {},
                header: (title, n, action) => Text(title),
              ),
            ),
          ),
        ),
      );
      Future<void> frames() async {
        for (var i = 0; i < 6; i++) {
          await tester.pump();
        }
      }

      await tester.pumpAndSettle();
      expect(covers.starts, isNotEmpty);
      expect(covers.starts.length, lessThan(8));
      expect(
        tester
            .widgetList<InspirationEntryCard>(find.byType(InspirationEntryCard))
            .any((item) => item.preview == covers.image),
        isTrue,
      );
      final list = find.byKey(const ValueKey('oc-blocklist-scroll'));
      final scroll = tester.widget<ListView>(list).controller!;
      final rect = tester.getRect(list);
      final held = await tester.startGesture(
        Offset(rect.right - 4, rect.top + 9),
        kind: PointerDeviceKind.mouse,
      );
      final before = covers.starts.length;
      await held.moveBy(const Offset(0, 105));
      await tester.pump();
      expect(scroll.offset, greaterThan(500));
      expect(scroll.position.isScrollingNotifier.value, isTrue);
      await tester.pump(const Duration(milliseconds: 2100));
      await held.moveBy(const Offset(0, 75));
      await tester.pump(const Duration(milliseconds: 2900));
      expect(covers.starts.length, before);
      await tester.pump(const Duration(milliseconds: 101));
      await frames();
      expect(covers.starts.length, greaterThan(before));
      final atRest = covers.starts.length;
      await held.moveBy(const Offset(0, 80));
      await tester.pump(const Duration(milliseconds: 300));
      expect(covers.starts.length, atRest);
      await held.up();
      await tester.pump(const Duration(milliseconds: 141));
      await frames();
      expect(covers.starts.length, greaterThan(atRest));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
