import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/workshop/idea_studio_screen.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';

import '../support/desktop_capture.dart';
import 'idea_studio_screen_test.dart' show TestWorkspace;

class _BudgetWorkspace extends TestWorkspace {
  @override
  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    if (path == 'workshop/models') {
      return <IdeaRow>[
        {'id': 'other', 'name': '可用对话模型'},
        {'id': 'agy:demo/pro', 'name': 'Antigravity', 'writerOnly': true},
      ];
    }
    if (path == 'ideas/ocs') return {'records': <IdeaRow>[]};
    final result = await super.request(path, body: body, query: query);
    if (path == 'constellation/options') return {'options': body};
    if (path == 'ideas/catalog') {
      result['rulePresets'] = [
        {'id': 'r', 'name': '光影插画', 'settings': <String, dynamic>{}},
      ];
    }
    return result;
  }
}

void main() {
  setUpAll(loadDesktopCaptureFonts);
  for (final image in [false, true]) {
    testWidgets(
      'blocked star planner opens and reveals its own picker, image=$image',
      (t) async {
        final api = _BudgetWorkspace();
        if (image) api.deck.clear();
        final capture = GlobalKey();
        t.view.physicalSize = const Size(1024, 640);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              appStoresProvider.overrideWithValue(AppStores.ephemeral()),
              desktopModeProvider.overrideWithValue(true),
              effectiveAssistantModelKeyProvider.overrideWithValue(
                image ? 'image:agy:demo/pro' : 'agy:demo/pro',
              ),
            ],
            child: RepaintBoundary(
              key: capture,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: AppTheme.light(const ThemeSettings().seed.color)
                    .copyWith(
                      textTheme: AppTheme.light(
                        const ThemeSettings().seed.color,
                      ).textTheme.apply(fontFamily: 'Microsoft YaHei'),
                    ),
                home: Scaffold(body: IdeaStudioScreen(workspace: api)),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('星座牌'));
        await t.pumpAndSettle();
        expect(find.text('模型与回复'), findsNothing);
        await t.tap(find.text(image ? '开始抽牌' : '重新抽牌'));
        await t.pumpAndSettle();
        expect(api.posts, isNot(contains('constellation/plan')));
        expect(
          find
              .textContaining(image ? '当前选中的是出图模型' : '不支持星座牌多步抽卡')
              .hitTestable(),
          findsOneWidget,
        );
        expect(find.text('抽卡模型').hitTestable(), findsOneWidget);
        if (!image) await captureDesktop(t, capture, 'star-planner-error');
        await t.tap(find.text('跟随当前助手').first);
        await t.pumpAndSettle();
        expect(find.text('Antigravity'), findsNothing);
        await t.tap(find.text('可用对话模型').last);
        await t.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('workshop-planner-error')),
          findsNothing,
        );
        await t.tap(find.widgetWithText(FilledButton, '应用'));
        await t.pumpAndSettle();
        expect(api.last!['planner'], 'other');
        expect(api.posts, isNot(contains('constellation/plan')));
        await t.tap(find.text(image ? '开始抽牌' : '重新抽牌'));
        await t.pumpAndSettle();
        expect(api.posts.last, 'constellation/plan');
        expect(t.takeException(), isNull);
      },
    );
  }
  for (final dock in [false, true]) {
    testWidgets('star token budget in ${dock ? "sidebar" : "workshop"}', (
      t,
    ) async {
      final api = _BudgetWorkspace();
      final capture = GlobalKey();
      final theme = AppTheme.light(
        const ThemeSettings(seedKey: 'teal').seed.color,
      );
      t.view.physicalSize = dock ? const Size(920, 640) : const Size(1360, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            appStoresProvider.overrideWithValue(AppStores.ephemeral()),
            desktopModeProvider.overrideWithValue(true),
          ],
          child: RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme.copyWith(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
              ),
              home: Scaffold(
                body: Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    width: dock ? 336 : double.infinity,
                    child: IdeaStudioScreen(embedded: dock, workspace: api),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap(find.text('星座牌'));
      final settings = dock ? find.byTooltip('抽牌设置') : find.text('抽牌设置');
      final apply = find.widgetWithText(FilledButton, '应用');
      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == '每批上限',
      );
      await tap(settings);
      expect(find.text('默认 20,000'), findsOneWidget);
      expect(field, findsNothing);
      if (!dock) await captureDesktop(t, capture, 'star-budget-default');
      await tap(find.text('自定义'));
      expect(t.widget<TextField>(field).controller!.text, '20000');
      for (final invalid in ['', '0', '-1', '1.5', 'abc']) {
        await t.enterText(field, invalid);
        await t.pumpAndSettle();
        expect(t.widget<FilledButton>(apply).onPressed, isNull);
      }
      await t.enterText(field, '37500');
      await t.pumpAndSettle();
      if (!dock) await captureDesktop(t, capture, 'star-budget-custom');
      await tap(apply);
      expect(api.last!['tokenBudget'], 37500);
      await tap(settings);
      expect(t.widget<TextField>(field).controller!.text, '37500');
      await tap(find.text('默认 20,000'));
      await tap(find.text('取消'));
      await tap(find.text('重新抽牌'));
      expect(api.posts.last, 'constellation/plan');
      expect(api.last!['tokenBudget'], 37500);
      await tap(settings);
      await tap(find.text('默认 20,000'));
      await tap(apply);
      expect(api.last!['tokenBudget'], 20000);
    });
  }
}
