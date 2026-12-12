import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/workshop/idea_studio_screen.dart';
import 'package:plana_app/features/workshop/idea_draw_monitor.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';
import 'package:plana_app/features/workshop/tarot_card.dart';
import 'manual_draw_view_test.dart' show ManualWorkspace;

class TestWorkspace extends IdeaWorkspace {
  bool needsLibrary = false;
  final posts = <String>[];
  IdeaRow? last;
  String phase = 'ready';
  String? message;
  List<IdeaRow>? runEvents;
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
    if (path == 'ideas/builtin') needsLibrary = false;
    if (path == 'ideas/catalog' || path == 'ideas/builtin') {
      if (needsLibrary) return null;
      return {
        'rulePresets': <IdeaRow>[],
        'categories': <IdeaRow>[],
        'favorites': <IdeaRow>[],
        'revision': 1,
      };
    }
    if (path == 'ideas/search') return {'rows': <IdeaRow>[], 'total': 0};
    if (path == 'manual/state') return ManualWorkspace().state;
    if (path == 'constellation/stop-plan') phase = 'ready';
    return {
      'phase': phase,
      'message': ?message,
      'cards': deck,
      'runEvents': ?runEvents,
    };
  }
}

void main() {
  testWidgets(
    'fresh install can open the bundled library without importing private data',
    (t) async {
      final api = TestWorkspace()..needsLibrary = true;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            appStoresProvider.overrideWithValue(AppStores.ephemeral()),
          ],
          child: MaterialApp(home: IdeaStudioScreen(workspace: api)),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('导入已有 Idea 库'), findsOneWidget);
      await t.tap(find.text('使用内置素材库'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('manual-rule-picker')), findsOneWidget);
      expect(api.importFrom, isNull);
      expect(api.posts, isEmpty);
    },
  );

  Future<void> openStars(WidgetTester tester, TestWorkspace api) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStoresProvider.overrideWithValue(AppStores.ephemeral())],
        child: MaterialApp(home: IdeaStudioScreen(workspace: api)),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('星座牌'));
  }

  for (final longBrief in [false, true]) {
    testWidgets(
      'a short window reveals the selected brief without sending it (long: $longBrief)',
      (tester) async {
        tester.view.physicalSize = const Size(880, 550);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final api = TestWorkspace();
        if (longBrief) api.deck.first['brief'] = '在雾中以远景描绘树影\n' * 20;
        await openStars(tester, api);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(TarotCard).first);
        await tester.pumpAndSettle();
        expect(find.text('画风 · 水彩').hitTestable(), findsOneWidget);
        expect(find.byType(TextField).hitTestable(), findsOneWidget);
        if (!longBrief) {
          expect(find.text('保存修改').hitTestable(), findsOneWidget);
          expect(find.text('画这张').hitTestable(), findsOneWidget);
        }
        expect(api.posts, isEmpty);
      },
    );
  }

  testWidgets(
    'changing one revealed card style preserves the draft and other cards',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = TestWorkspace();
      await openStars(tester, api);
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
    await openStars(tester, api);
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
    expect(find.text('本批模型请求 2 次 · 未返回用量'), findsOneWidget);
    await tester.tap(find.text('抽牌记录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('纳入 24 组'), findsOneWidget);
    expect(find.text('聊天模型 · 比较首批候选'), findsOneWidget);
  });
  testWidgets(
    'current batch remains accessible with a previous card open after an error',
    (tester) async {
      final api = TestWorkspace()
        ..phase = 'error'
        ..runEvents = [
          {
            'kind': 'model',
            'stage': '筛选',
            'usage': {'inputTokens': 1310, 'outputTokens': 50},
          },
          {
            'kind': 'model',
            'stage': '复核',
            'usage': {'inputTokens': 600, 'outputTokens': 40},
          },
          {
            'kind': 'decision',
            'branch': 0,
            'round': 1,
            'action': 'reject',
            'candidate': 0,
            'focus': '全部组合都在室外。',
          },
          {'kind': 'budget', 'message': '已到本次请求上限。'},
        ];
      await openStars(tester, api);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TarotCard).first);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, 640));
      await tester.pumpAndSettle();
      final monitor = find.text('抽牌记录');
      await tester.ensureVisible(monitor);
      await tester.pumpAndSettle();
      expect(find.text('本批模型请求 2 次 · 2,000 tokens'), findsOneWidget);
      await tester.tap(monitor);
      await tester.pumpAndSettle();
      expect(find.textContaining('候选 0'), findsNothing);
      expect(find.text('第 1 轮 · 淘汰'), findsOneWidget);
      expect(find.text('全部组合都在室外。'), findsOneWidget);
      expect(find.text('已到本次请求上限。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'no candidates accepted is a normal result and previous cards stay usable',
    (tester) async {
      const message = '本轮没有入选，已保留上一轮的牌。';
      final api = TestWorkspace()
        ..phase = 'empty'
        ..message = message
        ..runEvents = [
          {
            'kind': 'decision',
            'branch': 0,
            'round': 1,
            'action': 'shortlist',
            'focus': '候选里都缺少夜景。',
          },
        ];
      await openStars(tester, api);
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is SelectableText && w.data == message),
        findsNothing,
      );
      expect(find.text('重新抽牌'), findsOneWidget);
      await tester.tap(find.byType(TarotCard).first);
      await tester.pumpAndSettle();
      expect(find.text('画这张'), findsOneWidget);
      await tester.drag(find.byType(ListView).first, const Offset(0, 640));
      await tester.pumpAndSettle();
      await tester.tap(find.text('抽牌记录'));
      await tester.pumpAndSettle();
      expect(find.text('第 1 轮 · 初选'), findsOneWidget);
      expect(find.text('候选里都缺少夜景。'), findsOneWidget);
    },
  );

  testWidgets(
    'estimates and missing usage never masquerade as a complete total',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: IdeaDrawMonitor(
                events: [
                  {
                    'kind': 'model',
                    'stage': '筛选',
                    'usage': {
                      'inputTokens': 1100,
                      'outputTokens': 100,
                      'estimated': true,
                    },
                  },
                  {
                    'kind': 'model',
                    'stage': '复核',
                    'usage': {'inputTokens': 210, 'outputTokens': 110},
                  },
                  {'kind': 'model', 'stage': '写牌'},
                  {
                    'kind': 'decision',
                    'branch': 1,
                    'round': 1,
                    'action': 'accept',
                    'candidate': 5,
                    'focus': '镜面倒影表现时间变化。',
                    'rejected': '窗框挡住另一人的脸。',
                  },
                  {
                    'kind': 'decision',
                    'branch': 2,
                    'round': 1,
                    'action': 'redraw',
                    'focus': '地点不符。',
                  },
                  {
                    'kind': 'decision',
                    'branch': 3,
                    'round': 1,
                    'action': 'fresh',
                    'focus': '与前一张太相似。',
                  },
                ],
              ),
            ),
          ),
        ),
      );
      expect(
        find.text('本批模型请求 3 次 · 约 1,520 tokens（已统计 2/3 次）'),
        findsOneWidget,
      );
      await tester.tap(find.text('抽牌记录'));
      await tester.pumpAndSettle();
      expect(find.textContaining('输入 1,100 · 输出 100（估算）'), findsOneWidget);
      expect(find.textContaining('方向 A · 候选 5 · 入选'), findsOneWidget);
      expect(find.text('未入选　窗框挡住另一人的脸。'), findsOneWidget);
      expect(find.textContaining('方向 B · 部分重抽'), findsOneWidget);
      expect(find.textContaining('方向 C · 整组重抽'), findsOneWidget);
      expect(find.textContaining('候选 null'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'old decks open as title-only cards; selection and saving never submit a draw',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = TestWorkspace();
      await openStars(tester, api);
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
      final container = ProviderScope.containerOf(
        tester.element(find.byType(IdeaStudioScreen)),
        listen: false,
      );
      expect(
        api.last?['canvasId'],
        container.read(canvasWorkspaceProvider).activeId,
      );
      expect(api.last?['newCanvas'], true);
      await tester.tap(find.text('覆盖当前画布'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('画这张'));
      await tester.pumpAndSettle();
      expect(api.last?['newCanvas'], false);
      expect(container.read(canvasWorkspaceProvider).canvases, hasLength(1));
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
      await openStars(tester, api);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TarotCard).first);
      await tester.pumpAndSettle();
      expect(find.text('选择依据　保留光源'), findsOneWidget);
      final monitor = find.text('抽牌记录');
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
