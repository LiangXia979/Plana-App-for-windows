import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plana_app/core/net/gen_abort.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/domain/agent_event.dart';
import 'package:plana_app/features/assistant/domain/turn_request.dart';
import 'package:plana_app/features/assistant/endpoints_page.dart';
import 'package:plana_app/features/assistant/image_gen/image_models.dart';
import 'package:plana_app/features/assistant/llm/llm_provider.dart';
import 'package:plana_app/features/assistant/presets/preset_rule.dart';
import 'package:plana_app/features/assistant/runtime/agent_runtime.dart';
import 'package:plana_app/features/assistant/subscription/agy_acp.dart';
import 'package:plana_app/features/assistant/subscription/agy_account.dart';
import 'package:plana_app/features/assistant/subscription/agy_runtime.dart';
import 'package:plana_app/features/assistant/subscription/plan_runtime.dart';
import 'package:plana_app/features/assistant/widgets/agy_panel.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

class _Host extends AgyHost {
  _Host(Directory dir) : super(dir, 'unused');
  String scenario = 'normal';
  File get log => File(p.join(home.path, 'received.jsonl'));
  List<Map> get records =>
      log.readAsLinesSync().map((s) => jsonDecode(s) as Map).toList();
  Iterable<Map> methods(String method) =>
      records.where((m) => m['method'] == method);
  @override
  Future<Process> start(String cwd) async {
    final config = File('.dart_tool/package_config.json');
    final packages =
        jsonDecode(await config.readAsString())['packages'] as List;
    final root = config.uri
        .resolve(packages.firstWhere((p) => p['name'] == 'flutter')['rootUri'])
        .toFilePath();
    final dart = p.join(
      p.dirname(p.dirname(p.normalize(root))),
      'bin',
      'cache',
      'dart-sdk',
      'bin',
      Platform.isWindows ? 'dart.exe' : 'dart',
    );
    return Process.start(dart, [
      p.absolute('test/fixtures/agy_stub.dart'),
      log.path,
      scenario,
    ], workingDirectory: cwd);
  }
}

class _UiClient extends AgyClient {
  int logins = 0;
  @override
  Future<AgyCatalog> catalog({bool login = false, GenAbort? abort}) async {
    if (login) logins++;
    return (
      tier: 'Free',
      models: {'steady': 'Steady', 'vision': 'Vision'},
      current: 'steady',
      legacy: false,
    );
  }

