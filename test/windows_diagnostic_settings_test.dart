import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/net/network_proxy.dart';
import 'package:plana_app/core/platform/desktop_directory.dart';
import 'package:plana_app/core/platform/diagnostic_environment.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/platform/windows_diagnostics.dart';
import 'package:plana_app/core/util/log.dart';
import 'package:plana_app/core/util/runtime_diagnostics.dart';
import 'package:plana_app/core/ui/setting_row.dart';
import 'package:plana_app/features/profile/widgets/diagnostic_settings.dart';
import 'package:plana_app/features/shell/shell_state.dart';
import 'support/pump_until.dart';

class _ReportPicker extends FilePicker {
  _ReportPicker(this.root);
  final Directory root;
  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async => '${root.path}/$fileName';
}

class _Folder extends DesktopDirectoryLauncher {
  String? opened;
  @override
  Future<void> open(
    Directory directory, {
    required bool Function() isCurrent,
  }) async {
    if (isCurrent()) opened = directory.path;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = MethodChannel('plana/diagnostics');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late Directory logs;
  late WindowsDiagnostics service;
  late bool nativeEnabled;
  late bool dumpEnabled;
  late bool denyWrite;
  late bool recentEnabled;
  String? currentId;
  List<String> ended = [];

  setUp(() {
    root = Directory.systemTemp.createTempSync('plana-diagnostic-settings-');
    FilePicker.platform = _ReportPicker(root);
    logs = Directory('${root.path}/logs');
    service = WindowsDiagnostics();
    nativeEnabled = false;
    dumpEnabled = false;
    denyWrite = false;
    recentEnabled = false;
    ended = [];
    currentId = null;
    messenger.setMockMethodCallHandler(native, (call) async {
      switch (call.method) {
        case 'previousSession':
          return ended.firstOrNull ?? '';
        case 'previousSessions':
          return ended;
        case 'status':
          return {
            'enabled': nativeEnabled,
            'dumpEnabled': dumpEnabled,
            'directory': logs.path,
            'session': currentId,
            'recentEnabled': recentEnabled,
          };
        case 'setDumpEnabled':
          dumpEnabled = call.arguments as bool;
          return null;
        case 'setRecentEnabled':
          recentEnabled = call.arguments as bool;
          return null;
        case 'setEnabled':
          if (denyWrite) {
            throw PlatformException(code: 'preference-write-failed');
          }
          nativeEnabled = call.arguments as bool;
          return null;
        case 'displayAdapters':
          return ['QA Graphics'];
        default:
          throw MissingPluginException();
      }
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(native, null);
    RuntimeDiagnostics.current?.dispose();
    service.dispose();
    root.deleteSync(recursive: true);
  });

  test(
    'dump consent persists independently from detailed text logging',
    () async {
      await service.initialize();
      await service.setDumpEnabled(true);
      expect(service.enabled, isFalse);
      final next = WindowsDiagnostics();
      addTearDown(next.dispose);
      await next.initialize();
      expect(next.dumpEnabled, isTrue);
      await next.setEnabled(true);
      await next.setDumpEnabled(false);
      expect(next.enabled, isTrue);
    },
  );

  test(
    'opt-in records safe events immediately and both settings survive restart',
    () async {
      await service.initialize();
      expect(service.enabled, isFalse);
      expect(logs.existsSync(), isFalse);
      await service.setEnabled(true);
      final log = RuntimeDiagnostics.current!;
      final tabs = ProviderContainer();
      addTearDown(tabs.dispose);
      tabs.read(shellIndexProvider.notifier).select(kTabGallery);
      expect(
        log.file.readAsStringSync(),
        contains('"event":"tab-selected","detail":"gallery"'),
      );
      logi('private-prompt-canary', diagnosticEvent: 'bot-task-failed');
      log.error(
        'test-failure',
        StateError('private-cookie-canary'),
        StackTrace.fromString(
          '#0 method (package:plana_app/example.dart:11:2)\nC:/private-user-name/path',
        ),
      );
      expect(log.file.readAsStringSync(), contains('bot-task-failed'));
      expect(log.file.readAsStringSync(), contains('example.dart:11:2'));
      expect(log.file.readAsStringSync(), isNot(contains('private-')));
      log.dispose();
      final next = WindowsDiagnostics();
      addTearDown(next.dispose);
      await next.initialize();
      expect(next.enabled, isTrue);
      final last = RuntimeDiagnostics.current!.file;
      await next.setEnabled(false);
      final end = last.readAsStringSync();
      logi('after switch', diagnosticEvent: 'event-after-switch');
      expect(last.readAsStringSync(), end);
      expect(RuntimeDiagnostics.current, isNull);
      await service.initialize();
      expect(service.enabled, isFalse);
    },
  );

  test(
    'the running app saves safe local configuration changes and stops snapshots when brief recording is disabled',
    () async {
      currentId = '134371441230000000-417';
      recentEnabled = true;
      FlutterSecureStorage.setMockInitialValues({
        'auth_mode': 'bot',
        'bot_session':
            '{"sessionId":"private-cookie","botUserId":"private-account"}',
        'assistant_endpoints':
            '[{"id":"private-name","apiKey":"private-key","baseUrl":"https://private-url.test"}]',
      });
      final dir = Directory('${root.path}/recent-sessions')..createSync();
      final env = File('${dir.path}/$currentId.environment');
      final stores = AppStores.ephemeral();
      final c = ProviderContainer(
        overrides: [
          windowsDiagnosticsProvider.overrideWithValue(service),
          appStoresProvider.overrideWithValue(stores),
          networkProxyRuntimeProvider.overrideWithValue(
            NetworkProxyOverrides(const NetworkProxySettings()),
          ),
        ],
      );
      addTearDown(c.dispose);
      await service.initialize();
      c.listen(recordDiagnosticEnvironmentProvider, (_, _) {});
      Future<void> settle() async {
        await c.read(diagnosticEnvironmentProvider.future);
        await c.pump();
      }

      await settle();
      expect(jsonDecode(env.readAsStringSync())['proxyEnabled'], false);
      expect(jsonDecode(env.readAsStringSync())['displayAdapters'], [
        'QA Graphics',
      ]);
      await c.read(networkProxyProvider.notifier).setEnabled(true);
      await settle();
      expect(jsonDecode(env.readAsStringSync())['proxyEnabled'], true);
      expect(jsonDecode(env.readAsStringSync())['enabledAiEndpoints'], 1);
      expect(env.readAsStringSync(), isNot(contains('private-')));
      await service.setRecentEnabled(false);
      await c.pump();
      final last = env.readAsStringSync();
      await c.read(networkProxyProvider.notifier).setEnabled(false);
      await settle();
      expect(env.readAsStringSync(), last);
    },
  );

  test('failed preference write leaves the Dart writer off', () async {
    denyWrite = true;
    await expectLater(
      service.setEnabled(true),
      throwsA(isA<PlatformException>()),
    );
    expect(service.enabled, isFalse);
    expect(service.busy, isFalse);
    expect(RuntimeDiagnostics.current, isNull);
    expect(logs.existsSync(), isFalse);
  });

  test('unwritable text directory rolls back the runner preference', () async {
    File(logs.path).writeAsStringSync('occupied');
    await expectLater(
      service.setEnabled(true),
      throwsA(isA<FileSystemException>()),
    );
    expect(nativeEnabled, isFalse);
    expect(service.enabled, isFalse);
    expect(RuntimeDiagnostics.current, isNull);
  });

  testWidgets(
    'one entry distinguishes the live process, incomplete and clean previous sessions',
    (tester) async {
      await service.initialize();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [windowsDiagnosticsProvider.overrideWithValue(service)],
          child: const MaterialApp(home: Scaffold(body: DiagnosticSettings())),
        ),
      );
      await tester.tap(find.text('导出诊断报告'));
      await tester.pumpAndSettle();
      expect(find.textContaining('暂时没有可导出的会话'), findsOneWidget);
      currentId = '134371441250000000-419';
      ended = [currentId!, '134371441230000000-417', '134371441240000000-418'];
      final sessions = Directory('${root.path}/recent-sessions')..createSync();
      File(
        '${sessions.path}/${ended.last}.end',
      ).writeAsStringSync('normal-exit');
      await tester.tap(find.text('导出诊断报告'));
      await tester.pumpAndSettle();
      expect(find.text('本次运行'), findsOneWidget);
      expect(find.text('上次未完整退出'), findsOneWidget);
      expect(find.text('已结束的会话'), findsOneWidget);
      expect(find.textContaining('PID 419'), findsOneWidget);
      expect(find.textContaining('PID 417'), findsOneWidget);
      expect(find.textContaining('PID 418'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
    },
  );

  testWidgets(
    'choosing the current run in About writes an environment-only ZIP on a fresh opted-out launch',
    (tester) async {
      currentId = '134371441250000000-419';
      FlutterSecureStorage.setMockInitialValues({
        'assistant_endpoints':
            '[{"id":"private-name","apiKey":"private-key","baseUrl":"https://private-url.test"}]',
      });
      await service.initialize();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            windowsDiagnosticsProvider.overrideWithValue(service),
            networkProxyRuntimeProvider.overrideWithValue(
              NetworkProxyOverrides(const NetworkProxySettings()),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: DiagnosticSettings())),
        ),
      );
      await tester.tap(find.text('导出诊断报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本次运行'));
      final target = File('${root.path}/Plana-report-$currentId.zip');
      await pumpUntil(
        tester,
        target.existsSync,
        reason: 'The selected live report is saved through the About screen',
      );
      final zip = ZipDecoder().decodeBytes(
        target.readAsBytesSync(),
        verify: true,
      );
      final env = utf8.decode(zip.findFile('environment.json')!.content);
      expect(jsonDecode(env)['enabledAiEndpoints'], 1);
      expect(jsonDecode(env)['briefHistory'], false);
      expect(env, isNot(contains('private-')));
      expect(zip.findFile('private/process.dmp'), isNull);
      expect(
        jsonDecode(utf8.decode(zip.findFile('report.json')!.content))['exit'],
        'running',
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'About controls open the profile folder and copy only service status',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'auth_mode': 'bot',
        'bot_session':
            '{"sessionId":"private-cookie-canary","botUserId":"private-user-canary"}',
        'assistant_endpoints':
            '[{"id":"a","apiKey":"private-key-canary","baseUrl":"https://private-address.test"},{"id":"b","enabled":false}]',
      });
      String? clipboard;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final launcher = _Folder();
      await service.initialize();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            windowsDiagnosticsProvider.overrideWithValue(service),
            desktopDirectoryLauncherProvider.overrideWithValue(launcher),
            networkProxyRuntimeProvider.overrideWithValue(
              NetworkProxyOverrides(const NetworkProxySettings()),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: DiagnosticSettings())),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pump();
      expect(launcher.opened, logs.path);
      expect(service.enabled, isFalse);
      final fileSwitch = find.descendant(
        of: find.widgetWithText(SettingRow, '写入日志文件'),
        matching: find.byType(Switch),
      );
      await tester.tap(fileSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(fileSwitch).value, isTrue);
      await tester.tap(find.text('复制'));
      await tester.pump();
      expect(clipboard, contains('显卡 = QA Graphics'));
      expect(clipboard, contains('账号接入方式 = Bot'));
      expect(clipboard, contains('Bot 本地授权 = 已配置'));
      expect(clipboard, contains('已启用的 AI 接口数量 = 1'));
      expect(clipboard, contains('写入日志文件 = 开'));
      expect(clipboard, isNot(contains('private-')));
      await tester.tap(fileSwitch);
      await tester.pumpAndSettle();
      expect(RuntimeDiagnostics.current, isNull);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    },
  );
}
