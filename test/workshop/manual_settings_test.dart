import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/workshop/manual_settings.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';

void main() {
  testWidgets(
    'category controls preserve dormant values and cancel discards the edit',
    (t) async {
      t.view.physicalSize = const Size(440, 820);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final current = <String, dynamic>{
        'materialScope': 'common',
        'batchCount': 6,
        'mode': 'mixed',
        'sceneMemeMode': 'rare',
        'families': {
          '场景': {'required': true},
        },
        'categories': {
          'indoor': {
            'enabled': true,
            'required': true,
            'weight': 7,
            'count': 2,
            'materialIds': ['room'],
          },
        },
        'presetId': 'brief',
        'materialLanguage': 'zh',
        'note': '原备注',
      };
      final catalog = <String, dynamic>{
        'categories': [
          {'id': 'indoor', 'name': '室内', 'family': '场景'},
        ],
        'presets': [
          {'id': 'brief', 'name': '清单'},
        ],
      };
      IdeaRow? saved;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = await chooseManualSettings(c, current, catalog, {
                    'indoor': ['房间'],
                  });
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap(find.text('打开'));
      await tap(find.text('分类范围').first);
      await tap(find.text('场景'));
      await tap(find.text('整组停用'));
      await tap(find.text('取消'));
      expect(saved, isNull);
      expect(current['categories']['indoor']['enabled'], true);
      await tap(find.text('打开'));
      await tap(find.text('按分类定量'));
      await tap(find.text('分类范围').first);
      await tap(find.text('场景'));
      await tap(find.text('室内').first);
      await tap(find.byTooltip('增加每张抽几项'));
      await tap(find.text('委托文字').first);
      expect(find.text('原备注'), findsOneWidget);
      await tap(find.text('应用设置'));
      expect(saved!['mode'], 'category');
      expect(saved!['categories']['indoor'], {
        'enabled': true,
        'required': true,
        'weight': 7,
        'count': 3,
        'materialIds': ['room'],
      });
      expect(current['categories']['indoor']['count'], 2);
      expect(t.takeException(), isNull);
    },
  );
}
