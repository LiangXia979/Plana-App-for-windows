import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plana_app/core/net/gen_abort.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/profile/manual/manual_search.dart';
import 'package:plana_app/features/workshop/idea_workspace_provider.dart';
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
import 'package:plana_app/features/assistant/subscription/agy_quota.dart';
import 'package:plana_app/features/assistant/subscription/agy_quota_monitor.dart';
import 'package:plana_app/features/assistant/subscription/agy_session_links.dart';
import 'package:plana_app/features/assistant/image_gen/image_gen_client.dart';
import 'package:plana_app/features/assistant/subscription/agy_runtime.dart';
import 'package:plana_app/features/assistant/subscription/plan_runtime.dart';
import 'package:plana_app/features/assistant/widgets/agy_panel.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

class _Host extends AgyHost {
  _Host(Directory dir) : super(dir, 'unused');
  Directory? transient;
  File? _record;
  @override
  AgyHost isolated(Directory directory) {
    transient = directory;
    return _Host(directory)
      ..scenario = scenario
      ..loginIdentity = loginIdentity
      .._record = log;
  }

  String scenario = 'normal';
  String? loginIdentity = 'owner-one';
  @override
  Future<String> loginMarker(String loginId) async {
    if (loginIdentity == null) {
      throw AgentFailure('unverified', retryable: false);
    }
    return '$loginId-$loginIdentity';
  }

  File get log => _record ?? File(p.join(home.path, 'received.jsonl'));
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
      home.path,
    ], workingDirectory: cwd);
  }
}

// Capture two empty, real sessions for the optional CLI cleanup test only.
// This fixture is itself under a verified, disposable system temp root.
class _CleanupFixture extends AgyHost {
  _CleanupFixture(super.home, super.executable);

  @override
  AgyHost isolated(Directory directory) {
    if (!p.equals(home.parent.path, Directory.systemTemp.path) ||
        !p.basename(home.path).startsWith('plana-agy-test-')) {
      throw StateError('Expected a disposable test home');
    }
    return this;
  }
}

class _PreviewHost extends _Host {
  _PreviewHost(super.dir);
  int previews = 0;
  int deletions = 0;
  @override
  Future<void> cleanSessions(Set<String> ids, {required bool preview}) async {
    if (preview) {
      previews++;
    } else {
      deletions++;
    }
  }
}

class _UiClient extends AgyClient {
  int cleaned = 0;
  @override
  Future<int?> cleanDeleted({
    required String accountId,
    required Set<int> Function() liveChats,
    required Future<bool> Function(int count) confirm,
  }) async {
    liveChats();
    if (!await confirm(2)) return null;
    cleaned += 2;
    return 2;
  }

  int logins = 0;
  bool occupied = false;
  @override
  bool get busy => occupied || super.busy;
  @override
  Future<AgyCatalog> catalog({
    bool login = false,
    String? accountId,
    GenAbort? abort,
  }) async {
    if (login) logins++;
    return (
      tier: 'Free',
      models: {'steady': 'Steady', 'vision': 'Vision'},
      current: 'steady',
      legacy: false,
    );
  }

  int usageReads = 0;
  String? lastUsageTier;
  bool waitForCancel = false;
  bool offline = false;
  @override
  Future<List<AgyQuotaWindow>> usage({
    required String expectedTier,
    String? accountId,
    GenAbort? abort,
  }) async {
    lastUsageTier = expectedTier;
    if (waitForCancel) {
      final cancelled = Completer<void>();
      abort!.whenAbort(cancelled.complete);
      await cancelled.future;
      return const [];
    }
    usageReads++;
    if (offline) throw AgentFailure('network error');
    return switch (usageReads) {
      1 => [
        (
          period: AgyQuotaPeriod.weekly,
          remaining: 100.0,
          resetsAt: DateTime.now().add(const Duration(days: 6, hours: 23)),
          group: 'Gemini',
        ),
      ],
      2 => parseAgyQuota('### Session\n- Context: 10%\n- Total tokens: 350'),
      _ => parseAgyQuota(
        '### Quota\n- **Gemini Models**\n- Weekly Limit Remaining: 12% (resets ${DateTime.now().add(const Duration(days: 6, hours: 20)).toString().substring(0, 16)} CST)\n- **Claude and GPT Models**\n- Weekly Limit Remaining: 69.5%',
      ),
    };
  }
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

  if (Platform.environment['PLANA_AGY_SMOKE_BIN'] case final executable?
      when executable.trim().isNotEmpty) {
    if (Platform.environment['PLANA_AGY_CLEANUP_SMOKE'] == '1') {
      test(
        'official cleanup of an isolated empty session keeps its sibling and settings',
        () async {
          expect(
            p.equals(host.home.parent.path, Directory.systemTemp.path),
            isTrue,
          );
          expect(p.basename(host.home.path), startsWith('plana-agy-test-'));
          final isolated = _CleanupFixture(host.home, executable);
          await isolated.prepare(login: true);
          String? saved;
          final links = AgySessionLinks(
            read: () async => saved,
            write: (value) async => saved = value,
          );
          final cli = AgyClient(host: () => isolated, links: links);
          final base = Directory(
            p.join(isolated.settings.parent.path, 'conversations'),
          );
          expect(base.existsSync(), isFalse);
          await cli.bindLogin('isolated-test');
          final owner = await isolated.loginMarker('isolated-test');
          for (int i = 0; i < 2; i++) {
            await cli.catalog(accountId: 'isolated-test');
          }
          final ids = base
              .listSync(followLinks: false)
              .whereType<File>()
              .where((f) => f.path.endsWith('.db'))
              .map((f) => p.basenameWithoutExtension(f.path))
              .toList();
          expect(ids.length, 2);
          expect(ids.every(AgySessionLinks.localId), isTrue);
          await links.track(owner, 10, ids.first);
          await links.track(owner, 11, ids.last);
          cli.markDeleted([10]);
          Future<int?> clean(bool approve) => cli.cleanDeleted(
            accountId: 'isolated-test',
            liveChats: () => {11},
            confirm: (count) async {
              expect(count, 1);
              return approve;
            },
          );
          expect(await clean(false), isNull);
          expect((await isolated.presentSessions(ids.toSet())).length, 2);
          expect(await clean(true), 1);
          expect(await isolated.presentSessions(ids.toSet()), {ids.last});
          expect(await clean(true), 0);
          await isolated.checkSettings();
          debugPrint(
            'PASS two empty sessions, cancel kept both, confirm removed one, retained sibling and settings.',
          );
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
    if (Platform.environment['PLANA_AGY_USAGE_SMOKE'] == '1') {
      test('official CLI returns recognized quota windows via /usage', () async {
        final isolated = AgyHost(host.home, executable);
        await isolated.prepare(login: true);
        final cli = AgyClient(host: () => isolated);
        final info = await cli.catalog();
        final windows = await cli.usage(expectedTier: info.tier);
        expect(windows, isNotEmpty);
        for (final window in windows) {
          expect(window.remaining, inInclusiveRange(0, 100));
          debugPrint(
            'Official ACP ${window.period.name} quota parsed, reset supplied: ${window.resetsAt != null}.',
          );
        }
        await isolated.checkSettings();
      });
    }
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
          Directory(
            p.join(isolated.settings.parent.path, 'conversations'),
          ).existsSync(),
          false,
        );
        await isolated.checkSettings();
      },
    );
  }

