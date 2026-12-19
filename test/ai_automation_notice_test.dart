import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/ui/ai_automation_notice.dart';
import 'package:plana_app/features/generate/loop_controller.dart';
import 'package:plana_app/features/generate/widgets/loop_sheet.dart';
import 'package:plana_app/l10n/l10n.dart';

class _RunningLoop extends LoopNotifier {
  @override
  LoopStatus build() => const LoopStatus(active: true, batch: 1, total: 4);

  void finish() => state = const LoopStatus();
}

void main() {
  late AppStores stores;
  final confirm = find.byKey(const ValueKey('automation-consent'));

  setUp(() => stores = AppStores.ephemeral());
  tearDown(() => stores.flushNow());

  Future<void> mount(
    WidgetTester t, {
    bool running = false,
    Locale locale = const Locale('zh'),
  }) async {
    await t.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          if (running) loopStatusProvider.overrideWith(_RunningLoop.new),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          locale: locale,
          supportedLocales: kSupportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showLoopSheet(ctx),
                child: const Text('loop'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(confirm, findsNothing);
  }

  testWidgets('only one action proceeds, after ten foreground seconds', (
    t,
  ) async {
    await mount(t);
    final ctx = t.element(find.text('loop'));
    final first = confirmAiAutomation(ctx);
    final duplicate = confirmAiAutomation(ctx);
    await t.pump();
    expect(await duplicate, isFalse);
    expect(confirm, findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump(const Duration(seconds: 20));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(milliseconds: 5999));
    expect(t.widget<FilledButton>(confirm).onPressed, isNull);
    await t.pump(const Duration(milliseconds: 1));
    expect(t.widget<FilledButton>(confirm).onPressed, isNotNull);
    await t.tap(confirm);
    await t.pumpAndSettle();
    expect(await first, isTrue);
    expect(stores.prefs.get(automationNoticeKey), automationNoticeVersion);
    // A new provider scope still reads the shared local acknowledgement.
    await mount(t);
    expect(await confirmAiAutomation(t.element(find.text('loop'))), isTrue);
    await t.pumpAndSettle();
    expect(confirm, findsNothing);
  });

  testWidgets(
    'loop setup asks first, stopping a running loop stays available',
    (t) async {
      await mount(t);
      await t.tap(find.text('loop'));
      await t.pumpAndSettle();
      expect(confirm, findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await t.tap(find.text('暂不使用'));
      await t.pumpAndSettle();
      expect(stores.prefs.get(automationNoticeKey), isNull);
      expect(find.byType(BottomSheet), findsNothing);
      await mount(t, running: true);
      await t.tap(find.text('loop'));
      await t.pumpAndSettle();
      expect(confirm, findsNothing);
      await t.tap(find.text('停止(本张跑完后)'));
      await t.pumpAndSettle();
      final container = ProviderScope.containerOf(
        t.element(find.text('loop')),
        listen: false,
      );
      expect(container.read(loopStatusProvider).stopping, isTrue);
      (container.read(loopStatusProvider.notifier) as _RunningLoop).finish();
      await t.pumpAndSettle();
      await t.tap(find.textContaining('开始循环'));
      await t.pumpAndSettle();
      expect(confirm, findsOneWidget);
      await t.tap(find.text('暂不使用'));
      await t.pumpAndSettle();
      expect(container.read(loopStatusProvider).active, isFalse);
    },
  );

  testWidgets('an earlier version still needs fresh acknowledgement', (
    t,
  ) async {
    await t.runAsync(
      () => stores.prefs.write(key: automationNoticeKey, value: 'old'),
    );
    await mount(t);
    await t.tap(find.text('loop'));
    await t.pumpAndSettle();
    expect(confirm, findsOneWidget);
    await t.tapAt(const Offset(2, 2));
    await t.pumpAndSettle();
    expect(stores.prefs.get(automationNoticeKey), 'old');
    expect(find.byType(BottomSheet), findsNothing);
  });

  for (final locale in kSupportedLocales) {
    testWidgets(
      'notice is scrollable and cancellable in a narrow window ($locale)',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(345, 510);
        addTearDown(t.view.reset);
        await mount(t, locale: locale);
        await t.tap(find.text('loop'));
        await t.pumpAndSettle();
        final l = lookupAppLocalizations(locale);
        expect(find.text(l.automationNoticeTitle), findsOneWidget);
        expect(find.text(l.automationImageRules), findsOneWidget);
        expect(find.text(l.automationTerms), findsOneWidget);
        expect(
          t.widget<AlertDialog>(find.byType(AlertDialog)).scrollable,
          isTrue,
        );
        await t.tap(find.text(l.automationDecline));
        await t.pumpAndSettle();
        expect(stores.prefs.get(automationNoticeKey), isNull);
        expect(t.takeException(), isNull);
      },
    );
  }
}