  @override
  Future<String> usage({GenAbort? abort}) async => 'Remaining 60%';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopCaptureFonts);
  late _Host host;
  late AgyClient client;
  const request = LlmRequest(
    system: 'safe',
    messages: [(role: 'user', content: 'hi', images: [])],
  );
  setUp(() async {
    host = _Host(await Directory.systemTemp.createTemp('plana-agy-test-'));
    client = AgyClient(host: () => host);
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() async {
    client.cancelAll();
    await host.home.delete(recursive: true);
  });

  if (Platform.environment['PLANA_AGY_SMOKE_BIN'] case final executable?) {
    test(
      'official CLI negotiates ACP in an isolated workspace without model turns',
      () async {
        final isolated = AgyHost(host.home, executable);
        await isolated.prepare(login: true);
        final cli = AgyClient(host: () => isolated);
        // Windows Credential Manager can supply an existing CLI identity even
        // with a new profile folder. Never log in/out or send a model request.
        try {
          final info = await cli.catalog();
          expect(info.models, isNotEmpty);
          expect(info.models, contains(info.current));
          debugPrint(
            'Official ACP catalogue verified (${info.models.length} choices).',
          );
        } on AgentFailure catch (e) {
          expect(e.message, contains('重新登录'));
          debugPrint('Official ACP requires login.');
        }
        expect(
          Directory(p.join(isolated.settings.parent.path, 'log')).existsSync(),
          true,
        );
        await isolated.checkSettings();
      },
    );
  }

  test(
    'text-only server does not receive images, even on a mixed request',
    () async {
      await host.prepare(login: true);
      host.scenario = 'text';
      const mixed = LlmRequest(
        system: 'hi',
        messages: [
          (
            role: 'user',
            content: 'text',
            images: [(mime: 'image/png', data: 'aQ==')],
          ),
        ],
      );
      await expectLater(
        client.chat('fast', mixed, onText: (_) {}),
        throwsA(isA<AgentFailure>()),
      );
      expect(host.methods('session/prompt'), isEmpty);
    },
  );

  test(
    'only recognized personal plans can send, old selections cannot silently change tiers',
    () async {
      await host.prepare(login: true);
      for (final scenario in ['team', 'unknown', 'normal']) {
        host.scenario = scenario;
        await expectLater(
          client.chat('fast', request, onText: (_) {}, expectedTier: 'Free'),
          throwsA(isA<AgentFailure>()),
        );
      }
      expect(host.methods('session/prompt'), isEmpty);
      for (final name in [
        'Google AI Ultra',
        'Google AI Pro',
        'Google AI Plus',
        'Free',
      ]) {
        expect(
          agyPersonalTier({
            '_meta': {
              'antigravity': {
                'tier': {'name': name},
              },
            },
          }),
          name.split(' ').last,
        );
      }
    },
  );

  test(
    'a drawing stays a proposal and a refused response stays plain text',
    () async {
      await host.prepare(login: true);
      final runtime = AgyRuntime(
        AgyEndpoint(
          client,
          (client: 'test', model: 'fast'),
          () => true,
          tier: 'Pro',
        ),
      );
      const request = AgentTurnRequest(
        userText: '画天空',
        imageModel: 'nai',
        stream: false,
        customRules: [],
      );
      host.scenario = 'draw';
      final proposal = await runtime.run(request).single as AgentDone;
      expect(proposal.result.positive, 'sky');
      host.scenario = 'refuse';
      final refused = await runtime.run(request).single as AgentDone;
      expect(refused.result.positive, isEmpty);
      expect(refused.result.replyText, contains('nai_draw'));
      expect(host.methods('session/prompt'), hasLength(2));
    },
  );
  test('cached legacy catalogue and incomplete response stay distinct', () {
    final catalog = agyCatalog({
      'models': {
        'currentModelId': 'fast',
        'availableModels': [
          {'modelId': 'fast', 'name': 'Fast'},
        ],
      },
    });
    expect(catalog.models, {'fast': 'Fast'});
    expect(catalog.legacy, true);
    expect(agyCatalog({}).models, isEmpty);
  });
  test(
    'isolated profile, personal browser login, account models and read-only usage',
    () async {
      final catalog = await client.catalog(login: true);
      expect(catalog.current, 'fast');
      expect(catalog.models, {'fast': 'Fast', 'vision/1': 'Vision'});
      expect(host.environment['USERPROFILE'], host.home.path);
      expect(host.environment.containsKey('GEMINI_API_KEY'), false);
      expect(jsonDecode(await host.settings.readAsString()), AgyHost.defaults);
      expect(host.methods('authenticate').single['params'], {
        'methodId': 'oauth-personal',
      });
      final params = host.methods('session/new').single['params'];
      expect(params['mcpServers'], isEmpty);
      expect(p.isAbsolute(params['cwd']), true);
      expect(Directory(params['cwd']).existsSync(), false);
      expect(host.methods('session/prompt'), isEmpty);
      expect(await client.usage(), 'Remaining 60%');
      expect(host.methods('session/prompt').single['params']['prompt'], [
        {'type': 'text', 'text': '/usage'},
      ]);
      expect(host.methods('authenticate'), hasLength(1));
    },
  );

  test(
    'streaming subscription turn filters control presets, denies tools, retains user images and history',
    () async {
      await host.prepare(login: true);
      final endpoint = AgyEndpoint(client, (
        client: 'test',
        model: 'vision/1',
      ), () => true);
      final runtime = agentRuntimeFor(
        endpoint: endpoint,
        backendBase: 'unused',
        sessionId: 'unused',
        backendModel: 'unused',
        imageModel: 'nai',
      );
      expect(endpoint, isA<SubscriptionEndpoint>());
      expect(runtime, isA<AgyRuntime>());
      final req = AgentTurnRequest(
        userText: '/usage 用户消息',
        imageModel: 'nai',
        apiSupplement: 'PRIVATE_API_SUPPLEMENT',
        history: const [
          {'role': 'user', 'content': 'previous'},
          {'role': 'system', 'content': 'PRIVATE_HISTORY'},
        ],
        images: [
          Uint8List.fromList([137, 80, 78, 71]),
        ],
        customRules: [
          for (final key in [
            'Role',
            'system',
            ' JailBreak ',
            'post_history_instructions',
            kToolLayerName,
          ])
            PresetRule(name: key, content: 'PRIVATE_$key'),
          const PresetRule(name: 'palette', content: 'keep watercolor'),
        ],
      );
      final events = await runtime.run(req).toList();
      expect(events.whereType<AgentDone>().single.result.replyText, '你好，Plana');
      expect(events.whereType<AgentDelta>().last.text, '你好，Plana');
      expect(
        host.methods('session/set_config_option').single['params']['value'],
        'vision/1',
      );
      expect(
        host.methods('session/set_mode').single['params']['modeId'],
        'default',
      );
      final blocks = host.methods('session/prompt').single['params']['prompt'];
      final text = blocks.first['text'] as String;
      expect(text, contains('previous'));
      expect(text, contains('keep watercolor'));
      expect(text, contains('用户消息'));
      expect(text, isNot(startsWith('/')));
      expect(text, isNot(contains('PRIVATE_')));
      expect(text, isNot(contains('OpenAI policies')));
      expect(blocks.last, {
        'type': 'image',
        'mimeType': 'image/png',
        'data': 'iVBORw==',
      });
      expect(
        host.records.singleWhere(
          (m) => m['id'] == 90,
        )['result']['outcome']['outcome'],
        'cancelled',
      );
      expect(
        host.records.singleWhere((m) => m['id'] == 91)['error']['code'],
        -32601,
      );
    },
  );

  test(
    'unknown credit policy or weakened tool controls stop before process launch',
    () async {
      await host.prepare(login: true);
      for (final text in [
        '{}',
        'bad',
        jsonEncode({...AgyHost.defaults, 'useG1Credits': true}),
        jsonEncode({...AgyHost.defaults, 'toolPermission': 'always-proceed'}),
      ]) {
        await host.settings.writeAsString(text);
        await expectLater(
          client.chat('fast', request, onText: (_) {}),
          throwsA(isA<AgentFailure>()),
        );
        expect(await host.settings.readAsString(), text);
        expect(host.log.existsSync(), false);
      }
    },
  );
  test(
    'no non-personal login, leaked error, model fallback or hidden retries',
    () async {
      host.scenario = 'api';
      await expectLater(
        client.catalog(login: true),
        throwsA(isA<AgentFailure>()),
      );
      expect(host.methods('authenticate'), isEmpty);
      for (final scenario in [
        'unauthorized',
        'wrong',
        'normal',
        'quota',
        'exit',
      ]) {
        host.scenario = scenario;
        await expectLater(
          client.chat(
            scenario == 'normal' ? 'missing' : 'vision/1',
            request,
            onText: (_) {},
          ),
          throwsA(
            isA<AgentFailure>()
                .having((e) => e.retryable, 'retryable', false)
                .having(
                  (e) => e.message,
                  'redacted',
                  isNot(contains('secret_from_server')),
                ),
          ),
        );
      }
      expect(host.methods('session/prompt'), hasLength(2));
    },
  );
  test(
    'cancel and hard deadline terminate a stuck turn and send ACP cancellation',
    () async {
      await host.prepare(login: true);
      host.scenario = 'hang';
      for (final stop in [true, false]) {
        final abort = GenAbort();
        final limited = AgyClient(
          host: () => host,
          timeout: Duration(milliseconds: stop ? 3000 : 400),
        );
        await expectLater(
          limited.chat(
            'fast',
            request,
            onText: (_) {
              if (stop) abort.abort();
            },
            abort: abort,
          ),
          throwsA(isA<AgentFailure>()),
        );
      }
      expect(host.methods('session/cancel'), hasLength(2));
    },
  );

  test('disabled and stale keys can never become Bot or API models', () async {
    final app = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(AppStores.ephemeral()),
        assistantBotAuthorizedProvider.overrideWithValue(true),
        agyClientProvider.overrideWithValue(_UiClient()),
      ],
    );
    addTearDown(app.dispose);
    final store = app.read(agyAccountProvider.notifier);
    final account = await store.login(GenAbort());
    final pref = app.read(assistantModelPrefProvider.notifier);
    await pref.set(account.key('steady'));
    final endpoint = app.read(assistantEndpointProvider) as AgyEndpoint;
    expect(endpoint.allowed(), true);
    expect(app.read(assistantCapabilitiesProvider).streaming, true);
    expect(app.read(assistantCapabilitiesProvider).thinking, false);
    expect(app.read(assistantModelKeyProvider), '');
    await store.enable(false);
    expect(endpoint.allowed(), false);
    await store.login(GenAbort());
    expect(endpoint.allowed(), false);
    for (final key in [
      'agy:',
      'agy:bad/%XX',
      'agy:lost/vision',
      account.key('steady'),
    ]) {
      await pref.set(key);
      expect(
        (app.read(assistantEndpointProvider) as AgyEndpoint).allowed(),
        false,
      );
      expect(app.read(assistantModelKeyProvider), '');
    }
  });

  testWidgets(
    'subscription hub reuses Google consent, selected models, usage, enable and narrow layout',
    (tester) async {
      final fake = _UiClient();
      final app = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          appStoresProvider.overrideWithValue(AppStores.ephemeral()),
          agyClientProvider.overrideWithValue(fake),
          agentModelsProvider.overrideWith((_) async => const AgentModelList()),
          assistantBotAuthorizedProvider.overrideWithValue(false),
          planaImageChannelsProvider.overrideWith(
            (_) async => (channels: <PlanaImageChannel>[], authorized: false),
          ),
        ],
      );
      addTearDown(app.dispose);
      final capture = GlobalKey();
      final theme = AppTheme.light(const Color(0xffad4265));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: RepaintBoundary(
            key: capture,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
              ),
              home: const EndpointsPage(editId: agyHubId),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder keyed(String id) => find.byKey(ValueKey(id));
      expect(keyed('agy-subscription'), findsOneWidget);
      expect(tester.widget<Switch>(keyed('agy-enabled')).value, false);
      await captureDesktop(tester, capture, 'agy-before-login');
      await tester.tap(keyed('agy-login'));
      await tester.pumpAndSettle();
      expect(fake.logins, 0);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      await tester.tap(keyed('agy-consent'));
      await pumpUntil(
        tester,
        () =>
            keyed('agy-selected-steady').evaluate().isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      expect(fake.logins, 1);
      await captureDesktop(tester, capture, 'agy-models-mock');
      expect(keyed('agy-selected-steady'), findsOneWidget);
      expect(app.read(assistantEndpointProvider), isA<AgyEndpoint>());
      await tester.tap(keyed('agy-usage'));
      await tester.pumpAndSettle();
      expect(find.text('Remaining 60%'), findsOneWidget);
      await tester.tap(keyed('assistant-model-button'));
      await tester.pumpAndSettle();
      expect(
        keyed(
          'assistant-model-${app.read(effectiveAssistantModelKeyProvider)}',
        ),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      await tester.tap(keyed('agy-enabled'));
      await pumpUntil(
        tester,
        () => app.read(agyAccountProvider).value?.enabled == false,
      );
      await tester.pumpAndSettle();
      expect(app.read(agyAccountProvider).value?.enabled, false);
      tester.view.physicalSize = const Size(385, 800);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: app,
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: AgyPanel())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(keyed('agy-logout'));
      await tester.pumpAndSettle();
      expect(app.read(agyAccountProvider).value?.connected, true);
      await tester.tap(keyed('agy-logout-confirm'));
      await pumpUntil(
        tester,
        () => app.read(agyAccountProvider).value?.connected == false,
      );
      await tester.pumpAndSettle();
      expect(app.read(agyAccountProvider).value?.models, isEmpty);
      expect(keyed('agy-selected-steady'), findsNothing);
      expect(
        (app.read(assistantEndpointProvider) as AgyEndpoint).allowed(),
        false,
      );
    },
    skip: !Platform.isWindows,
  );
}
