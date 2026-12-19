import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/workshop/constellation_desk.dart';
import 'package:plana_app/features/workshop/idea_studio_screen.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';
import 'package:plana_app/features/workshop/star_orbit_motion.dart';
import 'package:plana_app/features/workshop/tarot_card.dart';

import '../support/desktop_capture.dart';
import 'idea_studio_screen_test.dart' show TestWorkspace;

class _SlowWorkspace extends TestWorkspace {
  final delayedPoll = Completer<IdeaRow>();
  bool pollSent = false;

  @override
  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    if (path == 'constellation/explore') {
      posts.add(path);
      phase = 'planning';
      return {'phase': phase, 'active': body!['id'], 'cards': deck};
    }
    if (path == 'constellation/state' && phase == 'planning' && !pollSent) {
      pollSent = true;
      return delayedPoll.future;
    }
    if (path == 'constellation/stop-plan') {
      posts.add(path);
      phase = 'ready';
      return {
        'phase': phase,
        'cancelled': true,
        'message': '已停止抽牌',
        'cards': deck,
      };
    }
    if (path == 'constellation/plan') phase = 'planning';
    return super.request(path, body: body, query: query);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopCaptureFonts);

  test('only new cumulative output accelerates the orbit without a jump', () {
    final tokens = orbitOutputTokens({
      'runEvents': [
        {
          'kind': 'model',
          'usage': {'inputTokens': 6000, 'outputTokens': 500},
        },
        {
          'kind': 'draw',
          'usage': {'outputTokens': 100},
        },
        {'kind': 'model'},
        {
          'kind': 'model',
          'usage': {'outputTokens': 700, 'estimated': true},
        },
      ],
    });
    expect(tokens, 1200);
    final orbit = StarOrbitMotion();
    final before = orbit.sample(2);
    orbit.receive(2, tokens);
    expect(orbit.sample(2), before);
    expect(orbit.sample(2.3).speed, greaterThan(before.speed));
    final future = orbit.sample(4);
    orbit.receive(2.5, tokens);
    orbit.receive(2.6, 20);
    expect(orbit.sample(4), future);
    orbit.receive(4, 5000);
    expect(orbit.sample(4), future);
    expect(orbit.sample(10).speed, closeTo(2.6, 1e-10));
  });

  test('every ordered triplet crosses the front exactly once per release', () {
    final orbit = StarOrbitMotion()..receive(0, 1600);
    for (var a = 0; a < 13; a++) {
      for (var b = 0; b < 13; b++) {
        for (var c = 0; c < 13; c++) {
          if (a == b || a == c || b == c) continue;
          final plan = OrbitDeal(5, orbit.sample(5), [a, b, c], 13);
          var previous = 0.0;
          for (final turn in plan.turns) {
            expect(turn.release, greaterThan(previous));
            final angle =
                plan.angleAt(turn.release) + turn.index * orbitTau / 13;
            expect(angle % orbitTau, closeTo(math.pi, 1e-8));
            previous = turn.release;
          }
          expect(plan.done, lessThan(3));
        }
      }
    }
  });

  Future<GlobalKey> mount(
    WidgetTester tester,
    TestWorkspace api, {
    bool dock = false,
    bool enabled = true,
    bool reduced = false,
    ValueNotifier<bool>? mode,
  }) async {
    final embedded = mode ?? ValueNotifier(dock);
    addTearDown(embedded.dispose);
    final key = GlobalKey();
    final theme = AppTheme.light();
    tester.view.physicalSize = const Size(1320, 810);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStoresProvider.overrideWithValue(AppStores.ephemeral()),
          desktopModeProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
          ),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: ValueListenableBuilder<bool>(
                valueListenable: embedded,
                builder: (context, dock, _) => SizedBox(
                  width: dock ? 336 : 1320,
                  height: 810,
                  child: RepaintBoundary(
                    key: key,
                    child: Builder(
                      builder: (context) => MediaQuery(
                        data: MediaQuery.of(
                          context,
                        ).copyWith(disableAnimations: reduced),
                        child: IdeaStudioScreen(workspace: api, embedded: dock),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!enabled) {
      ProviderScope.containerOf(key.currentContext!, listen: false)
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(workshopDrawAnimation: false));
    }
    await tester.pump();
    await tester.tap(find.text('星座牌'));
    await tester.pump();
    return key;
  }

  final orbit = find.byKey(const ValueKey('star-orbit'));
  for (final dock in [false, true]) {
    testWidgets(
      'stop immediately unlocks star tools and ignores a stale poll dock=$dock',
      (tester) async {
        final api = _SlowWorkspace();
        api.deck.first['written'] = {
          'brief': api.deck.first['brief'],
          'prompt': 'sunny balcony',
        };
        final capture = await mount(tester, api, dock: dock);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byType(dock ? StarOverviewTile : TarotCard).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('再构思'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('重新构思这张牌'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(seconds: 2));
        expect(api.pollSent, isTrue);
        final field = find.byKey(const ValueKey('brief-star-0'));
        expect(tester.widget<TextField>(field).readOnly, isTrue);
        await tester.tap(find.text('停止抽牌'));
        await tester.pump();
        expect(find.text('重新抽牌'), findsOneWidget);
        expect(find.textContaining('正在停止'), findsNothing);
        expect(find.textContaining('等待当前调用'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(tester.widget<TextField>(field).readOnly, isFalse);
        for (final key in [
          'explore-star-0',
          'star-writer-preview',
          'star-save-inspiration',
        ]) {
          final target = find.byKey(ValueKey(key));
          final button = tester.widget<TextButton>(target);
          expect(button.enabled, isTrue);
          expect(
            button.style!.textStyle!.resolve({}),
            Theme.of(tester.element(target)).textTheme.labelMedium,
          );
        }
        for (final key in ['star-fill', 'star-draw']) {
          expect(
            tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).enabled,
            isTrue,
          );
        }
        await tester.pumpAndSettle();
        await captureDesktop(
          tester,
          capture,
          dock ? 'workshop-stop-dock' : 'workshop-stop-main',
        );
        await tester.tap(find.text('重新抽牌'));
        await tester.pump();
        expect(orbit, findsOneWidget);
        api.delayedPoll.complete({
          'phase': 'planning',
          'active': 'star-0',
          'message': '过期回执',
          'cards': api.deck,
        });
        await tester.pump();
        expect(orbit, findsOneWidget);
        expect(find.text('过期回执'), findsNothing);
        await tester.tap(find.text('停止抽牌'));
        await tester.pump();
        expect(orbit, findsNothing);
        expect(find.text('重新抽牌'), findsOneWidget);
        expect(
          find.byType(dock ? StarOverviewTile : TarotCard),
          findsNWidgets(3),
        );
        expect(api.posts, [
          'constellation/explore',
          'constellation/stop-plan',
          'constellation/plan',
          'constellation/stop-plan',
        ]);
        await tester.pumpWidget(const SizedBox());
      },
    );

    for (final count in [1, 2, 3]) {
      testWidgets('real orbit to $count cards dock=$dock', (tester) async {
        final api = TestWorkspace()
          ..phase = 'planning'
          ..message = '初选素材组合'
          ..runEvents = [
            {
              'kind': 'model',
              'usage': {'inputTokens': 200, 'outputTokens': 780},
            },
          ];
        final capture = await mount(tester, api, dock: dock);
        await tester.pump(const Duration(milliseconds: 700));
        expect(orbit, findsOneWidget);
        expect(
          find.descendant(of: orbit, matching: find.byType(StarCoverArt)),
          findsNWidgets(13),
        );
        expect(find.byType(TarotCard), findsNothing);
        final label = dock ? 'dock' : 'main';
        if (count == 3) {
          await captureDesktop(tester, capture, 'workshop-$label-wait');
        }
        api.phase = 'ready';
        api.deck.length = count;
        for (final (i, card) in api.deck.indexed) {
          card['id'] = 'new-$i';
          card['coverId'] = [9, 5, 12][i];
        }
        await tester.pump(const Duration(milliseconds: 640));
        await tester.pump();
        expect(orbit, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 720));
        if (count == 3) {
          await captureDesktop(tester, capture, 'workshop-$label-flight');
        }
        await tester.pumpAndSettle();
        expect(orbit, findsNothing);
        expect(
          find.byType(dock ? StarOverviewTile : TarotCard),
          findsNWidgets(count),
        );
        if (count == 3) {
          await captureDesktop(tester, capture, 'workshop-$label-ready');
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
  testWidgets(
    'a redraw can move between both layouts and restart during the deal',
    (tester) async {
      final api = TestWorkspace();
      final mode = ValueNotifier(false);
      await mount(tester, api, mode: mode);
      await tester.pumpAndSettle();
      expect(orbit, findsNothing);
      for (var round = 0; round < 2; round++) {
        api.phase = 'planning';
        await tester.tap(find.text('重新抽牌'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(orbit, findsOneWidget);
        for (final (i, card) in api.deck.indexed) {
          card['id'] = 'round-$round-$i';
        }
        api.phase = 'ready';
        await tester.pump(const Duration(milliseconds: 650));
        await tester.pump();
        mode.value = !mode.value;
        await tester.pump(const Duration(milliseconds: 100));
        tester.view.physicalSize = Size(1120, round == 0 ? 610 : 790);
        await tester.pump(const Duration(milliseconds: 650));
        expect(orbit, findsOneWidget);
      }
      await tester.pumpAndSettle();
      expect(orbit, findsNothing);
      expect(find.byType(TarotCard), findsNWidgets(3));
      expect(api.posts, ['constellation/plan', 'constellation/plan']);
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in ['off', 'reduced', 'error', 'empty']) {
    testWidgets('no lingering orbit after $mode', (tester) async {
      final api = TestWorkspace()..phase = 'planning';
      await mount(
        tester,
        api,
        enabled: mode != 'off',
        reduced: mode == 'reduced',
      );
      if (mode == 'error' || mode == 'empty') {
        expect(orbit, findsOneWidget);
        api.phase = mode;
        await tester.pump(const Duration(milliseconds: 650));
        await tester.pump();
      }
      expect(orbit, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
