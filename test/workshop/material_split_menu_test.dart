import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';
import 'package:plana_app/features/workshop/material_drill_menu.dart';
import '../support/desktop_capture.dart';

const items = <IdeaRow>[
  {
    'group': 'theme',
    'family': '物品',
    'id': 'books',
    'name': '文具与工具',
    'examples': ['书本', '画笔', '日记本'],
    'total': 131,
  },
  {
    'group': 'theme',
    'family': '物品',
    'id': 'food',
    'name': '食物饮品',
    'examples': ['乌龙茶', '西瓜', '面包'],
    'total': 22,
  },
  {
    'group': 'theme',
    'family': '人物',
    'id': 'pose',
    'name': '姿势',
    'examples': ['倚靠', '坐姿', '奔跑'],
    'total': 98,
  },
  {
    'group': 'visual',
    'family': '画法',
    'id': 'color',
    'name': '配色',
    'examples': ['红蓝配色', '落日渐变'],
    'total': 20,
  },
];

void main() {
  setUpAll(loadDesktopCaptureFonts);
  final panel = find.byKey(const ValueKey('material-split-panel'));

  Future<GlobalKey> open(
    WidgetTester t,
    MaterialDrillMenu menu, {
    double width = 860,
  }) async {
    t.view.physicalSize = Size(width, 650);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final capture = GlobalKey();
    await t.pumpWidget(
      RepaintBoundary(
        key: capture,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light().copyWith(
            textTheme: AppTheme.light().textTheme.apply(
              fontFamily: 'Microsoft YaHei',
            ),
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: SizedBox(width: 360, child: menu),
            ),
          ),
        ),
      ),
    );
    final trigger = find.byType(OutlinedButton);
    await t.tap(trigger);
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    final bounds = t.getRect(panel);
    expect(bounds.top, greaterThan(t.getBottomLeft(trigger).dy));
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(bounds.right, lessThanOrEqualTo(width));
    return capture;
  }

  testWidgets(
    'categories search examples and apply only from the right column',
    (t) async {
      MaterialScope? scope;
      final capture = await open(
        t,
        MaterialDrillMenu(
          library: true,
          categories: items,
          scope: const MaterialScope(),
          total: 250,
          onChanged: (s) => scope = s,
        ),
      );
      await captureDesktop(t, capture, 'pr3-category-library');
      await t.tap(find.text('物品'));
      await t.pumpAndSettle();
      expect(scope, isNull);
      expect(find.text('全部「物品」'), findsOneWidget);
      expect(find.text('姿势'), findsNothing);
      await t.enterText(find.byType(TextField), '乌龙');
      await t.pumpAndSettle();
      expect(find.text('全部「物品」'), findsNothing);
      expect(find.text('文具与工具'), findsNothing);
      await t.tap(find.text('食物饮品'));
      await t.pumpAndSettle();
      expect(scope!.categoryQuery, {'category': 'food'});
      expect(panel, findsNothing);
    },
  );

  testWidgets(
    'manual counts use the active draw scope and the rule stays available',
    (t) async {
      MaterialScope? scope;
      final capture = await open(
        t,
        MaterialDrillMenu(
          categories: items,
          scope: const MaterialScope(active: true),
          available: {
            'books': {
              'active': true,
              'count': 2,
              'examples': ['铅笔', '手账'],
            },
            'food': {
              'count': 3,
              'examples': ['西瓜', '苹果', '草莓'],
            },
          },
          onChanged: (s) => scope = s,
        ),
      );
      expect(find.textContaining('铅笔'), findsOneWidget);
      expect(find.textContaining('已启用 · 2 项'), findsOneWidget);
      expect(find.textContaining('食物饮品'), findsNothing);
      await captureDesktop(t, capture, 'pr3-category-manual');
      await t.tap(find.text('全部分类'));
      await t.pumpAndSettle();
      expect(scope!.request, isEmpty);
      expect(panel, findsOneWidget);
      expect(find.textContaining('食物饮品'), findsOneWidget);
      await t.tap(find.text('当前规则（仅启用分类）'));
      await t.pumpAndSettle();
      expect(scope!.active, isTrue);
      expect(panel, findsOneWidget);
      expect(find.textContaining('食物饮品'), findsNothing);
      await t.tap(find.byKey(const ValueKey('material-enter-theme-物品')));
      await t.pumpAndSettle();
      await t.tap(find.text('全部「物品」'));
      await t.pumpAndSettle();
      expect(scope!.request, {
        'activeOnly': true,
        'group': 'theme',
        'family': '物品',
      });
      expect(panel, findsNothing);
    },
  );

  testWidgets(
    'draft selections preview removable chips and can be cleared or cancelled',
    (t) async {
      List<String>? ids;
      final capture = await open(
        t,
        MaterialDrillMenu.multiple(
          categories: items,
          selectedIds: const ['books', 'color'],
          onConfirm: (v) => ids = v,
        ),
      );
      await captureDesktop(t, capture, 'pr3-category-edit');
      await t.tap(find.byKey(const ValueKey('material-remove-books')));
      await t.pumpAndSettle();
      expect(find.text('已选 1 / 30'), findsOneWidget);
      await t.tap(find.text('清空'));
      await t.pumpAndSettle();
      expect(find.text('已选 0 / 30'), findsOneWidget);
      await t.tap(find.text('取消'));
      expect(ids, isNull);
    },
  );

  testWidgets('cannot exceed 30 across groups in a narrow anchored menu', (
    t,
  ) async {
    final more = [
      for (var i = 0; i < 30; i++)
        <String, dynamic>{
          'id': 'c$i',
          'name': '小类$i',
          'group': 'visual',
          'family': '画法',
        },
    ];
    List<String>? ids;
    await open(
      t,
      MaterialDrillMenu.multiple(
        categories: [...items, ...more],
        selectedIds: more.map((c) => c['id'] as String).toList(),
        onConfirm: (v) => ids = v,
      ),
      width: 380,
    );
    final box = find.byKey(const ValueKey('material-check-books'));
    expect(t.widget<Checkbox>(box).onChanged, isNull);
    await t.tap(find.text('清空'));
    await t.pumpAndSettle();
    await t.tap(box);
    await t.pumpAndSettle();
    await t.tap(find.text('确定'));
    await t.pumpAndSettle();
    expect(ids, ['books']);
    expect(t.takeException(), isNull);
  });
}
