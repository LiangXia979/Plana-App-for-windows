import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/workshop/idea_studio_screen.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';

class ManualWorkspace extends IdeaWorkspace {
  final actions = <String>[];
  bool locked = false;
  String? customBrief;
  List<IdeaRow> extras = [];
  final IdeaRow settings = {
    'count': 1,
    'batchCount': 1,
    'themeCount': 1,
    'visualCount': 1,
    'useOC': false,
    'materialScope': 'common',
    'selected': [],
    'mode': 'mixed',
    'note': '',
    'families': <String, dynamic>{},
    'presetId': 'brief',
    'materialLanguage': 'zh',
    'sceneMemeMode': 'rare',
  };
  IdeaRow get state => {
    'revision': 4,
    'settings': settings,
    'favorites': [],
    'eligible': 160,
    'cards': [
      {
        'id': 'one',
        if (customBrief != null) 'customBrief': customBrief,
        'count': 1,
        'characters': [],
        'supplements': extras,
        'tokens': [
          {
            'id': 'moon',
            'group': 'theme',
            'label': '月光',
            'categoryName': '光照',
            'locked': locked,
          },
          {
            'id': 'edge',
            'group': 'visual',
            'label': '轮廓光',
            'categoryName': '表现',
          },
        ],
      },
    ],
  };
  @override
  Future<void> connect() async {}
  @override
  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    if (body != null) actions.add(path);
    switch (path) {
      case 'ideas/catalog':
        return {
          'revision': 4,
          'categories': [],
          'favorites': [],
          'rulePresets': [],
          'presets': [
            {'id': 'brief', 'name': '清单'},
          ],
        };
      case 'constellation/state':
        return {'cards': [], 'phase': 'idle'};
      case 'ideas/ocs':
        return {
          'records': [
            {'id': 'sample-a', 'name': '样例甲', 'displayName': '样例甲'},
            {'id': 'sample-a-rain', 'name': '样例甲', 'displayName': '样例甲（雨装）'},
            {'id': 'sample-b', 'name': '样例乙', 'displayName': '样例乙（冬装）'},
          ],
        };
      case 'manual/settings':
        settings.addAll(body!['settings'] as IdeaRow);
        return state;
      case 'ideas/card-brief':
        customBrief = body!['brief'] as String?;
        return {'revision': 5};
      case 'manual/preview':
        return customBrief ?? '本张委托：月光，轮廓光';
      case 'manual/template-text':
        return '本张委托：月光，轮廓光';
      case 'manual/state':
        return state;
      case 'manual/lock':
        locked = !locked;
        return state;
      case 'manual/reroll':
        return state;
      case 'manual/related':
        return [
          {
            'id': 'stars',
            'label': '星光',
            'tag': 'starlight',
            'categoryName': '光照',
          },
        ];
      case 'manual/supplements':
        extras = ideaRows(body!['items']);
        return state;
      default:
        throw StateError('Unexpected call $path');
    }
  }
}

void main() {
  for (final width in [1100.0, 440.0]) {
    testWidgets('Quick cast settings save per slot at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = ManualWorkspace();
      await tester.pumpWidget(
        MaterialApp(home: IdeaStudioScreen(workspace: api)),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.text('手动抽取'));
      expect(find.text('画面人数'), findsOneWidget);
      expect(find.text('指定角色或形态'), findsNothing);
      await tap(find.byTooltip('增加画面人数'));
      await tap(find.text('使用角色库'));
      await tap(find.text('2 · 随机'));
      await tester.enterText(find.widgetWithText(TextField, '搜索角色或形态'), '雨装');
      await tester.pumpAndSettle();
      await tap(find.text('样例甲（雨装）'));
      expect(api.settings['selected'], ['', 'sample-a-rain']);
      await tap(find.text('1 · 随机'));
      expect(
        tester.widget<ListTile>(find.widgetWithText(ListTile, '样例甲')).enabled,
        isFalse,
      );
      await tap(find.text('样例乙（冬装）'));
      expect(api.settings['selected'], ['sample-b', 'sample-a-rain']);
      await tap(find.text('使用角色库'));
      expect(find.text('指定角色或形态'), findsNothing);
      await tap(find.text('使用角色库'));
      await tap(find.text('2 · 样例甲（雨装）'));
      await tap(find.text('第 2 位改为随机'));
      expect(api.settings['selected'], ['sample-b', '']);
      await tap(find.byTooltip('减少画面人数'));
      expect(api.settings['selected'], ['sample-b']);
      expect(api.settings['count'], 1);
      await tap(find.text('抽取设置'));
      final dialog = find.byType(AlertDialog);
      for (final label in ['画面人数', '使用角色库', '指定角色或形态']) {
        expect(
          find.descendant(of: dialog, matching: find.text(label)),
          findsNothing,
        );
      }
      await tap(find.text('应用设置'));
      expect(api.settings['selected'], ['sample-b']);
      expect(api.actions.toSet(), {'manual/settings'});
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Manual tab resumes, locks and picks associations at width $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 850);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final api = ManualWorkspace();
        String? clipboard;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (m) async {
            if (m.method == 'Clipboard.setData') {
              clipboard = m.arguments['text'];
            }
            return null;
          },
        );
        final delivered = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: IdeaStudioScreen(
              workspace: api,
              sendBrief: (text) async => delivered.add(text),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('手动抽取'));
        await tester.pumpAndSettle();
        expect(find.text('抽取一批 · 1 张'), findsOneWidget);
        expect(api.actions, isEmpty);
        Future<void> tap(String label) async {
          final target = find.text(label);
          await Scrollable.ensureVisible(
            tester.element(target),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        expect(find.text('收藏'), findsNothing);
        expect(find.byTooltip('收藏这张'), findsNothing);
        await tap('预览委托文字');
        final field = find.widgetWithText(TextField, '委托正文');
        expect(tester.widget<TextField>(field).controller!.text, '本张委托：月光，轮廓光');
        await tester.enterText(field, '请画湖边的月光。');
        await tap('复制');
        expect(clipboard, '请画湖边的月光。');
        await tap('复制委托文字');
        expect(clipboard, '请画湖边的月光。');
        await tap('预览委托文字');
        expect(tester.widget<TextField>(field).controller!.text, '请画湖边的月光。');
        await tester.enterText(field, '请画河边的晚霞。');
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('发送给助手'),
          ),
        );
        await tester.pumpAndSettle();
        expect(delivered, ['请画河边的晚霞。']);
        await tap('预览委托文字');
        await tap('恢复模板文字');
        expect(find.text('只保存'), findsNothing);
        await tap('复制');
        expect(clipboard, '本张委托：月光，轮廓光');
        expect(api.customBrief, isNull);
        await tap('月光');
        expect(api.locked, isTrue);
        await tap('重抽未锁定');
        await tap('素材联想');
        await tap('星光');
        await tap('保留 1 项');
        expect(find.text('星光'), findsOneWidget);
        expect(api.extras.single['id'], 'stars');
        expect(api.actions, [
          'manual/template-text',
          'ideas/card-brief',
          'manual/preview',
          'manual/template-text',
          'ideas/card-brief',
          'manual/template-text',
          'ideas/card-brief',
          'manual/lock',
          'manual/reroll',
          'manual/related',
          'manual/supplements',
        ]);
        await tap('抽取设置');
        await tap('取消');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
