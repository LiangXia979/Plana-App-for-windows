import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';
import 'package:plana_app/features/workshop/manual_candidates.dart';

const _categories = <IdeaRow>[
  {'id': 'actions', 'group': 'theme', 'family': '人物', 'name': '动作'},
  {'id': 'lighting', 'group': 'visual', 'family': '表现', 'name': '照明'},
];

class _Api extends IdeaWorkspace {
  final requests = <IdeaRow>[];
  @override
  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    expect(path, 'manual/candidates');
    final call = body!;
    requests.add(call);
    final category = call['category'];
    final limits =
        call['settings']['categories'][category]['materialIds'] as List?;
    final items =
        <IdeaRow>[
              {'id': 'shared', 'label': '共用素材'},
              if (category == 'lighting')
                {'id': 'light', 'label': '集中照亮人物的聚光光束'}
              else ...[
                {'id': 'pose', 'label': '伸懒腰'},
                for (var i = 0; i < 42; i++) {'id': '$i', 'label': '动作$i'},
              ],
            ]
            .where(
              (m) =>
                  (limits == null || limits.contains(m['id'])) &&
                  (m['label'].contains(call['q']) ||
                      m['label'] == call['alsoMatch']),
            )
            .toList();
    return {
      'rows': items.skip(call['offset']).take(40).toList(),
      'total': items.length,
    };
  }
}

void main() {
  Future<_Api> open(
    WidgetTester t, {
    bool editable = false,
    bool limited = true,
  }) async {
    final api = _Api();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CandidateBrowser(
            api: api,
            revision: 7,
            editable: editable,
            categories: editable ? [_categories.first] : _categories,
            settings: <String, dynamic>{
              'materialScope': 'reviewed',
              'categories': <String, dynamic>{
                'actions': <String, dynamic>{
                  'enabled': true,
                  if (limited) 'materialIds': ['pose', 'shared'],
                },
                'lighting': <String, dynamic>{
                  'enabled': true,
                  'materialIds': ['shared', 'light'],
                },
              },
            },
            limits: const {
              'actions': ['伸懒腰', '共用素材'],
            },
            available: {
              'actions': {'count': limited ? 2 : 44},
              'lighting': {'count': 2},
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return api;
  }

  Color? tileColor(WidgetTester t, String label) {
    final text = find.descendant(
      of: find.byType(GridView),
      matching: find.text(label),
    );
    return t
        .widget<Material>(
          find.ancestor(of: text, matching: find.byType(Material)).first,
        )
        .color;
  }

  testWidgets(
    'limited previews remain neutral across categories, including shared IDs',
    (t) async {
      final api = await open(t);
      final colors = Theme.of(
        t.element(find.byType(CandidateBrowser)),
      ).colorScheme;
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('全部已审核 · 规则限定 2 项'), findsOneWidget);
      expect(tileColor(t, '伸懒腰'), colors.surfaceContainerLowest);
      await t.enterText(find.byType(TextField), '伸');
      await t.tap(find.byType(DropdownButton<String>));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('照明').last);
      await t.pumpAndSettle();
      expect(api.requests.last['category'], 'lighting');
      expect(api.requests.last['q'], '');
      expect(
        api.requests.last['settings']['categories']['lighting']['materialIds'],
        ['shared', 'light'],
      );
      expect(tileColor(t, '人物聚光'), colors.surfaceContainerLowest);
      expect(tileColor(t, '共用素材'), colors.surfaceContainerLowest);
      expect(find.text('伸懒腰'), findsNothing);
      expect(find.byTooltip('集中照亮人物的聚光光束'), findsOneWidget);
      for (final term in ['人物聚光', '照亮人物']) {
        await t.enterText(find.byType(TextField), term);
        await t.pump(const Duration(milliseconds: 250));
        await t.pumpAndSettle();
        expect(api.requests.last['q'], term);
        expect(tileColor(t, '人物聚光'), colors.surfaceContainerLowest);
        expect(find.text('共用素材'), findsNothing);
      }
    },
  );

  testWidgets(
    'editing keeps the original checks and lets other items be checked',
    (t) async {
      final api = await open(t, editable: true);
      final colors = Theme.of(
        t.element(find.byType(CandidateBrowser)),
      ).colorScheme;
      final cats = api.requests.single['settings']['categories'];
      expect(cats['actions']['materialIds'], isNull);
      expect(cats['lighting']['materialIds'], ['shared', 'light']);
      expect(tileColor(t, '伸懒腰'), colors.secondaryContainer);
      expect(tileColor(t, '动作0'), colors.surfaceContainerLowest);
      await t.tap(find.text('动作0'));
      await t.pumpAndSettle();
      expect(tileColor(t, '动作0'), colors.secondaryContainer);
      expect(find.text('限定 3 项'), findsOneWidget);
      await t.tap(find.text('清空'));
      await t.pumpAndSettle();
      expect(tileColor(t, '伸懒腰'), colors.surfaceContainerLowest);
    },
  );

  testWidgets('new query hides stale pagination and starts on the first page', (
    t,
  ) async {
    final api = await open(t, limited: false);
    await t.tap(find.byTooltip('下一页'));
    await t.pumpAndSettle();
    expect(api.requests.last['offset'], 40);
    await t.enterText(find.byType(TextField), '伸懒');
    await t.pump();
    expect(find.byTooltip('上一页'), findsNothing);
    await t.pump(const Duration(milliseconds: 250));
    await t.pumpAndSettle();
    expect(api.requests.last['offset'], 0);
    expect(find.text('伸懒腰'), findsOneWidget);
    expect(find.text('全部已审核 · 匹配 1 项'), findsOneWidget);
  });
}
