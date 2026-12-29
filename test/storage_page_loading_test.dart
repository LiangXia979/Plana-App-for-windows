import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/storage_settings.dart';
import 'package:plana_app/core/store/storage_stats.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/profile/storage_page.dart';
import 'package:plana_app/features/stats/stats_widgets.dart' show SkeletonText;
import 'package:plana_app/l10n/l10n.dart';

import 'support/desktop_capture.dart';

class _DelayedSettings extends StorageSettingsNotifier {
  final started = Completer<void>();
  final finish = Completer<void>();

  @override
  Future<void> patch(StorageSettings Function(StorageSettings) change) async {
    state = AsyncData(change(state.requireValue));
    started.complete();
    await finish.future;
  }
}

void main() {
  setUpAll(loadDesktopCaptureFonts);
  final capture = GlobalKey();
  const report = StorageReport(
    totalBytes: 123456789,
    otherBytes: 8436757,
    categories: [
      StorageCategory(key: 'temp', bytes: 4096),
      StorageCategory(key: 'outputs', bytes: 95000000),
      StorageCategory(key: 'diagnostics', bytes: 15936, cleanableBytes: 1024),
      StorageCategory(key: 'gallery', bytes: 20000000),
    ],
  );
  late AppStores stores;
  setUp(() {
    lastStorageReport = null;
    stores = AppStores.ephemeral();
  });
  tearDown(() {
    stores.flushNow();
    lastStorageReport = null;
  });

  Future<void> open(
    WidgetTester tester,
    Future<StorageReport> Function() scan, {
    StorageSettingsNotifier? settings,
  }) async {
    final theme = AppTheme.light(const Color(0xFFF5A9C1));
    tester.view.physicalSize = const Size(990, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          if (settings != null)
            storageSettingsProvider.overrideWith(() => settings),
          desktopModeProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: kSupportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: theme.copyWith(
            platform: TargetPlatform.windows,
            textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
          ),
          home: RepaintBoundary(
            key: capture,
            child: StoragePage(scan: scan),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> waitForUsage(WidgetTester tester) async {
    // The history reference check reads files on the real event loop.
    await tester.pump();
    expect(find.text(fmtBytes(report.totalBytes)), findsOneWidget);
    for (
      var i = 0;
      i < 200 && find.byType(SkeletonText).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(SkeletonText), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  }

  testWidgets(
    'storage renders before scan and only enables cleanup after usage is known',
    (tester) async {
      final result = Completer<StorageReport>();
      var scans = 0;
      await open(tester, () {
        scans++;
        expect(find.text('自动清理上限'), findsOneWidget);
        return result.future;
      });
      expect(scans, 1);
      expect(find.text('存储管理'), findsOneWidget);
      expect(find.text('缓存文件'), findsOneWidget);
      expect(find.text('日志诊断'), findsOneWidget);
      expect(find.text('历史重绘原图与蒙版'), findsOneWidget);
      expect(find.textContaining('超出上限的旧作品'), findsNothing);
      expect(find.textContaining('0 条历史'), findsNothing);
      expect(find.byType(SkeletonText), findsWidgets);
      final clean = find.widgetWithText(TextButton, '清理').first;
      expect(tester.widget<TextButton>(clean).onPressed, isNull);
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      expect(scans, 1);
      final galleryPosition = tester.getTopLeft(find.text('图库作品').last);
      await captureDesktop(tester, capture, 'storage-page-loading');
      result.complete(report);
      await waitForUsage(tester);
      expect(
        tester.getTopLeft(find.text('图库作品').last).dy,
        closeTo(galleryPosition.dy, 2),
      );
      await captureDesktop(tester, capture, 'storage-page-ready');
      expect(find.text(fmtBytes(4096)), findsOneWidget);
      expect(find.byType(SkeletonText), findsNothing);
      expect(tester.widget<TextButton>(clean).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaving storage while a limit is being saved is safe', (
    tester,
  ) async {
    final pending = Completer<StorageReport>();
    final settings = _DelayedSettings();
    await open(tester, () => pending.future, settings: settings);
    await tester.tap(find.text('图库作品').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), '25');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(settings.started.isCompleted, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.finish.complete();
    pending.complete(report);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed scan leaves settings visible and refresh retries', (
    tester,
  ) async {
    var scans = 0;
    await open(tester, () async {
      if (++scans == 1) throw StateError('test scan failure');
      return report;
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('读取失败'), findsOneWidget);
    expect(find.byType(SkeletonText), findsNothing);
    expect(find.text('自动清理上限'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.refresh));
    await waitForUsage(tester);
    expect(find.textContaining('读取失败'), findsNothing);
    expect(find.text(fmtBytes(report.totalBytes)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cached size stays visible while refreshing and late completion is safe',
    (tester) async {
      lastStorageReport = report;
      final result = Completer<StorageReport>();
      await open(tester, () => result.future);
      expect(find.text(fmtBytes(report.totalBytes)), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      result.complete(report);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
