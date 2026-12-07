import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/workshop/idea_studio_screen.dart';
import 'package:plana_app/features/workshop/idea_draw_monitor.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';
import 'package:plana_app/features/workshop/tarot_card.dart';

class TestWorkspace extends IdeaWorkspace {
  final posts = <String>[];
  IdeaRow? last;
  String phase = 'ready';
  bool failStyles = false;
  final deck = [
    for (final (i, name) in ['雾里露出半截袖口', '我在车边等你', '转过来才是我的生日'].indexed)
      {
        'id': 'star-$i',
        'title': name,
        'concept': '隐藏的旧简介',
        'brief': '在雾中以远景描绘树影',
        'cast': ['样例甲'],
        'styleName': '水彩',
        'rule': '光影插画',
        'scope': '常用精选',
        'materials': [
          {'label': '月光'},
        ],
        'locks': ['月光'],
        'supplements': ['流云'],
        'reason': '保留光源',
      },
  ];
  @override
  Future<void> connect() async {}
  @override
  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    if (body != null) {
      posts.add(path);
      last = body;
    }
    if (path == 'constellation/styles' && failStyles) throw StateError('离线');
    if (path == 'constellation/styles') {
      return [
        {'id': 'ink', 'name': '墨线'},
      ];
    }
    if (path == 'constellation/set-style') {
      deck.firstWhere((c) => c['id'] == body!['id']).addAll({
        'style': body!['style'] as String,
        'styleName': body['styleName'] as String,
      });
    }
    if (path == 'ideas/catalog') {
      return {
        'rulePresets': <IdeaRow>[],
        'categories': <IdeaRow>[],
        'favorites': <IdeaRow>[],
        'revision': 1,
      };
    }
    if (path == 'ideas/search') return {'rows': <IdeaRow>[], 'total': 0};
    if (path == 'constellation/stop-plan') phase = 'ready';
    return {'phase': phase, 'cards': deck};
  }
}

void main() {
  testWidgets(
    'changing one revealed card style preserves the draft and other cards',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = TestWorkspace();
      await tester.pumpWidget(
        MaterialApp(home: IdeaStudioScreen(workspace: api)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TarotCard).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '留着这段未保存修改');
      await tester.ensureVisible(find.text('画风 · 水彩'));
      api.failStyles = true;
      await tester.tap(find.text('画风 · 水彩'));
      await tester.pumpAndSettle();
      expect(find.textContaining('画风读取失败'), findsOneWidget);
      expect(api.posts, isEmpty);
      api.failStyles = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(api.posts, isEmpty);
      await tester.tap(find.text('画风 · 水彩'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('墨线'));
      await tester.pumpAndSettle();
      expect(find.text('画风 · 墨线'), findsOneWidget);
      expect(find.text('留着这段未保存修改'), findsOneWidget);
      expect(api.deck[1]['styleName'], '水彩');
      expect(api.posts, ['constellation/set-style']);
    },
  );
  testWidgets('stop during a pending deal keeps the last completed cards', (
    tester,
  ) async {
    final api = TestWorkspace()..phase = 'planning';
    await tester.pumpWidget(
      MaterialApp(home: IdeaStudioScreen(workspace: api)),
    );
    await tester.pump();
    expect(find.text('停止抽牌'), findsOneWidget);
    await tester.tap(find.text('停止抽牌'));
    await tester.pumpAndSettle();
    expect(api.posts, ['constellation/stop-plan']);
    expect(find.byType(TarotCard), findsNWidgets(3));
    expect(find.text('重新抽牌'), findsOneWidget);
  });
  testWidgets('model requests count separately from candidate groups', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: IdeaDrawMonitor(
            events: [
              {
                'kind': 'draw',
                'round': 1,
                'branch': 0,
                'rule': '动作',
                'scope': 'common',
                'count': 24,
                'unique': 24,
              },
              {'kind': 'model', 'branch': 0, 'stage': '比较首批候选'},
              {'kind': 'model', 'branch': 0, 'stage': '选定素材并写三张牌'},
            ],
          ),
        ),
      ),
    );
    expect(find.textContaining('本批模型请求 2 次'), findsOneWidget);
    await tester.tap(find.text('素材引擎记录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('纳入 24 组'), findsOneWidget);
    expect(find.text('聊天模型 · 比较首批候选'), findsOneWidget);
  });
  testWidgets(
    'old decks open as title-only cards; selection and saving never submit a draw',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = TestWorkspace();
      await tester.pumpWidget(
        MaterialApp(home: IdeaStudioScreen(workspace: api)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TarotCard), findsNWidgets(3));
      expect(find.text('隐藏的旧简介'), findsNothing);
      expect(find.text('画这张'), findsNothing);
      expect(find.text('我在车边等'), findsNothing);
      await tester.tap(find.text('我在车边等你'));
      await tester.pumpAndSettle();
      expect(find.text('画这张'), findsOneWidget);
      expect(find.text('月光'), findsOneWidget);
      expect(find.text('流云'), findsOneWidget);
      expect(find.textContaining('旧牌保存的素材'), findsOneWidget);
      expect(find.textContaining('保留光源'), findsNothing);
      await tester.tap(find.byType(TarotCard).at(1));
      await tester.pumpAndSettle();
      expect(find.text('画这张'), findsNothing);
      await tester.tap(find.text('我在车边等你'));
      await tester.pumpAndSettle();
      expect(api.posts, isEmpty);
      await tester.enterText(find.byType(TextField), '改为平视');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('保存修改'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存修改'));
      await tester.pumpAndSettle();
      expect(api.posts, ['constellation/edit']);
      expect(api.last, {'id': 'star-1', 'brief': '改为平视'});
      await tester.tap(find.text('素材库'));
      await tester.pumpAndSettle();
      expect(find.text('全部分类'), findsOneWidget);
      await tester.tap(find.text('星座牌'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('画这张'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('画这张'));
      await tester.pumpAndSettle();
      expect(api.posts, ['constellation/edit', 'constellation/draw']);
      expect(api.last?['brief'], '改为平视');
    },
  );
  testWidgets(
    'draw rounds, lock sets and association queries come from engine receipts',
    (tester) async {
      tester.view.physicalSize = const Size(780, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = TestWorkspace();
      api.deck.first.addAll({
        'sourceBrief': api.deck.first['brief']!,
        'audit': {
          'initial': 3,
          'variant': 2,
          'branch': 1,
          'events': [
            {'kind': 'draw', 'round': 1, 'branch': 0, 'count': 6, 'locks': []},
            {
              'kind': 'draw',
              'round': 2,
              'branch': 1,
              'count': 1,
              'source': 1,
              'target': 2,
              'locks': [],
            },
            {
              'kind': 'related',
              'round': 3,
              'branch': 1,
              'count': 3,
              'target': 2,
            },
          ],
        },
      });
      await tester.pumpWidget(
        MaterialApp(home: IdeaStudioScreen(workspace: api)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TarotCard).first);
      await tester.pumpAndSettle();
      expect(find.text('选择依据　保留光源'), findsOneWidget);
      final monitor = find.text('素材引擎记录');
      await tester.ensureVisible(monitor);
      await tester.pumpAndSettle();
      await tester.tap(monitor);
      await tester.pumpAndSettle();
      expect(find.text('此牌实抽 2 轮 · 2 次抽取 · 联想 1 次'), findsOneWidget);
      expect(find.textContaining('未锁素材'), findsOneWidget);
      expect(find.textContaining('返回 3 项'), findsOneWidget);
      expect(find.textContaining('采用联想：流云'), findsOneWidget);
      expect(api.posts, isEmpty);
    },
  );
}
