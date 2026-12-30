import 'l10n/l10n.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/app_info.dart';
import 'core/auth/auth_mode.dart';
import 'core/auth/extended_access.dart';
import 'core/net/network_proxy.dart';
import 'core/platform/desktop.dart';
import 'core/platform/windows_diagnostics.dart';
import 'core/platform/diagnostic_environment.dart';
import 'core/platform/session_history.dart';
import 'core/platform/telemetry.dart';
import 'core/platform/windows_semantics.dart';
import 'core/store/app_stores.dart';
import 'core/store/gen_settings.dart';
import 'core/store/storage_lifecycle.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/app_text_scale.dart';
import 'core/theme/theme_settings.dart';
import 'core/ui/input_focus_guard.dart';
import 'core/ui/image_drop.dart';
import 'core/ui/desktop_text_selection.dart';
import 'features/import/desktop_image_drop.dart';
import 'features/assistant/subscription/agy_quota_monitor.dart';
import 'features/onboarding/welcome_page.dart';
import 'features/shell/app_shell.dart';
import 'features/gallery/temporary_gallery_actions.dart';
import 'features/generate/generation_controller.dart' show generationProvider;
import 'core/util/haptics.dart';
import 'core/util/runtime_diagnostics.dart';
import 'features/editor/data/local_tag_db.dart';
import 'features/editor/studio_window.dart';

Future<void> main() async {
  final startup = Stopwatch()..start();
  if (Platform.isWindows) {
    PlanaWindowsBinding();
    SessionHistory.installErrorHandlers();
    await windowsDiagnostics.initialize();
  } else {
    WidgetsFlutterBinding.ensureInitialized();
    RuntimeDiagnostics.initialize();
  }
  try {
    await _startApplication(startup);
  } catch (error, stack) {
    SessionHistory.current?.error('startup-error', error, stack);
    RuntimeDiagnostics.current?.error('startup-error', error, stack);
    rethrow;
  }
}

Future<void> _startApplication(Stopwatch startup) async {
  // 离线词库索引与存档并行读:它不压缩存、引擎直接 mmap,几毫秒就好。装好后
  // 注音 / 热度反查从第一帧起就是同步可用的,不再有开机「灌注」这一步。
  final tagDb = LocalTagDb();
  final tagDbReady = tagDb.install();
  // 启动装载持久化状态(工作台存档 + 图库索引 + 设置;失败按首启空档降级)。
  // 外观预读(首帧不闪色)现在直接取内存态 —— 设置已随 AppStores 一次读全,
  // 不再需要第二笔 I/O,也不必再解一次 Keystore。
  RuntimeDiagnostics.current?.event('boot-stores');
  SessionHistory.current?.milestone('boot-stores');
  final stores = await AppStores.open();
  final networkSettings = NetworkProxySettings.decode(
    stores.prefs.get(kNetworkProxyKey),
  );
  final networkProxy = NetworkProxyOverrides(
    networkSettings.enabled && networkSettings.automatic
        ? networkSettings.withSystem(await readSystemProxy())
        : networkSettings,
  );
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    HttpOverrides.global = networkProxy;
  }
  RuntimeDiagnostics.current?.event('boot-stores-ready');
  SessionHistory.current?.milestone('boot-stores-ready');
  await tagDbReady;
  final themeInit = loadThemeSettings(stores.prefs);
  final extendedAccess =
      !Platform.isWindows || await loadWindowsExtendedAccess(stores.prefs);
  runApp(
    ProviderScope(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        initialExtendedAccessProvider.overrideWithValue(extendedAccess),
        networkProxyRuntimeProvider.overrideWithValue(networkProxy),
        themeInitProvider.overrideWithValue(themeInit),
        localTagDbProvider.overrideWithValue(tagDb),
      ],
      child: const PlanaApp(),
    ),
  );
  if (Platform.isWindows) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startTelemetry(startup.elapsed));
    });
  }
  // 注册即挂到 binding 观察者列表(强引用,不会被 GC):
  // 退后台/失焦即刻冲刷防抖存档，桌面正常退出还会等待所有存储写入完成。
  createStorageLifecycleListener(
    stores,
    beforeExit: () async {
      final context = _rootNavigator.currentState?.overlay?.context;
      if (!Platform.isWindows || context == null) return true;
      return closeTemporaryGallery(context);
    },
  );
  RuntimeDiagnostics.current?.event('app-started');
  stores.postBootMaintenance(); // 选图器缓存清扫 + blob GC(延迟后台跑)
}