  test(
    'assistant and workshop use the selected agy session without an API fallback',
    () async {
      final stores = AppStores.ephemeral();
      final book = decodeManual(
        File('assets/user_manual/docs-data.js').readAsStringSync(),
      );
      final app = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          desktopModeProvider.overrideWithValue(true),
          themeInitProvider.overrideWithValue(
            const ThemeSettings(showTools: true),
          ),
          appStoresProvider.overrideWithValue(stores),
          agyClientProvider.overrideWithValue(client),
          agentModelsProvider.overrideWith((_) async => const AgentModelList()),
          assistantBotAuthorizedProvider.overrideWithValue(false),
          manualQueryProvider.overrideWithValue(
            (q, {required extended, topic}) async => (
              hits: findManualArticles(
                q,
                book,
                extended: extended,
                topic: topic,
              ),
              incomplete: false,
            ),
          ),
        ],
      );
      addTearDown(() async {
        app.dispose();
        await stores.flushForExit();
        await stores.desktopOutput.root.parent.delete(recursive: true);
      });
      final account = await app
          .read(agyAccountProvider.notifier)
          .login(GenAbort());
      final key = account.key('fast');
      await app.read(assistantModelPrefProvider.notifier).set(key);
      await app.read(assistantSettingsProvider.future);
      final settings = app.read(assistantSettingsProvider.notifier);
      final assistant = app.read(assistantProvider.notifier);
      await settings.patch((s) => s.copyWith(helpMode: AppHelpMode.localOnly));
      await assistant.submit('图片比对有什么用？');
      expect(host.methods('session/prompt'), isEmpty);
      await settings.patch((s) => s.copyWith(helpMode: AppHelpMode.aiFirst));
      await assistant.submit('图片比对有什么用？');
      final prompts = host.methods('session/prompt').toList();
      final result = app.read(assistantProvider).msgs.last;
      expect(prompts, hasLength(1), reason: result.text);
      expect(prompts.single.toString(), contains('这是最后一次请求'));
      expect(prompts.single.toString(), isNot(contains('search_manual')));
      expect(prompts.first.toString(), contains('图片比对有什么用'));
      expect(prompts.last.toString(), contains('并排查看两张原图'));
      expect(prompts.toString(), isNot(contains('nai_draw')));
      expect(result.text, contains('并排查看'));
      assistant.archiveCurrent();
      host.scenario = 'miss';
      await assistant.submit('查手册 假想星际航行器怎么使用？');
      expect(host.methods('session/prompt'), hasLength(2));
      expect(
        host.methods('session/prompt').last.toString(),
        contains('search_manual'),
      );
      expect(app.read(assistantProvider).msgs.last.text, contains('没查到'));
      host.scenario = 'normal';
      final workspace = app.read(ideaWorkspaceProvider);
      final complete = workspace.completeModel!;
      final preset = await workspace.readWriterPreset!('');
      expect(preset['writer'], key);
      expect(preset.containsKey('apiSupplement'), false);
      final frame = <String, dynamic>{
        'model': key,
        'stage': 'writer',
        'input': {'brief': '天空'},
        'instruction': '${preset['text']}\nWrite one prompt',
        'schema': {'type': 'object'},
      };
      await expectLater(
        complete({...frame, 'stage': 'planner'}),
        throwsStateError,
      );
      await expectLater(
        complete({
          ...frame,
          'instruction':
              'Authorization: Bearer sk-test123456789012345678901234567890',
        }),
        throwsStateError,
      );
      expect(await complete(frame), contains('blue sky'));
      final connection = app.read(agyAccountProvider.notifier);
      await expectLater(
        connection.login(GenAbort()..abort()),
        throwsA(isA<AgentFailure>()),
      );
      expect(app.read(agyAccountProvider).value?.id, account.id);
      assistant.archiveCurrent();
      Future<void> chatAndWait(String message) async {
        final done = Completer<void>();
        final sub = app.listen(assistantProvider, (prev, next) {
          if (prev?.running == true && !next.running && !done.isCompleted) {
            done.complete();
          }
        });
        try {
          await assistant.submit(message);
          await done.future.timeout(const Duration(seconds: 10));
        } finally {
          sub.close();
        }
      }

