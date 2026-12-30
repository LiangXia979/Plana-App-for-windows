import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/assistant/subscription/codex_quota.dart';
import 'package:plana_app/features/assistant/subscription/plan_accounts.dart';
import 'package:plana_app/features/assistant/subscription/plan_oauth.dart';
import 'package:plana_app/features/assistant/subscription/plan_quota_monitor.dart';
import 'package:plana_app/features/assistant/widgets/plan_accounts_dialog.dart';
import 'package:plana_app/l10n/app_localizations.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopFonts);
  const email = 'artist@example.test';
  const account = {
    'email': email,
    'workspaceName': 'Studio',
    'planType': 'business',
  };
  final full = {
    'windowDurationMins': 10080,
    'usedPercent': 0,
    'resetsAt': 1800000000,
  };
  final used = {
    'windowDurationMins': 300,
    'usedPercent': 100,
    'resetsAt': 1799999900,
  };

  test(
    'uses the Codex bucket and actual durations even when the windows swap order',
    () {
      final quota = CodexQuota.fromReplies(account, {
        'accountId': 'workspace-A',
        'rateLimits': {'limitId': 'spark', 'primary': used},
        'rateLimitsByLimitId': {
          'spark': {'primary': used},
          'codex': {'primary': full, 'secondary': used},
        },
      });
      expect(quota.fiveHour!.remaining, 0);
      expect(quota.weekly!.remaining, 100);
      expect(quota.weekly!.resetsAt!.millisecondsSinceEpoch, 1800000000000);
      expect(quota.matchesEmail('ARTIST@example.test'), isTrue);
      final partial = CodexQuota.fromReplies(account, {
        'accountId': 'workspace-A',
        'rateLimits': {
          'primary': {'usedPercent': 24.5, 'windowDurationMins': 300},
          'secondary': {'usedPercent': 50, 'windowDurationMins': 15},
        },
      });
      expect(partial.weekly, isNull);
      expect(partial.fiveHour!.remaining, 75.5);
      expect(partial.fiveHour!.resetsAt, isNull);
      expect(
        () => CodexQuota.fromReplies(account, {
          'rateLimits': {'primary': full},
        }),
        throwsA(CodexQuotaIssue.unverified),
      );
      expect(
        () => CodexQuota.fromReplies(account, {
          'accountId': 'a',
          'rateLimitsByLimitId': {
            'spark': {'primary': full},
          },
        }),
        throwsA(CodexQuotaIssue.unavailable),
      );
    },
  );

  test(
    'a cached window belongs to its verified account and preserves a zero balance',
    () {
      const binding = (
        profileId: 'reg-A',
        workspaceId: 'workspace-A',
        email: email,
      );
      final expires = DateTime.utc(2027, 1, 2);
      final data = CodexQuota(
        accountId: binding.workspaceId,
        email: email,
        workspace: '',
        plan: '',
        weekly: CodexQuotaWindow(0, expires),
      ).toCache();
      final saved = CodexQuota.fromCache(
        jsonDecode(jsonEncode(data)),
        binding,
      )!;
      expect(saved.weekly!.remaining, 0);
      expect(saved.weekly!.resetsAt, expires);
      expect(saved.fiveHour, isNull);
      expect(
        CodexQuota.fromCache({...data, 'accountId': 'workspace-B'}, binding),
        isNull,
      );
      expect(
        CodexQuota.fromCache({...data, 'email': 'other@example.test'}, binding),
        isNull,
      );
      expect(
        CodexQuota.fromCache({
          ...data,
          'weekly': {'remaining': -2},
        }, binding),
        isNull,
      );
      expect(CodexQuota.fromCache(data, null), isNull);
    },
  );

  testWidgets(
    'the two layouts share verified local figures and one background refresh schedule',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final temp = Directory.systemTemp.createTempSync('plana-usage-account-');
      addTearDown(() => temp.deleteSync(recursive: true));
      Map<String, Object> profile(String id) => {
        'email': email,
        'label': id,
        'subject': 'user',
        'selected': <String>[],
        'grant': {'test': true},
      };
      FlutterSecureStorage.setMockInitialValues({
        'chatgpt_plan_profiles_v1': jsonEncode({
          'active': 'team',
          'profiles': {
            'team': {
              ...profile('Team'),
              'localWorkspaceType': 'team',
              'localPlanTier': 'Business',
            },
            'personal': profile('Personal'),
          },
        }),
      });
      final store = PlanStore(
        const FlutterSecureStorage(),
        PlanOAuth(
          MockClient(
            (_) async => throw StateError(
              'No inference or OAuth network request is expected',
            ),
          ),
        ),
        directory: () async => temp,
      );
      final now = DateTime.now();
      CodexQuota snapshot(
        String id, {
        bool overdue = false,
        double weeklyLeft = 72,
      }) => CodexQuota(
        accountId: id,
        email: email,
        workspace: 'Studio',
        plan: 'business',
        weekly: CodexQuotaWindow(
          weeklyLeft,
          now.add(const Duration(days: 2, hours: 4)),
        ),
        fiveHour: CodexQuotaWindow(
          18,
          overdue
              ? now.subtract(const Duration(minutes: 2))
              : now.add(const Duration(minutes: 45)),
        ),
      );
      var current = snapshot('workspace-A');
      var reads = 0;
      Completer<CodexQuota>? waiting;
      ProviderContainer session() => ProviderContainer(
        overrides: [
          planStoreProvider.overrideWithValue(store),
          codexQuotaReaderProvider.overrideWithValue(() async {
            reads++;
            return waiting != null ? await waiting.future : current;
          }),
        ],
      );
      var c = session();
      final capture = GlobalKey();
      final theme = AppTheme.light(const Color(0xFFAC476E));
      Future<void> mount({
        bool embedded = true,
        String lang = 'zh',
        double scale = 1,
      }) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              locale: Locale(lang),
              theme: theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
              ),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: embedded
                    ? SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1020),
                          child: RepaintBoundary(
                            key: capture,
                            child: const PlanAccountsPanel(embedded: true),
                          ),
                        ),
                      )
                    : RepaintBoundary(
                        key: capture,
                        child: const Center(child: PlanAccountsPanel()),
                      ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Finder row(String id) => find.byKey(ValueKey('plan-account-$id'));
      Finder weekly() => find.text('72%');
      Finder refresh() => find.byKey(const ValueKey('refresh-codex-quota'));
      Finder bar(double value) => find.byWidgetPredicate(
        (w) => w is LinearProgressIndicator && w.value == value,
      );
      await mount();
      final toggle = find.byKey(const ValueKey('plan-enabled'));
      final accountRowY = tester.getTopLeft(row('team')).dy;
      for (final enabled in [false, true]) {
        await tester.tap(toggle);
        await tester.pump();
        expect(tester.widget<Switch>(toggle).value, enabled);
        expect(tester.widget<Switch>(toggle).onChanged, isNotNull);
        expect(tester.getTopLeft(row('team')).dy, accountRowY);
        expect(
          find.byWidgetPredicate(
            (w) => w is LinearProgressIndicator && w.value == null,
          ),
          findsNothing,
        );
        await pumpUntil(
          tester,
          () => c.read(planAccountsProvider).value?.enabled == enabled,
        );
        await tester.pumpAndSettle();
      }
      expect(reads, 0);
      final link = find.byKey(const ValueKey('link-codex-quota'));
      expect(find.descendant(of: row('team'), matching: link), findsOneWidget);
      expect(
        find.descendant(of: row('personal'), matching: link),
        findsNothing,
      );
      await tester.tap(link);
      await pumpUntil(
        tester,
        () => find.text('workspace-A').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('workspace-A'), findsOneWidget);
      await tester.tap(find.text('确认'));
      await pumpUntil(tester, () => weekly().evaluate().isNotEmpty);
      expect(
        find.descendant(of: row('team'), matching: weekly()),
        findsOneWidget,
      );
      expect(find.textContaining('45 分钟后重置'), findsOneWidget);
      expect(reads, 1);
      final fiveHour = find.text('5 小时额度');
      final week = find.text('周额度');
      expect(tester.getSize(bar(.18)).width, 80);
      expect(
        tester.getCenter(fiveHour).dy,
        closeTo(tester.getCenter(week).dy, 1),
      );
      expect(
        tester.getTopRight(bar(.18)).dx,
        lessThan(tester.getTopLeft(week).dx),
      );
      expect(
        tester.widget<LinearProgressIndicator>(bar(.18)).color,
        theme.colorScheme.error,
      );
      expect(
        tester.widget<LinearProgressIndicator>(bar(.72)).color,
        theme.colorScheme.primary,
      );
      await captureDesktop(tester, capture, 'quota-management');
      expect(
        tester.getTopLeft(refresh()).dx,
        greaterThan(tester.getTopRight(bar(.72)).dx),
      );
      expect(
        tester.getTopLeft(week).dy,
        greaterThan(
          tester.getBottomLeft(find.text('本机标注 · 团队工作区 · Business')).dy,
        ),
      );
      tester.view.physicalSize = const Size(450, 760);
      await tester.pumpAndSettle();
      expect(weekly().hitTestable(), findsOneWidget);
      expect(find.textContaining('45 分钟后重置').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      final bound = (await store.accounts()).active!;
      expect(bound.codexWorkspaceId, 'workspace-A');
      expect(bound.cachedQuota!.weekly!.remaining, 72);
      expect(
        await tester.runAsync(
          () => store.saveCodexQuota(
            bound.quotaBinding!,
            snapshot('workspace-B'),
            checkedAt: DateTime.now(),
            link: true,
          ),
        ),
        isFalse,
      );
      expect(
        await tester.runAsync(
          () => store.saveCodexQuota(
            (profileId: 'personal', email: email, workspaceId: 'workspace-A'),
            current,
            checkedAt: DateTime.now(),
            link: true,
          ),
        ),
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
      tester.view.physicalSize = const Size(1440, 900);
      await mount(embedded: false);
      expect(reads, 1);
      expect(find.text('当前套餐余量'), findsOneWidget);
      expect(
        tester.getTopLeft(week).dy,
        greaterThan(tester.getBottomLeft(fiveHour).dy),
      );
      expect(
        tester.getTopLeft(bar(.18)).dx,
        closeTo(tester.getTopLeft(bar(.72)).dx, 1),
      );
      expect(
        tester.getTopRight(bar(.18)).dx,
        closeTo(tester.getTopRight(bar(.72)).dx, 1),
      );
      expect(weekly(), findsOneWidget);
      await captureDesktop(tester, capture, 'quota-quick-switch');
      tester.view.physicalSize = const Size(450, 850);
      for (final lang in ['en', 'ja']) {
        await mount(embedded: false, lang: lang, scale: 1.35);
        expect(bar(.18).hitTestable(), findsOneWidget);
        expect(tester.getSize(bar(.72)).width, greaterThan(16));
        expect(tester.takeException(), isNull);
      }
      tester.view.physicalSize = const Size(1440, 900);
      // Closing both panels leaves the single scheduled refresh running.
      waiting = Completer<CodexQuota>();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
      expect(reads, 2);
      await mount();
      expect(weekly(), findsOneWidget);
      expect(reads, 2);
      waiting.complete(current);
      waiting = null;
      await pumpUntil(
        tester,
        () => tester.widget<OutlinedButton>(refresh()).onPressed != null,
      );
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      // A new app session paints disk data while its first read is still pending.
      c = session();
      waiting = Completer<CodexQuota>();
      await mount(embedded: false);
      expect(reads, 3);
      expect(weekly(), findsOneWidget);
      waiting.completeError(CodexQuotaIssue.unavailable);
      waiting = null;
      await pumpUntil(
        tester,
        () => find.textContaining('暂时无法读取').evaluate().isNotEmpty,
      );
      expect(weekly(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await mount();
      expect(reads, 3);
      current = snapshot('workspace-B');
      await tester.tap(refresh());
      await pumpUntil(
        tester,
        () => find.textContaining('工作区不匹配').evaluate().isNotEmpty,
      );
      expect(weekly(), findsNothing);
      expect((await store.accounts()).active!.cachedQuota, isNull);
      current = snapshot('workspace-A', overdue: true, weeklyLeft: 38);
      await tester.tap(refresh());
      await pumpUntil(tester, () => bar(.38).evaluate().isNotEmpty);
      expect(
        tester.widget<LinearProgressIndicator>(bar(.38)).color,
        Colors.orange.shade900,
      );
      expect(find.text('18%'), findsNothing);
      expect(bar(.18), findsNothing);
      expect(find.text('等待额度更新'), findsOneWidget);
      waiting = Completer<CodexQuota>();
      await tester.tap(refresh());
      await tester.pump();
      await tester.tap(
        find.descendant(of: row('team'), matching: find.byTooltip('编辑工作区')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消额度关联'));
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await pumpUntil(tester, () => link.evaluate().isNotEmpty);
      waiting.complete(snapshot('workspace-A'));
      waiting = null;
      await tester.pumpAndSettle();
      expect(weekly(), findsNothing);
      expect(bar(.38), findsNothing);
      final unlinked = (await store.accounts()).active!;
      expect(unlinked.codexWorkspaceId, isNull);
      expect(unlinked.cachedQuota, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    },
  );
}