/// 弹层关掉后不把键盘顶出来(见 [InputFocusGuard])。放在外面:换主题时 MaterialApp
/// 会重建,观察者得是同一个。
final _inputFocusGuard = InputFocusGuard();
final _rootNavigator = GlobalKey<NavigatorState>();

Future<void> _startTelemetry(Duration startup) async {
  try {
    final profile = (await windowsDiagnostics.logDirectory()).parent;
    await windowsTelemetry.initialize(
      profile,
      startup: startup,
      busy: () {
        final context = _rootNavigator.currentContext;
        if (context == null) return true;
        final container = ProviderScope.containerOf(context, listen: false);
        return container.exists(generationProvider) &&
            container.read(generationProvider).busy;
      },
    );
  } catch (_) {
    // Missing native profile or shutting down: stay off.
  }
}

class PlanaApp extends ConsumerWidget {
  const PlanaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ts = ref.watch(themeSettingsProvider);
    if (Platform.isWindows) ref.watch(recordDiagnosticEnvironmentProvider);
    if (Platform.isWindows) ref.watch(systemProxyLifecycleProvider);
    if (Platform.isWindows) ref.watch(agyQuotaMonitorProvider.notifier);
    final desktop = ref.watch(desktopModeProvider);
    ThemeData adapt(ThemeData theme) => !desktop
        ? theme
        : theme.copyWith(
            textTheme: theme.textTheme.apply(
              fontFamily: 'Microsoft YaHei',
              fontFamilyFallback: const ['Segoe UI'],
            ),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            bottomSheetTheme: theme.bottomSheetTheme.copyWith(
              constraints: const BoxConstraints(maxWidth: 720),
            ),
            dialogTheme: theme.dialogTheme.copyWith(
              constraints: const BoxConstraints(maxWidth: 760),
            ),
          );
    // 桌面关闭触感调用;移动端将触感设置同步到全局出口。
    Haptics.enabled = !desktop && ts.haptics;
    return MaterialApp(
      navigatorKey: _rootNavigator,
      title: kAppName,
      debugShowCheckedModeBanner: false,
      theme: adapt(switch (ts.floatAccent) {
        final accent? => AppTheme.float(Brightness.light, accent),
        null => AppTheme.light(ts.seed.color),
      }),
      darkTheme: adapt(switch (ts.floatAccent) {
        final accent? => AppTheme.float(Brightness.dark, accent),
        null => AppTheme.dark(ts.seed.color),
      }),
      themeMode: ts.mode,
      locale: ts.locale,
      supportedLocales: kSupportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      navigatorObservers: [_inputFocusGuard],
      builder: (context, child) {
        syncL10nNow(context);
        return desktop
            ? StudioWindowHost(
                child: AppTextScale(
                  factor: ts.textScale,
                  child: DesktopTextSelection(
                    child: DesktopImageDropHost(child: child!),
                  ),
                ),
              )
            : child!;
      },
      home: const _AuthGate(),
    );
  }
}

/// 启动 gate:欢迎流程没走完(没过通知那步)或没选接入方式 → 欢迎页;
/// 否则主界面。首帧 loading 时垫占位,避免闪主界面。
class _AuthGate extends ConsumerWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(desktopModeProvider)) {
      return const DesktopImportRegion(
        acceptInternal: false,
        pasteFallback: true,
        child: AppShell(),
      );
    }
    final mode = ref.watch(authModeProvider);
    final gs = ref.watch(genSettingsProvider);
    if (mode.isLoading || gs.isLoading) return const _SplashHold();
    // 读失败一律按首启处理:宁可多走一次欢迎,也不让人卡在空界面
    final primed = gs.value?.notifyPrimed ?? false;
    if (!primed || mode.value == null) return const WelcomePage();
    return const AppShell();
  }
}

class _SplashHold extends StatelessWidget {
  const _SplashHold();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Icon(
          Icons.auto_awesome,
          size: 40,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}