      await chatAndWait('讲一个有关雨天的小故事');
      expect(app.read(assistantProvider).msgs.last.text, '你好，Plana');
      await chatAndWait('继续这个故事');
      expect(host.methods('session/resume'), hasLength(1));
      expect(
        host.methods('session/prompt').last.toString(),
        contains('继续这个故事'),
      );
      expect(
        host.methods('session/prompt').last.toString(),
        isNot(contains('雨天')),
      );
      await app.read(assistantModelPrefProvider.notifier).set('image:$key');
      await settings.patch((s) => s.copyWith(imageCount: 3));
      assistant.archiveCurrent();
      assistant.setTemporary(true);
      await assistant.submit('blue circle');
      expect(host.methods('session/prompt'), hasLength(5));
      await connection.configure(images: true);
      await assistant.submit('blue circle');
      expect(host.methods('session/prompt'), hasLength(5));
      await connection.configure(temporary: true);
      host.scenario = 'inline';
      await assistant.submit('blue circle');
      final image = app.read(assistantProvider).msgs.last;
      expect(image.imageIds, hasLength(1), reason: image.text);
      expect(host.transient!.existsSync(), false);
      expect(assistant.archiveCurrent(), false);
      await app.read(agyAccountProvider.notifier).disconnect();
      await expectLater(complete(frame), throwsStateError);
      expect(host.methods('session/prompt'), hasLength(6));
      expect(host.methods('session/resume'), hasLength(1));
      expect(host.methods('authenticate'), hasLength(1));
    },
  );

  test(
    'Plana commits the visible drawing, scopes fact guidance to one turn and still drops hidden context',
    () async {
      final stores = AppStores.ephemeral();
      String? raw;
      final links = AgySessionLinks(
        read: () async => raw,
        write: (value) async => raw = value,
      );
      client = AgyClient(host: () => host, links: links);
      final book = decodeManual(
        File('assets/user_manual/docs-data.js').readAsStringSync(),
      );
      final app = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          desktopModeProvider.overrideWithValue(true),
          themeInitProvider.overrideWithValue(
            const ThemeSettings(showTools: true),
          ),
          manualQueryProvider.overrideWithValue(
            (q, {required extended, topic}) async => (
              hits: findManualArticles(
                q,
                book,
                extended: extended,
                topic: topic,
              ),
              incomplete: false,
            ),
          ),
          appStoresProvider.overrideWithValue(stores),
          agyClientProvider.overrideWithValue(client),
          agentModelsProvider.overrideWith((_) async => const AgentModelList()),
          assistantBotAuthorizedProvider.overrideWithValue(false),
        ],
      );
      addTearDown(() async {
        app.dispose();
        await stores.flushForExit();
        await stores.desktopOutput.root.parent.delete(recursive: true);
      });
      final account = await app
          .read(agyAccountProvider.notifier)
          .login(GenAbort());
      await app
          .read(assistantModelPrefProvider.notifier)
          .set(account.key('fast'));
      await app.read(assistantSettingsProvider.future);
      await app
          .read(assistantSettingsProvider.notifier)
          .patch(
            (s) => s.copyWith(helpMode: AppHelpMode.localOnly, retries: 0),
          );
      final assistant = app.read(assistantProvider.notifier);
      Future<void> send(String message, String scenario) async {
        host.scenario = scenario;
        final done = Completer<void>();
        final sub = app.listen(assistantProvider, (prev, next) {
          if (prev?.running == true && !next.running && !done.isCompleted) {
            done.complete();
          }
        });
        try {
          await assistant.submit(message).timeout(const Duration(seconds: 8));
          await done.future.timeout(const Duration(seconds: 10));
          await links.settled.timeout(const Duration(seconds: 3));
          expect(app.read(assistantProvider).msgs.last.appHelp, isNull);
        } finally {
          sub.close();
        }
      }

      await send('帮我画蓝色茶壶', 'padded');
      expect(app.read(assistantProvider).msgs.last.draw?.positive, 'sky');
      await send('改成绿色茶壶', 'padded');
      await send('刚才那只茶壶是什么颜色？不使用工具。', 'normal');
      final prompt = host.methods('session/prompt').last.toString();
      expect(prompt, contains('事实性问题'));
      expect(prompt, contains('不使用工具'));
      expect(prompt, isNot(contains('蓝色茶壶')));
      await send('用一个英文单词翻译刚才的颜色。', 'normal');
      expect(
        host.methods('session/prompt').last.toString(),
        isNot(contains('事实性问题')),
      );
      expect(host.methods('session/resume'), hasLength(3));
      expect(raw, isNot(contains('茶壶')));
      await send('继续这个故事', 'hidden');
      expect((jsonDecode(raw!) as Map)['links'], isEmpty);
      final before = host.methods('session/new').length;
      await send('继续', 'normal');
      expect(host.methods('session/new'), hasLength(before + 1));
      expect(
        host.methods('session/prompt').last.toString(),
        isNot(contains('not replayed')),
      );

      assistant.archiveCurrent();
      final resumed = host.methods('session/resume').length;
      for (var i = 0; i < 4; ++i) {
        await send('帮我画第${i + 1}只茶壶', 'padded');
      }
      // Only the latest two proposals survive the replay window. The fourth
      // turn must start fresh, even though the old CLI session is available.
      expect(host.methods('session/resume'), hasLength(resumed + 2));
      expect(
        host.methods('session/prompt').last.toString(),
        contains('Prior Plana context'),
      );
    },
  );

  const follow = LlmRequest(
    system: 'safe',
    messages: [
      (role: 'user', content: 'hi', images: []),
      (role: 'assistant', content: '你好，Plana', images: []),
      (role: 'user', content: 'next', images: []),
    ],
  );
  Future<AgyReply> chat(
    LlmRequest turn, {
    int id = 1,
    String account = 'a',
    String model = 'fast',
    bool temporary = false,
  }) => client.chat(
    model,
    turn,
    onText: (_) {},
    conversationId: id,
    accountId: account,
    expectedTier: 'Pro',
    temporary: temporary,
  );

  test(
    'normal chat survives restart, same-tier login changes fail before resume, temporary chat never touches persisted links',
    () async {
      await host.prepare(login: true);
      String? stored;
      void boot() {
        client.cancelAll();
        client = AgyClient(
          host: () => host,
          links: AgySessionLinks(
            read: () async => stored,
            write: (v) async => stored = v,
          ),
        );
      }

      boot();
      await client.bindLogin('a');
      await chat(request);
      final saved = stored!;
      expect(saved, contains('current'));
      expect(saved, isNot(contains('你好')));
      expect(saved, isNot(contains('safe')));
      boot();
      await chat(follow, temporary: true);
      expect(stored, saved);
      expect(host.transient?.existsSync(), isFalse);
      expect(host.methods('session/resume'), isEmpty);
      await chat(follow);
      expect(host.methods('session/resume'), hasLength(1));
      expect(
        host.methods('session/prompt').last.toString(),
        isNot(contains('你好')),
      );
      await chat(request);
      boot();
      final count = host.methods('session/prompt').length;
      for (final identity in ['owner-two', null]) {
        host.loginIdentity = identity;
        await expectLater(chat(follow), throwsA(isA<AgentFailure>()));
        expect(host.methods('session/prompt'), hasLength(count));
        expect(host.methods('session/resume'), hasLength(1));
      }
      host.loginIdentity = 'owner-one';
      await expectLater(
        chat(follow, account: 'b'),
        throwsA(isA<AgentFailure>()),
      );
      expect(host.methods('session/prompt'), hasLength(count));
      await client.bindLogin('b');
      await chat(follow, account: 'b');
      expect(host.methods('session/resume'), hasLength(1));
    },
  );

  test(
    'cleanup adopts old links and only queues explicitly deleted chats',
    () async {
      const a = '11111111-abcd-0000-0000-111111111111';
      const b = '22222222-abcd-0000-0000-222222222222';
      const c = '33333333-abcd-0000-0000-333333333333';
      const owner = 'a-owner-one';
      String? raw = jsonEncode({
        'owner': owner,
        'links': {
          '7': {'id': a, 'digest': 'a' * 64},
          '8': {'id': c, 'digest': 'c' * 64},
        },
      });
      AgySessionLinks reopen() => AgySessionLinks(
        read: () async => raw,
        write: (value) async => raw = value,
      );
      final links = reopen();
      await links.take(owner, 7);
      await links.track(owner, 7, b);
      for (final bad in ['--yes', '../foo', '', 'current', '$b.db', '0000']) {
        await links.track(owner, 7, bad);
        expect(AgySessionLinks.localId(bad), false);
      }
      await links.forget();
      expect(await links.pending(owner, {}), isEmpty);
      await links.markDeleted({7});
      final restored = reopen();
      expect(await restored.pending(owner, {7}), isEmpty);
      expect(await restored.pending(owner, {8}), {a, b});
      await expectLater(
        restored.pending('other', {}),
        throwsA(isA<AgentFailure>()),
      );
      await restored.cleaned(owner, {b});
      expect(await restored.pending(owner, {}), {a});
      await restored.connect('other');
      expect(await restored.pending('other', {}), isEmpty);
    },
  );

  test(
    'cleanup stops when a chat returns, the account changes or another cleanup starts',
    () async {
      await host.prepare(login: true);
      const id = '41000000-0000-4000-abcd-123456781234';
      final file = File(
        p.join(host.settings.parent.path, 'conversations', '$id.db'),
      );
      await file.create(recursive: true);
      String? raw;
      final links = AgySessionLinks(
        read: () async => raw,
        write: (value) async => raw = value,
      );
      final safeHost = _PreviewHost(host.home);
      client = AgyClient(host: () => safeHost, links: links);
      await client.bindLogin('a');
      await links.track('a-owner-one', 11, id);
      client.markDeleted([11]);
      final live = <int>{};
      Future<int?> clean(Future<bool> Function(int) confirm) =>
          client.cleanDeleted(
            accountId: 'a',
            liveChats: () => live,
            confirm: confirm,
          );
      await expectLater(
        clean((_) async {
          expect(client.busy, isTrue);
          await expectLater(
            clean((_) async => true),
            throwsA(isA<AgentFailure>()),
          );
          safeHost.loginIdentity = 'changed';
          return true;
        }),
        throwsA(isA<AgentFailure>()),
      );
      safeHost.loginIdentity = 'owner-one';
      await expectLater(
        clean((_) async {
          live.add(11);
          return true;
        }),
        throwsA(isA<AgentFailure>()),
      );
      expect(await clean((_) async => fail('active chat')), 0);
      expect(safeHost.previews, 2);
      expect(safeHost.deletions, 0);
      expect(file.existsSync(), isTrue);
      expect(client.busy, isFalse);
    },
  );

  test(
    'same tier and missing bindings block every non-login operation before a session starts',
    () async {
      await host.prepare(login: true);
      String? raw;
      final store = AgySessionLinks(
        read: () async => raw,
        write: (value) async => raw = value,
      );
      client = AgyClient(host: () => host, links: store);
      await client.bindLogin('a');
      final saved = raw;
      final operations = <String, Future<dynamic> Function()>{
        'temporary': () => chat(request, temporary: true),
        'catalog': () => client.catalog(accountId: 'a'),
        'usage': () => client.usage(accountId: 'a', expectedTier: 'Pro'),
        'handbook': () => client.handbook<String?>(
          accountId: 'a',
          model: 'fast',
          tier: 'Pro',
          question: '如何切换主题？',
          abort: GenAbort(),
          consult: (ask) => ask('handbook'),
        ),
        'writer': () => client.writeCard(
          accountId: 'a',
          model: 'fast',
          tier: 'Pro',
          brief: 'blue',
          format: '{}',
          abort: GenAbort(),
        ),
        'image': () => client.generateImage(
          accountId: 'a',
          model: 'fast',
          tier: 'Pro',
          prompt: 'blue',
          images: const [],
          abort: GenAbort(),
        ),
      };
      var stale = 0;
      client.onIdentityFailure = (_) => stale++;
      for (final identity in ['owner-two', null]) {
        host.loginIdentity = identity;
        for (final op in operations.entries) {
          await expectLater(
            op.value(),
            throwsA(isA<AgentFailure>()),
            reason: op.key,
          );
          expect(host.transient?.existsSync(), false);
          expect(raw, saved);
        }
      }
      expect(stale, operations.length * 2);
      host.loginIdentity = 'owner-one';
      await expectLater(client.catalog(), throwsA(isA<AgentFailure>()));
      await store.disconnect();
      await expectLater(chat(request), throwsA(isA<AgentFailure>()));
      await expectLater(operations['usage']!(), throwsA(isA<AgentFailure>()));
      expect(raw, isNull);
      for (final method in [
        'session/new',
        'session/resume',
        'session/prompt',
        'authenticate',
      ]) {
        expect(host.methods(method), isEmpty, reason: method);
      }
      await client.bindLogin('a');
      await chat(request);
      final linked = raw;
      host.scenario = 'inline';
      for (final op in operations.entries) {
        await op.value();
        expect(host.transient?.existsSync(), false, reason: op.key);
        expect(raw, linked, reason: op.key);
      }
      await chat(follow);
      expect(host.methods('session/resume'), hasLength(1));
    },
  );

  test('handbook revalidates the binding between lookups', () async {
    await host.prepare(login: true);
    String? raw;
    final store = AgySessionLinks(
      read: () async => raw,
      write: (value) async => raw = value,
    );
    client = AgyClient(host: () => host, links: store);
    await client.bindLogin('a');
    await expectLater(
      client.handbook<void>(
        accountId: 'a',
        model: 'fast',
        tier: 'Pro',
        question: '图片对比',
        abort: GenAbort(),
        consult: (ask) async {
          await ask('lookup');
          await store.connect('changed');
          await ask('must not send');
        },
      ),
      throwsA(isA<AgentFailure>()),
    );
    expect(host.methods('session/prompt'), hasLength(1));
    expect(host.transient?.existsSync(), false);
  });

  test(
    'only fully absent records leave the pending queue, even when some databases remain',
    () async {
      await host.prepare(login: true);
      const a = '11111111-abcd-0000-0000-111111111111';
      const b = '22222222-abcd-0000-0000-222222222222';
      const c = '33333333-abcd-0000-0000-333333333333';
      final root = host.settings.parent.path;
      final file = File(p.join(root, 'conversations', '$b.db'));
      await file.create(recursive: true);
      final artifact = Directory(p.join(root, 'brain', c));
      await artifact.create(recursive: true);
      String? raw;
      final store = AgySessionLinks(
        read: () async => raw,
        write: (v) async => raw = v,
      );
      final safe = _PreviewHost(host.home);
      client = AgyClient(host: () => safe, links: store);
      await client.bindLogin('a');
      const owner = 'a-owner-one';
      for (final id in [a, b, c]) {
        await store.track(owner, 11, id);
      }
      await store.markDeleted({11});
      Future<int?> clean() => client.cleanDeleted(
        accountId: 'a',
        liveChats: () => {},
        confirm: (n) async {
          expect(n, 1);
          return false;
        },
      );
      expect(await clean(), isNull);
      expect(await store.pending(owner, {}), {b, c});
      expect(safe.deletions, 0);
      await file.delete();
      expect(await clean(), 0);
      expect(await store.pending(owner, {}), {c});
      expect(artifact.existsSync(), isTrue);
    },
  );

  test(
    'status accepts only unambiguous sign-in lines even with ANSI styling',
    () {
      const line = 'Signed in as user@example.test (Google OAuth).';
      final expected = AgyHost.statusMarker('a', line);
      expect(expected, isNotNull);
      expect(AgyHost.statusMarker('a', '\x1b[1;32m$line\x1b[0m\r\n'), expected);
      expect(AgyHost.statusMarker('b', line), isNot(expected));
      expect(AgyHost.statusMarker('a', '$line\n$line'), isNull);
      expect(AgyHost.statusMarker('a', '\x1b[2J$line'), isNull);
      expect(AgyHost.statusMarker('a', 'not $line'), isNull);
    },
  );

  test('CLI preview must match the requested IDs exactly', () {
    const id = '41000000-0000-4000-abcd-123456781234';
    const other = '41000000-0000-4000-abcd-123456781235';
    const output =
        'Matched 1 conversation(s) to delete (416.0 KB on disk):\n'
        '  ID    SIZE    MODIFIED   ROLE   TITLE\n'
        '  $id  416.0 KB  2026-12-30 main  (untitled)\n'
        'Dry run only; no changes made.\n';
    bool ok(String value) =>
        AgyHost.verifiedCleanup(value, {id}, preview: true);
    expect(ok(output), isTrue);
    expect(ok('\x1b[32m$output\x1b[0m'), isTrue);
    expect(ok('\x1b[32m${output.replaceAll(id, other)}\x1b[0m'), isFalse);
    expect(ok('\x1b[2J$output'), isFalse);
    expect(ok(output.replaceAll(id, other)), isFalse);
    expect(ok(output.replaceAll('Matched 1', 'Matched 2')), isFalse);
    expect(ok(output.replaceAll('Dry run only', 'unknown')), isFalse);
    expect(ok(output.replaceAll('  $id', '  $other  400 KB\n  $id')), isFalse);
    expect(AgyHost.verifiedCleanup(output, {}, preview: true), isFalse);
  });

  test(
    'app storage survives provider disposal, serializes updates and forgets only the deleted conversation',
    () async {
      const owner = 'verified-user';
      final a = (id: 'alpha', digest: 'a' * 64);
      final b = (id: 'beta', digest: 'b' * 64);
      final first = ProviderContainer();
      final links = first.read(agyClientProvider).links!;
      await links.connect(owner);
      await Future.wait([
        links.remember(owner, 5, a),
        links.remember(owner, 6, b),
      ]);
      first.dispose();

      final second = ProviderContainer();
      addTearDown(second.dispose);
      final reopened = second.read(agyClientProvider);
      final saved = reopened.links!;
      await expectLater(
        saved.take('different', 5),
        throwsA(isA<AgentFailure>()),
      );
      reopened.forgetConversations(6);
      expect(await saved.take(owner, 6), isNull);
      expect(await saved.take(owner, 5), a);
      expect(await saved.take(owner, 5), isNull);
      await saved.remember(owner, 6, b);
      await saved.disconnect();
      await expectLater(
        saved.take('new-user', 6),
        throwsA(isA<AgentFailure>()),
      );
      await saved.connect('new-user');
      expect(await saved.take('new-user', 6), isNull);
    },
  );

  test(
    'persisted links are consumed on divergence, deletion, failed turns and missing sessions',
    () async {
      await host.prepare(login: true);
      String? stored;
      AgyClient reboot() => AgyClient(
        host: () => host,
        links: AgySessionLinks(
          read: () async => stored,
          write: (v) async => stored = v,
        ),
      );
      client = reboot();
      await client.bindLogin('a');
      await chat(request);
      client = reboot();
      await chat(follow, model: 'vision/1');
      expect(host.methods('session/resume'), isEmpty);
      await chat(request);
      client = reboot();
      await chat(LlmRequest(system: 'changed', messages: follow.messages));
      expect(host.methods('session/resume'), isEmpty);
      await chat(request);
      client.forgetConversations(1);
      await client.links!.settled;
      expect(host.home.existsSync(), isTrue);
      client = reboot();
      await chat(follow);
      expect(host.methods('session/resume'), isEmpty);
      await chat(request);
      host.scenario = 'unauthorized';
      client = reboot();
      await expectLater(chat(follow), throwsA(isA<AgentFailure>()));
      expect(stored, isNot(contains('current')));
      host.scenario = 'normal';
      await chat(request);
      host.scenario = 'missing';
      client = reboot();
      final before = host.methods('session/prompt').length;
      await chat(follow);
      expect(host.methods('session/prompt'), hasLength(before + 1));
      expect(host.methods('session/prompt').last.toString(), contains('你好'));
      client.forgetConversations();
      await client.links!.settled;
      expect(stored, isNot(contains('current')));
    },
  );

  test(
    'resume respects the conversation, account, model, preset and visible history',
    () async {
      await host.prepare(login: true);
      await chat(request);
      await chat(follow, id: 2);
      expect(host.methods('session/resume'), isEmpty);
      await chat(follow);
      final params = host.methods('session/resume').single['params'];
      expect(params['sessionId'], 'current');
      expect(params['mcpServers'], isEmpty);
      expect(Directory(params['cwd']).existsSync(), false);
      final prompt = host.methods('session/prompt').last.toString();
      expect(prompt, contains('next'));
      expect(prompt, isNot(contains('你好')));
      expect(prompt, isNot(contains('safe')));
      expect(prompt, isNot(contains('session/resume')));
      expect(host.methods('session/prompt').last['params']['prompt'], [
        {'type': 'text', 'text': 'Plana user message:\nnext'},
      ]);
      await chat(request);
      await chat(follow, account: 'b');
      await chat(request);
      await chat(follow, model: 'vision/1');
      await chat(request);
      await chat(LlmRequest(system: 'changed', messages: follow.messages));
      await chat(request);
      await chat(follow, temporary: true);
      expect(host.transient!.existsSync(), false);
      client.forgetConversations(1);
      await chat(follow);
      expect(host.methods('session/resume'), hasLength(1));
      expect(host.methods('session/prompt').last.toString(), contains('你好'));
    },
  );

  test(
    'missing and legacy sessions start fresh before prompting, never retry a model call',
    () async {
      await host.prepare(login: true);
      var completed = 0;
      client.onTurnCompleted = () => completed++;
      await chat(request);
      host.scenario = 'missing';
      await chat(follow);
      expect(host.methods('session/resume'), hasLength(1));
      expect(host.methods('session/new'), hasLength(2));
      expect(host.methods('session/prompt'), hasLength(2));
      expect(host.methods('session/prompt').last.toString(), contains('你好'));
      await chat(request);
      host.scenario = 'legacy';
      await chat(follow);
      expect(host.methods('session/resume'), hasLength(1));
      expect(host.methods('session/prompt'), hasLength(4));
      await client.catalog();
      await client.usage(expectedTier: 'Pro');
      expect(completed, 4);
    },
  );

  test(
    'invalid restored identity or lost authentication never sends a prompt',
    () async {
      await host.prepare(login: true);
      for (final scenario in ['wrong', 'unauthorized', 'team']) {
        host.scenario = 'normal';
        await chat(request);
        host.scenario = scenario;
        await expectLater(chat(follow), throwsA(isA<AgentFailure>()));
      }
      expect(host.methods('session/resume'), hasLength(3));
      expect(host.methods('session/new'), hasLength(3));
      expect(host.methods('session/prompt'), hasLength(3));
    },
  );

  test(
    'one handbook session, bounded lookup, isolated temporary chat and no leaks',
    () async {
      await host.prepare(login: true);
      var completed = 0;
      client.onTurnCompleted = () => completed++;
      await client.handbook<void>(
        model: 'fast',
        tier: 'Pro',
        question: '图片对比有什么用？',
        abort: GenAbort(),
        consult: (ask) async {
          expect(await ask('select a topic'), contains('search_manual'));
          expect(await ask('public material'), contains('"sources":[1]'));
          expect(await ask('do not send again'), isNull);
        },
      );
      expect(host.methods('session/new'), hasLength(1));
      expect(host.methods('session/prompt'), hasLength(2));
      expect(completed, 1);
      expect(host.methods('authenticate'), isEmpty);
      expect(host.transient!.existsSync(), false);
      await client.chat('fast', request, onText: (_) {}, temporary: true);
      expect(host.transient!.existsSync(), false);
      expect(host.settings.existsSync(), true);
      host.scenario = 'unauthorized';
      await expectLater(
        client.chat('fast', request, onText: (_) {}, temporary: true),
        throwsA(isA<AgentFailure>()),
      );
      expect(host.methods('authenticate'), isEmpty);
      expect(host.methods('session/prompt'), hasLength(3));
      expect(host.transient!.existsSync(), false);
    },
  );
  test(
    'image agent accepts inline and isolated artifacts, ignores paths from text',
    () async {
      await host.prepare(login: true);
      Future<Uint8List> draw() => client.generateImage(
        model: 'fast',
        tier: 'Pro',
        prompt: 'test',
        images: const [],
        abort: GenAbort(),
      );
      host.scenario = 'inline';
      final png = await draw();
      expect(png.take(4), [137, 80, 78, 71]);
      expect(host.transient!.existsSync(), false);
      host.scenario = 'artifact';
      expect(await draw(), png);
      expect(host.transient!.existsSync(), false);
      final outside = File('${host.log.path}.png')..writeAsBytesSync(png);
      host.scenario = 'noImage';
      await expectLater(draw(), throwsA(isA<AgentFailure>()));
      expect(outside.existsSync(), true);
      expect(host.transient!.existsSync(), false);
      host.scenario = 'capacity';
      await expectLater(
        draw(),
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.message,
            'message',
            contains('容量不足'),
          ),
        ),
      );
      expect(host.methods('session/prompt'), hasLength(4));
      expect(host.methods('authenticate'), isEmpty);
    },
  );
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
      await expectLater(
        client.usage(expectedTier: 'Free'),
        throwsA(isA<AgentFailure>()),
      );
      expect(host.methods('session/prompt'), isEmpty);
      final limit = (await client.usage(expectedTier: 'Pro')).single;
      expect(limit.remaining, 60);
      expect(limit.period, AgyQuotaPeriod.weekly);
      expect(limit.resetsAt, DateTime(2027, 1, 6, 10, 47));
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
                .having((e) => e.status, 'safe status', switch (scenario) {
                  'unauthorized' => 401,
                  'quota' => 429,
                  _ => null,
                })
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
          throwsA(
            isA<AgentFailure>().having(
              (e) => e.kind,
              'timeout',
              stop ? null : AgentFailureKind.timeout,
            ),
          ),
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
    'usage reads only on demand, coalesces completed turns and never polls',
    (tester) async {
      final fake = _UiClient();
      var now = DateTime.now();
      final app = ProviderContainer(
        overrides: [
          agyQuotaMonitorProvider.overrideWith(
            () => AgyQuotaMonitor(now: () => now),
          ),
          appStoresProvider.overrideWithValue(AppStores.ephemeral()),
          agyClientProvider.overrideWithValue(fake),
        ],
      );
      try {
        // Mirror the Windows root, without ever mounting the subscription page.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: app,
            child: Consumer(
              builder: (context, ref, child) {
                ref.watch(agyQuotaMonitorProvider.notifier);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.pump(const Duration(minutes: 10));
        expect(fake.usageReads, 0);
        final connection = app.read(agyAccountProvider.notifier);
        final account = await pumpUntilComplete(
          tester,
          connection.login(GenAbort()),
        );
        await tester.pump(const Duration(minutes: 30));
        expect(fake.usageReads, 0);
        fake.onTurnCompleted!();
        await tester.pump(const Duration(seconds: 1));
        fake.onTurnCompleted!();
        await tester.pump(const Duration(seconds: 1));
        expect(fake.usageReads, 0);
        await tester.pump(const Duration(seconds: 1));
        expect(fake.lastUsageTier, 'Free');
        expect(fake.usageReads, 1);
        final quota = app.read(agyQuotaMonitorProvider.notifier);
        final firstVisit = quota.panelOpened();
        firstVisit();
        final revisit = quota.panelOpened();
        await tester.pump(const Duration(seconds: 1));
        expect(fake.usageReads, 1);
        revisit();
        fake.occupied = true;
        fake.onTurnCompleted!();
        await tester.pump(const Duration(minutes: 5));
        expect(fake.usageReads, 1);
        await expectLater(
          connection.login(GenAbort()),
          throwsA(isA<AgentFailure>()),
        );
        expect(app.read(agyAccountProvider).value?.id, account.id);
        fake.occupied = false;
        await tester.pump(const Duration(minutes: 30));
        expect(fake.usageReads, 1);
        final monitor = app.read(agyQuotaMonitorProvider.notifier);
        now = now.add(const Duration(minutes: 30));
        final close = monitor.panelOpened();
        await tester.pump(const Duration(milliseconds: 1));
        expect(fake.usageReads, 2);
        expect(app.read(agyQuotaMonitorProvider).windows, isEmpty);
        await tester.pump(const Duration(hours: 1));
        expect(fake.usageReads, 2);
        // Neither an empty result nor a failed attempt starts a five-minute cache.
        close();
        fake.offline = true;
        final retry = monitor.panelOpened();
        await tester.pump(const Duration(milliseconds: 1));
        expect(fake.usageReads, 3);
        expect(app.read(agyQuotaMonitorProvider).error, 'network error');
        retry();
        fake.offline = false;
        final recovered = monitor.panelOpened();
        await tester.pump(const Duration(milliseconds: 1));
        expect(fake.usageReads, 4);
        expect(app.read(agyQuotaMonitorProvider).windows, hasLength(2));
        recovered();
        final fresh = monitor.panelOpened();
        await tester.pump(const Duration(seconds: 1));
        fresh();
        expect(fake.usageReads, 4);
        fake.waitForCancel = true;
        final oldRead = monitor.refresh();
        expect(app.read(agyQuotaMonitorProvider).loading, true);
        fake.onIdentityFailure!('identity changed');
        await pumpUntilComplete(tester, oldRead);
        fake.waitForCancel = false;
        expect(app.read(agyQuotaMonitorProvider).windows, isEmpty);
        expect(app.read(agyQuotaMonitorProvider).error, 'identity changed');
        fake.onTurnCompleted!();
        await pumpUntilComplete(tester, connection.enable(false));
        await tester.pump(const Duration(minutes: 30));
        expect(fake.usageReads, 4);
      } finally {
        app.dispose();
      }
    },
  );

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
      final controls =
          publicManualTopics(
                decodeManual(
                  File('assets/user_manual/docs-data.js').readAsStringSync(),
                ),
              )
              .singleWhere((t) => t.anchor == 'antigravity-signin')
              .screen!
              .controls
              .toSet();
      void checkVisibleLabels() => controls.removeWhere(
        (label) => find.text(label).evaluate().isNotEmpty,
      );
      checkVisibleLabels();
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
            fake.usageReads == 1 &&
            !tester
                .widgetList<LinearProgressIndicator>(
                  find.byType(LinearProgressIndicator),
                )
                .any((bar) => bar.value == null),
      );
      await tester.pumpAndSettle();
      expect(fake.logins, 1);
      await captureDesktop(tester, capture, 'agy-models-mock');
      expect(keyed('agy-selected-steady'), findsOneWidget);
      expect(app.read(assistantEndpointProvider), isA<AgyEndpoint>());
      expect(app.read(agyQuotaMonitorProvider).windows?.single.remaining, 100);
      expect(
        tester.widget<SwitchListTile>(keyed('agy-temporary')).value,
        false,
      );
      expect(tester.widget<SwitchListTile>(keyed('agy-images')).value, false);
      expect(
        app.read(imageModelChoicesProvider).where((m) => m.isAgy),
        isEmpty,
      );
      expect(find.text('周额度'), findsOneWidget);
      checkVisibleLabels();
      expect(
        controls,
        isEmpty,
        reason:
            'The OCR guide must match the actual signed-out or signed-in panel',
      );
      await tester.tap(find.text('ChatGPT 订阅').first);
      await tester.pumpAndSettle();
      expect(keyed('agy-enabled'), findsNothing);
      await tester.tap(keyed('agy-subscription'));
      await tester.pumpAndSettle();
      expect(fake.usageReads, 1);
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('6 天 23 小时后重置'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        1,
      );
      expect(find.textContaining('###'), findsNothing);
      await captureDesktop(tester, capture, 'agy-quota-weekly');
      await tester.tap(keyed('agy-notice'));
      await tester.pumpAndSettle();
      expect(find.textContaining('独立的第三方客户端'), findsOneWidget);
      expect(find.textContaining('空闲时不轮询'), findsOneWidget);
      expect(find.text('内容政策'), findsOneWidget);
      await tester.tap(keyed('agy-consent'));
      await tester.pumpAndSettle();
      expect(fake.logins, 1);
      await tester.tap(keyed('agy-images'));
      await pumpUntil(
        tester,
        () => app.read(agyAccountProvider).value?.allowImages == true,
      );
      await tester.pumpAndSettle();
      final agyImage = app
          .read(imageModelChoicesProvider)
          .singleWhere((m) => m.isAgy);
      expect(agyImage.key, app.read(assistantModelPrefProvider).value);
      expect(
        () => imageGenClientFor(
          agyImage,
          backendBase: 'unused',
          sessionId: 'unused',
        ),
        throwsA(isA<AgentFailure>()),
      );
      await tester.tap(keyed('agy-temporary'));
      await tester.pump();
      expect(tester.widget<Switch>(keyed('agy-enabled')).onChanged, isNotNull);
      expect(
        find.byWidgetPredicate(
          (w) => w is LinearProgressIndicator && w.value == null,
        ),
        findsNothing,
      );
      await pumpUntil(
        tester,
        () => app.read(agyAccountProvider).value?.allowTemporary == true,
      );
      await tester.pumpAndSettle();
      expect(app.read(agyAccountProvider).value!.allowTemporary, true);
      await tester.pump(const Duration(minutes: 2));
      expect(fake.usageReads, 1);
      fake.waitForCancel = true;
      await tester.tap(keyed('agy-usage'));
      await tester.pump();
      expect(find.text('100%'), findsOneWidget);
      expect(
        find.descendant(of: keyed('agy-usage'), matching: find.text('取消')),
        findsOneWidget,
      );
      await tester.tap(keyed('agy-usage'));
      await tester.pumpAndSettle();
      fake.waitForCancel = false;
      expect(find.text('100%'), findsOneWidget);
      expect(find.textContaining('未能读取额度'), findsNothing);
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
      await tester.tap(keyed('agy-usage'));
      await tester.pumpAndSettle();
      expect(find.textContaining('未能读取额度'), findsOneWidget);
      expect(find.textContaining('Session'), findsNothing);
      expect(find.textContaining('tokens'), findsNothing);
      expect(find.text('100%'), findsNothing);
      await tester.tap(keyed('agy-usage'));
      await tester.pumpAndSettle();
      expect(find.text('12%'), findsOneWidget);
      expect(find.text('69.5%'), findsOneWidget);
      expect(find.textContaining('Claude / GPT'), findsOneWidget);
      await captureDesktop(tester, capture, 'agy-quota-dual');
      expect(keyed('agy-cleanup'), findsOneWidget);
      await tester.tap(keyed('agy-cleanup'));
      await tester.pumpAndSettle();
      expect(keyed('agy-cleanup-confirm'), findsOneWidget);
      expect(find.textContaining('永久删除 2 条'), findsOneWidget);
      await captureDesktop(tester, capture, 'agy-cleanup-confirm');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(fake.cleaned, 0);
      await tester.tap(keyed('agy-cleanup'));
      await tester.pumpAndSettle();
      await tester.tap(keyed('agy-cleanup-confirm'));
      await tester.pumpAndSettle();
      expect(fake.cleaned, 2);
      expect(find.textContaining('已清理 2 条'), findsOneWidget);
      for (final value in [.12, .695]) {
        final meter = find.byWidgetPredicate(
          (w) => w is LinearProgressIndicator && w.value == value,
        );
        expect(tester.getSize(meter).width, 80);
      }
      expect(find.textContaining('#2'), findsNothing);
      expect(find.textContaining('未能读取额度'), findsNothing);
      await tester.tap(keyed('agy-enabled'));
      await pumpUntil(
        tester,
        () => app.read(agyAccountProvider).value?.enabled == false,
      );
      await tester.pumpAndSettle();
      expect(app.read(agyAccountProvider).value?.enabled, false);
      final disabledCount = fake.usageReads;
      await tester.pump(const Duration(minutes: 31));
      expect(fake.usageReads, disabledCount);
      expect(find.text('69.5%'), findsNothing);
      expect(
        tester.widget<OutlinedButton>(keyed('agy-usage')).onPressed,
        isNull,
      );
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
      await tester.tap(keyed('agy-enabled'));
      await pumpUntil(
        tester,
        () => app.read(agyAccountProvider).value?.enabled == true,
      );
      await tester.pumpAndSettle();
      expect(fake.usageReads, disabledCount + 1);
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(fake.usageReads, disabledCount + 1);
      expect(find.text('69.5%'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.textContaining('Gemini · 周额度')).dy,
        lessThan(tester.getTopLeft(find.textContaining('Claude / GPT')).dy),
      );
      expect(tester.takeException(), isNull);
      // Exercise both widths on the same panel, independent of the parent
      // settings page's maximum width and Ahem's full-width Latin glyphs.
      tester.view.physicalSize = const Size(1440, 800);
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.textContaining('Gemini · 周额度')).dy,
        closeTo(tester.getCenter(find.textContaining('Claude / GPT')).dy, 1),
      );
      tester.view.physicalSize = const Size(385, 800);
      await tester.pumpAndSettle();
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
