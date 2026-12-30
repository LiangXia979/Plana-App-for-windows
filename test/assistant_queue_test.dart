import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/net/backend_config.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/app_help_trace.dart';
import 'package:plana_app/features/assistant/assistant_models.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/assistant/custom_endpoint.dart';
import 'package:plana_app/features/assistant/preset_rules.dart';
import 'package:plana_app/features/assistant/subscription/agy_account.dart';
import 'package:plana_app/features/assistant/subscription/plan_accounts.dart';
import 'package:plana_app/features/assistant/subscription/plan_runtime.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/inspiration/public_tag_blocks.dart';
import 'package:plana_app/features/inspiration/character_library_cover.dart';
import 'package:plana_app/features/inspiration/external/oc_sources.dart';
import 'package:plana_app/features/inspiration/public_tags.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'package:plana_app/features/profile/manual/manual_search.dart';

class _PlanStore extends Fake implements PlanStore {
  @override
  Future<String> access(String id, {String? model}) async => 'test-only';
  @override
  void track(String id, http.Client client) {}
  @override
  void untrack(String id, http.Client client) {}
}

class _Session extends BotSessionNotifier {
  final ready = Completer<BotSession?>();
  @override
  Future<BotSession?> build() => ready.future;
}

class _Settings extends AssistantSettingsNotifier {
  @override
  Future<AssistantSettings> build() async => const AssistantSettings(
    libraryScope: LibraryScope.none,
    autoImport: true,
    introVersion: kAssistantIntroVersion,
  );
}

class _EmptyLibrary extends TagLibrary {
  @override
  Future<TagLibraryState> build() async => const TagLibraryState();
}

class _Rules extends RulesLibraryNotifier {
  _Rules(this.gate);
  final Completer<void>? gate;
  @override
  Future<RulesLibrary> build() async {
    await gate?.future;
    return const RulesLibrary();
  }
}

class _Backend extends BackendBaseNotifier {
  _Backend(this.base);
  final String base;
  @override
  Future<String> build() async => base;
}

class _Http extends HttpOverrides {}

class _Turn {
  _Turn(this.request, this.body);
  final HttpRequest request;
  final Map<String, dynamic> body;
  Future<void> finish({
    bool fail = false,
    String positive = '',
    List<Map<String, String>> characters = const [],
  }) async {
    if (request.uri.path == '/reply') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': 'direct answer'},
            },
          ],
        }),
      );
      await request.response.close();
      return;
    }
    request.response.headers.contentType = ContentType(
      'text',
      'event-stream',
      charset: 'utf-8',
    );
    request.response.write(
      fail
          ? 'event: error\ndata: {"message":"本地模拟失败"}\n\n'
          : 'event: final\ndata: ${jsonEncode({'thinking': '完成', if (positive.isNotEmpty) 'positive': positive, if (characters.isNotEmpty) 'characters': characters})}\n\n',
    );
    try {
      await request.response.close();
    } catch (_) {
      /* Cancelled client. */
    }
  }
}

Future<void> until(bool Function() condition) async {
  final limit = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(limit)) {
      fail('Timed out waiting for local assistant state');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppStores stores;
  late ProviderContainer c;
  late AssistantNotifier n;
  late HttpServer server;
  late _Session session;
  late HttpOverrides? originalHttp;
  CustomEndpoint? custom;
  final turns = <_Turn>[];
  final catalog = <TagEntry>[];
  final externalRequests = <String>[];
  final blockedForms = <String, Completer<void>>{};
  final unavailableForms = <String>{};
  Completer<void>? publicGate;
  Completer<void>? rulesGate;
  late Duration catalogLimit, preparationLimit;
  var publicReads = 0;
  var desktop = false;
  late final manual = decodeManual(
    File('assets/user_manual/docs-data.js').readAsStringSync(),
  );

  setUp(() async {
    originalHttp = HttpOverrides.current;
    HttpOverrides.global = _Http();
    turns.clear();
    desktop = false;
    catalog.clear();
    externalRequests.clear();
    blockedForms.clear();
    unavailableForms.clear();
    publicGate = null;
    rulesGate = null;
    catalogLimit = const Duration(seconds: 5);
    preparationLimit = const Duration(seconds: 30);
    publicReads = 0;
    custom = null;
    stores = AppStores.ephemeral();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      if (path.startsWith('/fixture-library/')) {
        final id = request.uri.pathSegments.last;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'name': id,
            'releaseId': 'v1',
            'characters': [
              {
                'id': id,
                'name': '星海',
                'formIds': [id],
              },
            ],
            'entries': [
              {'id': id, 'name': id},
            ],
          }),
        );
        await request.response.close();
        return;
      }
      if (path.startsWith('/api/forms/')) {
        final id = request.uri.pathSegments.last;
        externalRequests.add(id);
        await blockedForms[id]?.future;
        if (unavailableForms.contains(id)) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
        } else {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({'id': id, 'prompt': '$id outfit'}),
          );
        }
        await request.response.close();
        return;
      }
      if (request.uri.path == '/api/agent/channel') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      if (request.uri.path != '/api/agent/prompt/stream' &&
          request.uri.path != '/reply') {
        // Auxiliary tools/rules endpoints return empty local fixtures.
        if (request.method == 'GET') {
          request.response.headers.contentType = ContentType.json;
          request.response.write('{}');
          await request.response.close();
          return;
        }
      }
      final body =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      turns.add(_Turn(request, body));
    });
    session = _Session();
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWith((_) => desktop),
        manualQueryProvider.overrideWithValue(
          (q, {required extended, topic}) async => (
            hits: findManualArticles(
              q,
              manual,
              extended: extended,
              topic: topic,
            ),
            incomplete: false,
          ),
        ),
        tagLibraryProvider.overrideWith(_EmptyLibrary.new),
        publicTagsProvider.overrideWith((ref, cat) async {
          publicReads++;
          await publicGate?.future;
          return catalog.where((e) => e.category == cat).toList();
        }),
        botSessionProvider.overrideWith(() => session),
        backendBaseProvider.overrideWith(
          () => _Backend('http://127.0.0.1:${server.port}'),
        ),
        assistantEndpointProvider.overrideWith((_) => custom),
        assistantSettingsProvider.overrideWith(_Settings.new),
        rulesLibraryProvider.overrideWith(() => _Rules(rulesGate)),
        assistantPreparationLimitsProvider.overrideWith(
          (_) => (catalog: catalogLimit, total: preparationLimit),
        ),
      ],
    );
    await c.read(backendBaseProvider.future);
    await c.read(assistantSettingsProvider.future);
    n = c.read(assistantProvider.notifier);
  });

  tearDown(() async {
    n.stop();
    for (final gate in blockedForms.values) {
      if (!gate.isCompleted) gate.complete();
    }
    c.dispose();
    await server.close(force: true);
    await stores.flushForExit();
    await stores.desktopOutput.root.parent.delete(recursive: true);
    HttpOverrides.global = originalHttp;
  });

  Future<void> start() async {
    session.ready.complete(const BotSession(sessionId: 'local-only'));
    await n.submit('first');
    await until(() => turns.length == 1);
  }

  Future<List<OcSource>> selectExternal(List<String> names) async {
    final repo = c.read(ocRepositoryProvider);
    final sources = [
      for (final name in names)
        await repo.connect(
          Uri.parse('http://127.0.0.1:${server.port}/fixture-library/$name'),
        ),
    ];
    final order = [for (final source in sources) source.id];
    await c
        .read(assistantSettingsProvider.notifier)
        .patch(
          (s) => s.copyWith(
            sourceSelection: LibrarySelection(
              order: order,
              enabled: order.toSet(),
            ),
          ),
        );
    session.ready.complete(const BotSession(sessionId: 'local-only'));
    return c.read(ocSourcesProvider.future);
  }

  List<int> order() =>
      c.read(assistantProvider).history.map((s) => s.id).toList();
  Future<void> completeLast() async {
    await turns.last.finish();
    await until(() => !c.read(assistantProvider).running);
  }

  Future<void> slowCatalog() async {
    desktop = true;
    c.invalidate(desktopModeProvider);
    session.ready.complete(const BotSession(sessionId: 'local-only'));
    publicGate = Completer<void>();
    await c
        .read(assistantSettingsProvider.notifier)
        .patch((s) => s.copyWith(libraryScope: LibraryScope.all));
  }

  group('Screenshot routing', () {
    const channel = MethodChannel('plana/proxy_assist');
    const screen = '权重转换\n图片元数据\n图片比对\nSD提示词\nNAI转换结果\n去除LoRA';
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final picture = img.encodePng(img.Image(width: 32, height: 16));
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test(
      'manual response followed by prompt extraction and creation preserves the drawing pipeline',
      () async {
        await slowCatalog();
        var scans = 0;
        messenger.setMockMethodCallHandler(channel, (_) async {
          scans++;
          return screen;
        });
        await n.submit('这个有什么用喵', image: picture);
        expect(
          c.read(assistantProvider).msgs.last.appHelp?.featureId,
          'weight-converter#convert-formats',
        );
        expect(turns, isEmpty);
        expect(publicReads, 0);
        publicGate!.complete();
        for (final request in ['帮我反推这张图片的提示词', '参考这张图帮我画一只小猫']) {
          final previous = turns.length;
          await n.submit(request, image: picture);
          await until(() => turns.length > previous);
          final body = turns.last.body;
          expect(body['user_request'], startsWith(request));
          expect(body['image_b64'], isNotEmpty);
          expect(body['history'].toString(), isNot(contains('权重转换')));
          expect(body['history'].toString(), isNot(contains('这个有什么用')));
          expect(c.read(assistantProvider).msgs.last.appHelp, isNull);
          await completeLast();
        }
        expect(turns, hasLength(2));
        expect(scans, 1);
        expect(publicReads, greaterThan(0));
      },
    );

    test(
      'a normal image or OCR timeout sends exactly one vision request and ignores late controls',
      () async {
        await slowCatalog();
        final gate = Completer<String>();
        var scans = 0;
        expect(c.read(helpTraceProvider), isNull);
        final log = c.read(helpTraceProvider.notifier)..enable(true);
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => ++scans == 1 ? 'sunset by the sea' : gate.future,
        );
        for (var i = 1; i <= 2; i++) {
          await n
              .submit('这个有什么用', image: picture)
              .timeout(const Duration(seconds: 5));
          await until(() => turns.length == i);
          expect(turns.last.body['image_b64'], isNotEmpty);
          expect(turns.last.body['user_request'], startsWith('这个有什么用'));
          expect(
            turns.last.body.toString(),
            isNot(contains('sunset by the sea')),
          );
          expect(c.read(assistantProvider).msgs.last.appHelp, isNull);
          if (i == 2) gate.complete(screen);
          await completeLast();
        }
        final entries = c.read(helpTraceProvider)!;
        expect(entries, hasLength(2));
        expect(entries.first, contains('识别控件超时'));
        expect(entries.last, contains('控件证据不足'));
        expect(entries, everyElement(contains('转普通识图')));
        expect(entries.join(), isNot(contains('sunset by the sea')));
        expect(entries.join(), isNot(contains('这个有什么用')));
        log.enable(false);
        expect(c.read(helpTraceProvider), isNull);
        expect(turns, hasLength(2));
        expect(scans, 2);
        expect(publicReads, 0);
        expect(
          c.read(assistantProvider).msgs.where((m) => m.appHelp != null),
          isEmpty,
        );
        publicGate!.complete();
      },
    );

    test(
      'ambiguous controls or failed OCR log only public IDs and outcome',
      () async {
        await slowCatalog();
        final log = c.read(helpTraceProvider.notifier)..enable(true);
        var scans = 0;
        messenger.setMockMethodCallHandler(channel, (_) async {
          switch (++scans) {
            case 1:
              return '$screen\n并排对照\n仅看差异词\nPRIVATE_OCR';
            case 2:
              return '';
            default:
              throw StateError('PRIVATE_ERROR');
          }
        });
        for (final status in ['多个界面无法区分', '未识别到文字', '识别控件失败']) {
          await n.submit('这个有什么用', image: picture);
          await until(() => turns.length == scans);
          await completeLast();
          final entry = c.read(helpTraceProvider)!.first;
          expect(entry, contains(status));
          expect(entry, isNot(contains('PRIVATE_')));
        }
        final conflict = c.read(helpTraceProvider)!.last;
        expect(conflict, contains('weight-converter#convert-formats'));
        expect(conflict, contains('image-compare#pick-pair'));
        expect(turns, hasLength(3));
        log.enable(false);
        publicGate!.complete();
      },
    );

    test(
      'stop during OCR cannot commit a reply or fall through to the agent',
      () async {
        await slowCatalog();
        final entered = Completer<void>();
        final lateResult = Completer<String>();
        messenger.setMockMethodCallHandler(channel, (_) {
          entered.complete();
          return lateResult.future;
        });
        final pending = n.submit('图里这个怎么用？', image: picture);
        await entered.future.timeout(const Duration(seconds: 2));
        n.stop();
        lateResult.complete(screen);
        await pending;
        expect(c.read(assistantProvider).msgs, isEmpty);
        expect(turns, isEmpty);
        publicGate!.complete();
      },
    );
  });

  test(
    'a visual purpose question sends the image without waiting for drawing libraries',
    () async {
      await slowCatalog();
      final picture = img.encodePng(img.Image(width: 32, height: 16));
      await n
          .submit('这个有什么用', image: picture)
          .timeout(const Duration(seconds: 2));
      await until(() => turns.isNotEmpty);
      expect(publicReads, 0);
      expect(turns.single.body['library_scope'], 'none');
      expect(turns.single.body['image_b64'], isNotEmpty);
      expect(c.read(assistantProvider).stage, '正在识图');
      expect(c.read(assistantProvider).msgs.last.appHelp, isNull);
      await completeLast();
      expect(
        c.read(assistantSettingsProvider).requireValue.libraryScope,
        LibraryScope.all,
      );
      publicGate!.complete();
      await n.submit('帮我画一张海边的图', image: picture);
      await until(() => turns.length == 2);
      expect(publicReads, 2);
      await completeLast();
    },
  );

  test(
    'subscription vision answers once with the attachment even when Bot authorization hangs',
    () async {
      desktop = true;
      c.invalidate(desktopModeProvider);
      custom = PlanEndpoint(_PlanStore(), (
        client: 'fixture',
        model: 'vision-test',
      ));
      c.invalidate(assistantEndpointProvider);
      await c
          .read(assistantSettingsProvider.notifier)
          .patch((s) => s.copyWith(libraryScope: LibraryScope.all));
      final picture = img.encodePng(img.Image(width: 128, height: 48));
      final requests = <http.Request>[];
      await http.runWithClient(
        () async {
          await n
              .submit('这个有什么用', image: picture)
              .timeout(const Duration(seconds: 2));
          await until(() => !c.read(assistantProvider).running);
        },
        () => MockClient((request) async {
          requests.add(request);
          return http.Response(
            'data: {"type":"response.output_text.delta","delta":"A converter."}\n\n'
            'data: {"type":"response.completed","response":{"status":"completed"}}\n\n',
            200,
          );
        }),
      );
      final reply = c.read(assistantProvider).msgs.last;
      expect(reply.text, 'A converter.');
      expect(reply.draw, isNull);
      expect(session.ready.isCompleted, isFalse);
      expect(publicReads, 0);
      expect(requests.single.url.path, endsWith('/responses'));
      final body = jsonDecode(utf8.decode(requests.single.bodyBytes));
      final parts = body['input'].last['content'] as List;
      expect(
        parts.singleWhere((p) => p['type'] == 'input_text')['text'],
        contains('这个有什么用'),
      );
      expect(
        parts.singleWhere((p) => p['type'] == 'input_image')['image_url'],
        startsWith('data:image/'),
      );
      expect(turns, isEmpty);
    },
  );

  test(
    'a slow public catalog cannot hang a creative turn or redispatch it',
    () async {
      await slowCatalog();
      catalogLimit = const Duration(milliseconds: 120);
      final sending = n.submit('帮我画一个海边的角色');
      await until(() => publicReads == 2);
      expect(c.read(assistantProvider).stage, '读取公共资料库');
      expect(turns, isEmpty);
      await sending.timeout(const Duration(seconds: 2));
      await until(() => turns.isNotEmpty);
      expect(turns.single.body['library_scope'], 'none');
      publicGate!.complete();
      await completeLast();
      expect(n.exportTrace(), contains('skip_catalog'));
      expect(turns, hasLength(1));
      expect(
        c.read(assistantSettingsProvider).requireValue.libraryScope,
        LibraryScope.all,
      );
    },
  );

  test(
    'stop releases pending preparation and late results never send',
    () async {
      await slowCatalog();
      final sending = n.submit('帮我画一个角色');
      await until(() => publicReads == 2);
      n.stop();
      await sending.timeout(const Duration(seconds: 1));
      expect(c.read(assistantProvider).running, isFalse);
      expect(turns, isEmpty);
      final image = img.encodePng(img.Image(width: 6, height: 4));
      await n.submit('这个是干嘛的喵？', image: image);
      await until(() => turns.isNotEmpty);
      publicGate!.complete();
      await completeLast();
      expect(turns, hasLength(1));
      expect(turns.single.body['image_b64'], isNotEmpty);
      expect(c.read(assistantProvider).msgs.last.role, MsgRole.ai);
    },
  );

  test(
    'a required preset timeout keeps the original image for a single retry',
    () async {
      await slowCatalog();
      rulesGate = Completer<void>();
      preparationLimit = const Duration(milliseconds: 160);
      final image = img.encodePng(img.Image(width: 6, height: 6));
      final sending = n.submit('这个有什么用喵？', image: image);
      await until(() => c.read(assistantProvider).stage == '读取规则预设');
      await sending.timeout(const Duration(seconds: 2));
      final failed = c.read(assistantProvider);
      expect(failed.running, isFalse);
      expect(failed.msgs.first.imageHashes, hasLength(1));
      expect(failed.msgs.last.role, MsgRole.error);
      expect(failed.msgs.last.text, contains('读取规则预设超时'));
      expect(failed.msgs.last.text, contains('尚未发送'));
      expect(turns, isEmpty);
      rulesGate!.complete();
      await c.read(rulesLibraryProvider.future);
      expect(turns, isEmpty);
      await n.retryLast();
      await until(() => turns.isNotEmpty);
      expect(turns.single.body['image_b64'], isNotEmpty);
      expect(
        c.read(assistantProvider).msgs.single.imageHashes,
        failed.msgs.first.imageHashes,
      );
      await completeLast();
      expect(turns, hasLength(1));
      expect(c.read(assistantProvider).msgs.last.role, MsgRole.ai);
    },
  );

  test('desktop screenshot help stays out of the next creative turn', () async {
    desktop = true;
    c.invalidate(desktopModeProvider);
    session.ready.complete(const BotSession(sessionId: 'local-only'));
    const opening = '帮我生成一个海边的提示词';
    await n.submit(opening);
    await until(() => turns.length == 1);
    await completeLast();
    const question = '创作页喵，就是这种提示词喵，芯片布局，或者标签布局喵？';
    final image = img.encodePng(img.Image(width: 8, height: 12));
    await n.submit(question, image: image);
    expect(c.read(assistantProvider).msgs.last.text, contains('标签图标'));
    await n.submit('灵感工坊的星座牌有什么用喵？');
    expect(c.read(assistantProvider).msgs.last.text, contains('画面构思'));
    expect(turns, hasLength(1));
    const edit = '能不能帮猫猫修改一下衣服？';
    await n.submit(edit);
    await until(() => turns.length == 2);
    final body = turns.last.body;
    expect(body['user_request'], startsWith(edit));
    expect(body['history'].toString(), contains(opening));
    expect(body['history'].toString(), isNot(contains(question)));
    expect(body['history'].toString(), isNot(contains('星座牌')));
    expect(body['history'].toString(), isNot(contains('标签图标')));
    expect(body.containsKey('image_b64'), isFalse);
    await completeLast();
    await n.submit('怎么开启自动保存？');
    expect(c.read(assistantProvider).msgs.last.text, contains('作品文件夹'));
    expect(turns, hasLength(2));
  });

  test(
    'a failed source is skipped for both reads and retried next turn',
    () async {
      await selectExternal(['broken', 'usable']);
      unavailableForms.add('broken');
      await n.submit('帮我画星海');
      await until(() => turns.length == 1);
      expect(turns.single.body['web_ocs'].single['tag_group'], 'usable outfit');
      expect(externalRequests, unorderedEquals(['broken', 'usable']));
      await completeLast();
      expect(n.exportTrace(), contains('skip_external_oc'));
      expect(
        c.read(assistantSettingsProvider).requireValue.libraries.enabled,
        hasLength(2),
      );
      unavailableForms.clear();
      await n.submit('再画一次星海');
      await until(() => turns.length == 2);
      expect(turns.last.body['web_ocs'].single['tag_group'], 'broken outfit');
      expect(externalRequests.where((id) => id == 'broken'), hasLength(2));
      await completeLast();
    },
  );

  test(
    'stalled sources do not serialize requests or redispatch late answers',
    () async {
      final sources = await selectExternal(['a', 'b', 'c']);
      catalogLimit = const Duration(milliseconds: 500);
      final gate = Completer<void>();
      blockedForms.addAll({'a': gate, 'b': gate});
      final sending = n.submit('帮我画星海');
      await until(() => externalRequests.contains('c'));
      expect(c.read(assistantProvider).stage, '读取外部角色库');
      expect(turns, isEmpty);
      await sending.timeout(const Duration(seconds: 2));
      await until(() => turns.length == 1);
      expect(turns.single.body['web_ocs'].single['tag_group'], 'c outfit');
      await completeLast();
      expect('skip_external_oc'.allMatches(n.exportTrace()), hasLength(2));
      gate.complete();
      // Wait for the real shared repository to finish caching both late reads.
      final repo = c.read(ocRepositoryProvider);
      for (final source in sources) {
        await repo.referenceEntries(source);
      }
      expect(turns, hasLength(1));
      expect(externalRequests, unorderedEquals(['a', 'b', 'c']));
      await n.submit('再画星海');
      await until(() => turns.length == 2);
      expect(turns.last.body['web_ocs'].single['tag_group'], 'a outfit');
      await completeLast();
    },
  );

  test(
    'an unavailable external-only legacy snapshot sends no extra sources',
    () async {
      await selectExternal(['offline']);
      unavailableForms.add('offline');
      await n.submit('画一个花园');
      await until(() => turns.length == 1);
      expect(externalRequests, ['offline']);
      expect(turns.single.body['library_scope'], 'none');
      expect(turns.single.body['web_ocs'], isEmpty);
      expect(publicReads, 0);
      await completeLast();
      expect(c.read(assistantProvider).msgs.last.role, MsgRole.ai);
    },
  );

  test(
    'stop during an external read never dispatches when the library returns',
    () async {
      final sources = await selectExternal(['slow']);
      final gate = blockedForms['slow'] = Completer<void>();
      final sending = n.submit('画星海');
      await until(() => externalRequests.isNotEmpty);
      n.stop();
      await sending.timeout(const Duration(seconds: 1));
      expect(c.read(assistantProvider).running, isFalse);
      gate.complete();
      await c.read(ocRepositoryProvider).referenceEntries(sources.single);
      expect(turns, isEmpty);
    },
  );

  test(
    'legacy lookups honor external priority, source removal and paused choices on each send',
    () async {
      final file = File(
        '${stores.prefs.supportDirectory.path}/assistant-fixture.json',
      );
      final evening = File.fromUri(file.uri.resolve('evening.png'));
      await evening.writeAsBytes(
        img.encodePng(img.Image(width: 8, height: 12)),
      );
      await file.writeAsString(
        jsonEncode({
          'characters': [
            {
              'name': '星海',
              'forms': [
                {
                  'name': '日常',
                  'prompt': 'external costume',
                  'image': 'day.png',
                },
                {
                  'name': '礼服',
                  'prompt': 'evening dress',
                  'image': 'evening.png',
                },
              ],
            },
          ],
        }),
      );
      final source = await c.read(ocRepositoryProvider).connect(file.uri);
      catalog.add(
        const TagEntry(
          id: 'pubStar',
          publicId: 'C1',
          name: '星海',
          category: TagCategory.character,
          positive: 'public costume',
          previews: ['https://art.invalid/public-star.png'],
        ),
      );
      final prefs = c.read(assistantSettingsProvider.notifier);
      final config = LibrarySelection(
        order: [source.id, LibrarySelection.public, LibrarySelection.local],
        enabled: {source.id, LibrarySelection.public},
      );
      await prefs.patch((s) => s.copyWith(sourceSelection: config));
      await start();
      expect(
        turns.single.body['web_ocs'].first['tag_group'],
        'external costume',
      );
      expect(turns.single.body['library_scope'], 'local');
      await turns.last.finish(
        characters: const [
          {'name': '星海', 'positive': 'evening dress, waving'},
        ],
      );
      await until(() => !c.read(assistantProvider).running);
      final external = c.read(generateProvider).characters.single;
      expect(external.source, startsWith('ext:${source.id}:'));
      final cover = await c.read(
        characterLibraryCoverProvider(external).future,
      );
      expect(cover, evening.path);
      await prefs.patch(
        (s) => s.copyWith(
          sourceSelection: config.withOrder([
            LibrarySelection.public,
            source.id,
            LibrarySelection.local,
          ]),
        ),
      );
      await n.send('next');
      await until(() => turns.length == 2);
      expect(turns.last.body['web_ocs'].first['tag_group'], 'public costume');
      await turns.last.finish(
        characters: const [
          {'name': '星海', 'positive': 'waving, public costume'},
          {'name': '星海', 'positive': 'unrelated outfit'},
        ],
      );
      await until(() => !c.read(assistantProvider).running);
      final imported = c.read(generateProvider).characters;
      expect(imported.first.avatar, 'https://art.invalid/public-star.png');
      expect(imported.last.avatar, isNull);
      await prefs.patch(
        (s) => s.copyWith(sourceSelection: config.withPause(true)),
      );
      await n.send('paused');
      await until(() => turns.length == 3);
      expect(turns.last.body['web_ocs'], isEmpty);
      expect(turns.last.body['library_scope'], 'none');
      await completeLast();
      final available = c.read(ocSourcesProvider).requireValue;
      expect(available.single.id, source.id);
      await prefs.patch(
        (s) =>
            s.copyWith(sourceSelection: LibrarySelection(enabled: {source.id})),
      );
      FlutterSecureStorage.setMockInitialValues({});
      await c.read(ocRepositoryProvider).remove(source);
      expect(await c.read(ocSourcesProvider.future), isEmpty);
      expect(
        c.read(assistantSettingsProvider).requireValue.libraries.enabled,
        isEmpty,
      );
      await n.send('removed');
      await until(() => turns.length == 4);
      expect(turns.last.body['web_ocs'], isEmpty);
      expect(turns.last.body['library_scope'], 'none');
      await completeLast();
    },
  );

  test('legacy public lookups use only the locally filtered catalog', () async {
    catalog.addAll(const [
      TagEntry(
        id: 'remoteA',
        publicId: 'A1',
        category: TagCategory.artist,
        name: '作者画风',
        positive: 'retained brushwork',
        createdBy: 'author',
      ),
      TagEntry(
        id: 'remoteC',
        publicId: 'C1',
        category: TagCategory.character,
        name: '作者角色',
        positive: 'excluded costume',
        createdBy: 'author',
      ),
    ]);
    await c
        .read(assistantSettingsProvider.notifier)
        .patch((s) => s.copyWith(libraryScope: LibraryScope.all));
    const byAuthor = PublicTagRule(authors: {'author': {}});
    final blocks = c.read(publicTagBlocksProvider.notifier);
    await blocks.save({TagCategory.character: byAuthor});
    expect(
      (await c.read(assistantSettingsProvider.future)).libraryScope,
      LibraryScope.all,
    );
    expect(await c.read(publicTagsProvider(TagCategory.artist).future), [
      catalog.first,
    ]);
    await start();
    final request = turns.single.body;
    await completeLast();
    expect(request['library_scope'], 'local');
    expect(request['web_ocs'], isEmpty);
    expect((request['web_artists'] as List).single['id'], 'A1');
    expect(jsonEncode(request), isNot(contains('excluded costume')));

    await blocks.save({
      TagCategory.character: byAuthor,
      TagCategory.artist: byAuthor,
    });
    await n.send('second');
    await until(() => turns.length == 2);
    await completeLast();
    expect(turns.last.body['library_scope'], 'none');
    expect(turns.last.body['web_artists'], isEmpty);
    expect(turns.last.body['web_ocs'], isEmpty);
  });

  test(
    'clearing archived chats keeps the current agy session until deleted',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      await start();
      await completeLast();
      final archived = order().single;
      n.archiveCurrent();
      await n.send('keep this chat');
      await until(() => turns.length == 2);
      await completeLast();
      final current = c.read(assistantProvider).currentSession!.id;
      const owner = 'test-owner';
      const first = '10000000-1234-4321-8888-123456789012';
      const second = '20000000-1234-4321-8888-123456789012';
      final links = c.read(agyClientProvider).links!;
      await links.connect(owner);
      await links.track(owner, archived, first);
      await links.track(owner, current, second);
      final resume = (id: second, digest: 'b' * 64);
      await links.remember(owner, current, resume);

      n.clearSessions();
      expect(order(), [current]);
      expect(await links.pending(owner, {}), {first});
      expect(await links.take(owner, current), resume);
      n.deleteSession(current);
      expect(order(), isEmpty);
      expect(await links.pending(owner, {}), {first, second});
    },
  );

  test(
    'opening and renaming preserve order; pin and accepted turns order each group',
    () async {
      await start();
      await completeLast();
      final first = c.read(assistantProvider).currentSession!.id;
      n.archiveCurrent();
      await n.send('second session');
      await until(() => turns.length == 2);
      await completeLast();
      final second = c.read(assistantProvider).currentSession!.id;
      n.archiveCurrent();
      await n.send('third session');
      await until(() => turns.length == 3);
      await completeLast();
      final third = c.read(assistantProvider).currentSession!.id;
      expect(order(), [third, second, first]);
      for (final id in [first, second, third, first]) {
        n.openSession(id);
        expect(order(), [third, second, first]);
      }
      n.renameSession(first, '  custom title  ');
      expect(c.read(assistantProvider).conversationTitle, 'custom title');
      expect(order(), [third, second, first]);
      n.toggleSessionPin(first);
      n.toggleSessionPin(second);
      expect(order(), [second, first, third]);
      n.openSession(third);
      await n.send('ordinary latest');
      await until(() => turns.length == 4);
      expect(order(), [second, first, third]);
      await completeLast();
      n.openSession(first);
      await n.send('pinned latest');
      await until(() => turns.length == 5);
      expect(order(), [first, second, third]);
      await completeLast();
      expect(c.read(assistantProvider).conversationTitle, 'custom title');
      n.toggleSessionPin(first);
      expect(order(), [second, first, third]);
      n.openSession(second);
      expect(order(), [second, first, third]);
      n.deleteSession(second);
      expect(order(), [first, third]);
      expect(c.read(assistantProvider).msgs, isEmpty);
    },
  );

  test(
    'temporary text, traces and attachments stay in memory and vanish on leaving',
    () async {
      await start();
      await completeLast();
      final saved = c.read(assistantProvider).currentSession!.id;
      n.archiveCurrent();
      n.setTemporary(true);
      final image = Uint8List.fromList(
        img.encodePng(img.Image(width: 8, height: 8)),
      );
      await n.send('temporary private turn', images: [image]);
      await until(() => turns.length == 2);
      final hash = c.read(assistantProvider).msgs.first.imageHashes.single;
      expect(await stores.assistant.image(hash), image);
      await completeLast();
      expect(n.traceCount, 1);
      n.setTemporary(
        false,
      ); // Cannot save a conversation that started temporary.
      expect(c.read(assistantProvider).temporary, isTrue);
      expect(order(), [saved]);
      await stores.flushForExit();
      final dir = Directory(
        '${stores.desktopOutput.root.parent.path}/assistant',
      );
      final disk = await File('${dir.path}/sessions.json').readAsString();
      expect(disk, isNot(contains('temporary private turn')));
      expect(disk, isNot(contains(hash)));
      expect((jsonDecode(disk) as Map)['current'], isEmpty);
      expect(
        await File('${dir.path}/traces.json').readAsString(),
        isNot(contains('temporary private turn')),
      );
      expect(await stores.assistant.liveRefs(), isNot(contains(hash)));
      n.openSession(saved);
      expect(c.read(assistantProvider).temporary, isFalse);
      expect(c.read(assistantProvider).msgs.first.text, 'first');
      expect(order(), [saved]);
      expect(await stores.assistant.image(hash), isNull);
      n.archiveCurrent();
      expect(c.read(assistantProvider).temporary, isFalse);
    },
  );

  test(
    'leaving a running temporary turn discards late replies and queued chat',
    () async {
      await start();
      await completeLast();
      final saved = c.read(assistantProvider).currentSession!.id;
      n.archiveCurrent();
      n.setTemporary(true);
      await n.send('temporary running');
      await until(() => turns.length == 2);
      await n.submit('temporary queue');
      n.openSession(saved);
      await turns.last.finish(positive: 'discarded');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(order(), [saved]);
      expect(c.read(assistantProvider).msgs, hasLength(2));
      expect(c.read(assistantProvider).queue, isEmpty);
      expect(c.read(assistantProvider).temporary, isFalse);
      expect(n.traceCount, 0);
    },
  );

  test(
    'FIFO accepts once; queued ID becomes user ID; no second request until done',
    () async {
      await start();
      var accepted = 0;
      await n.submit('second', onAccepted: () => accepted++);
      await n.submit('third', onAccepted: () => accepted++);
      final ids = c.read(assistantProvider).queue.map((q) => q.id).toList();
      expect(accepted, 2);
      expect(turns, hasLength(1));
      await turns.first.finish();
      await until(() => turns.length == 2);
      expect(turns[1].body['user_request'].split('\n\n').first, 'second');
      expect(c.read(assistantProvider).msgs.last.id, ids[0]);
      await turns[1].finish();
      await until(() => turns.length == 3);
      expect(turns[2].body['user_request'].split('\n\n').first, 'third');
      expect(c.read(assistantProvider).msgs.last.id, ids[1]);
      await turns[2].finish();
      await until(() => !c.read(assistantProvider).running);
      expect(c.read(assistantProvider).queue, isEmpty);
      expect(c.read(assistantProvider).msgs.map((m) => m.role), [
        MsgRole.user,
        MsgRole.ai,
        MsgRole.user,
        MsgRole.ai,
        MsgRole.user,
        MsgRole.ai,
      ]);
    },
  );

  test(
    'custom route queues all images and exports no request header credentials',
    () async {
      custom = CustomEndpoint(
        id: 'local',
        name: 'test',
        format: AgentApiFormat.openai,
        baseUrl: 'http://127.0.0.1:${server.port}',
        apiPath: '/reply',
        apiKey: 'only-test-key',
        model: 'test-model',
        headers: {'X-Private': 'only-test-header'},
      );
      c.invalidate(assistantEndpointProvider);
      await start();
      final images = [
        for (var i = 0; i < 2; i++)
          Uint8List.fromList(img.encodePng(img.Image(width: i + 3, height: 4))),
      ];
      await n.submit('multiple direct', images: images);
      await turns.first.finish();
      await until(() => turns.length == 2);
      final messages = turns[1].body['messages'] as List;
      final parts = (messages.last as Map)['content'] as List;
      expect(parts.where((p) => p['type'] == 'image_url'), hasLength(2));
      expect(turns[1].request.headers.value('X-Private'), 'only-test-header');
      await turns[1].finish();
      await until(() => !c.read(assistantProvider).running);
      await stores.assistant.idle;
      final log = n.exportTrace();
      expect(log, isNot(contains('only-test-key')));
      expect(log, isNot(contains('only-test-header')));
      for (final bytes in images) {
        expect(log, isNot(contains(base64Encode(bytes))));
      }
      final traceFile = File(
        '${stores.desktopOutput.root.parent.path}/assistant/traces.json',
      );
      final saved = await traceFile.readAsString();
      expect(saved, isNot(contains('only-test-header')));
    },
  );

  test(
    'attachment storage failure keeps queued bytes and resumes after repair',
    () async {
      await start();
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 3, height: 4)),
      );
      final hash = await stores.blobs.hashOf(bytes);
      final blocker = Directory(
        '${stores.desktopOutput.root.parent.path}/blobs/$hash.bin',
      );
      await blocker.create(recursive: true);
      await n.submit('retry attachment', images: [bytes]);
      final id = c.read(assistantProvider).queue.single.id;
      await turns.first.finish();
      await until(
        () => c.read(assistantProvider).msgs.last.role == MsgRole.error,
      );
      expect(c.read(assistantProvider).queue.single.id, id);
      expect(c.read(assistantProvider).queue.single.images.single, bytes);
      expect(turns, hasLength(1));
      await blocker.delete();
      await n.resumeQueue();
      await until(() => turns.length == 2);
      expect(c.read(assistantProvider).msgs.last.id, id);
      expect(await stores.assistant.image(hash), bytes);
      await turns[1].finish();
      await until(() => !c.read(assistantProvider).running);
    },
  );

  test(
    'stopping restores only the active question and its original attachment',
    () async {
      await start();
      await completeLast();
      final before = c
          .read(assistantProvider)
          .msgs
          .map((msg) => msg.id)
          .toList();
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 3, height: 4)),
      );
      await n.submit('edit this question', images: [bytes]);
      await until(() => turns.length == 2);
      await n.submit('queued follow-up');
      final ask = n.stopAndRestore();
      expect(ask?.text, 'edit this question');
      expect(ask?.images.single, orderedEquals(bytes));
      expect(c.read(assistantProvider).msgs.map((msg) => msg.id), before);
      expect(c.read(assistantProvider).queue.single.text, 'queued follow-up');
      expect(n.stopAndRestore(), isNull);
      await turns.last.finish(positive: 'ignored after cancellation');
      expect(c.read(assistantProvider).msgs.map((msg) => msg.id), before);
    },
  );

  for (final fail in [false, true]) {
    test(
      'stop/error pauses remaining queue; resume exactly once, error=$fail',
      () async {
        await start();
        await n.submit('waiting');
        final id = c.read(assistantProvider).queue.single.id;
        if (fail) {
          await turns.first.finish(fail: true);
          await until(() => !c.read(assistantProvider).running);
        } else {
          n.stop();
          await turns.first.finish(positive: 'stale');
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(turns, hasLength(1));
        expect(c.read(assistantProvider).queue.single.id, id);
        await Future.wait([n.resumeQueue(), n.resumeQueue()]);
        await until(() => turns.length == 2);
        expect(c.read(assistantProvider).msgs.last.id, id);
        await turns[1].finish();
        await until(() => !c.read(assistantProvider).running);
        expect(c.read(assistantProvider).queue, isEmpty);
        expect(c.read(generateProvider).prompt, isNot('stale'));
      },
    );
  }

  for (final deleted in [false, true]) {
    test(
      'queued images and canvas snapshot survive edits and switching, deleted=$deleted',
      () async {
        await start();
        final canvases = c.read(canvasWorkspaceProvider.notifier);
        final a = canvases.create();
        c.read(generateProvider.notifier).setPrompts(positive: 'snapshot A');
        final images = [
          for (var i = 1; i <= 2; i++)
            Uint8List.fromList(
              img.encodePng(img.Image(width: i + 2, height: 3)),
            ),
        ];
        final originals = images.map((x) => Uint8List.fromList(x)).toList();
        await n.submit('compare', images: images, withCanvas: true);
        final q = c.read(assistantProvider).queue.single;
        images.first.fillRange(0, images.first.length, 0);
        expect(q.images.first, originals.first);
        expect(() => q.images.first[0] = 1, throwsUnsupportedError);
        expect(() => q.images.add(originals.first), throwsUnsupportedError);
        final b = canvases.create();
        c.read(generateProvider.notifier).setPrompts(positive: 'untouched B');
        if (deleted) canvases.remove(a);
        await turns.first.finish();
        await until(() => turns.length == 2);
        expect(turns[1].body['current_positive'], contains('snapshot A'));
        expect(turns[1].body['user_request'], contains('#1 至 #2'));
        final msg = c.read(assistantProvider).msgs.last;
        expect(msg.imageHashes, hasLength(2));
        for (var i = 0; i < 2; i++) {
          expect(
            await stores.assistant.image(msg.imageHashes[i]),
            originals[i],
          );
        }
        await turns[1].finish(positive: 'result for A');
        await until(() => !c.read(assistantProvider).running);
        expect(c.read(canvasWorkspaceProvider).activeId, b);
        expect(c.read(generateProvider).prompt, 'untouched B');
        if (deleted) {
          expect(c.read(canvasWorkspaceProvider).find(a), isNull);
        } else {
          expect(
            c
                .read(canvasWorkspaceProvider)
                .find(a)!
                .prompts
                .sections
                .last
                .positive,
            'result for A',
          );
        }
      },
    );
  }

  test(
    'cancel during authorization invalidates old attempt and permits resume',
    () async {
      final preparing = n.send('cancel first');
      await n.submit('keep second');
      n.stop();
      session.ready.complete(const BotSession(sessionId: 'local-only'));
      await preparing;
      expect(turns, isEmpty);
      expect(c.read(assistantProvider).msgs, isEmpty);
      await n.resumeQueue();
      await until(() => turns.isNotEmpty);
      expect(
        turns.single.body['user_request'].split('\n\n').first,
        'keep second',
      );
      await turns.single.finish();
      await until(() => !c.read(assistantProvider).running);
    },
  );

  test(
    'cancel preparing queue head cannot resurrect it after authorization',
    () async {
      final preparing = n.send('cancel first');
      await n.submit('cancel queued');
      final id = c.read(assistantProvider).queue.single.id;
      n.stop();
      final draining = n.resumeQueue();
      n.unqueue(id);
      session.ready.complete(const BotSession(sessionId: 'local-only'));
      await Future.wait([preparing, draining]);
      expect(turns, isEmpty);
      expect(c.read(assistantProvider).queue, isEmpty);
      expect(c.read(assistantProvider).msgs, isEmpty);
    },
  );

  test(
    'new session while preparing discards old queue and old async callbacks',
    () async {
      final preparing = n.send('old');
      await n.submit('old queued');
      n.archiveCurrent();
      session.ready.complete(const BotSession(sessionId: 'local-only'));
      await preparing;
      expect(c.read(assistantProvider).queue, isEmpty);
      expect(c.read(assistantProvider).msgs, isEmpty);
      expect(turns, isEmpty);
      await n.send('new');
      await until(() => turns.isNotEmpty);
      expect(turns.single.body['user_request'].split('\n\n').first, 'new');
      await turns.single.finish();
      await until(() => !c.read(assistantProvider).running);
    },
  );

  test(
    'opening history cancels running request and never migrates queued messages',
    () async {
      await start();
      await turns.first.finish();
      await until(() => !c.read(assistantProvider).running);
      n.archiveCurrent();
      final id = c.read(assistantProvider).sessions.single.id;
      await n.send('second session');
      await until(() => turns.length == 2);
      await n.submit('never migrate');
      n.openSession(id);
      await turns[1].finish(positive: 'stale');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(c.read(assistantProvider).queue, isEmpty);
      expect(c.read(assistantProvider).msgs.first.text, 'first');
      expect(c.read(assistantProvider).msgs, hasLength(2));
      expect(c.read(assistantProvider).running, isFalse);
    },
  );

  test(
    'invalid enqueue leaves running turn, queue and acceptance untouched',
    () async {
      await start();
      var accepted = false;
      await expectLater(
        n.submit(
          'bad',
          images: [Uint8List(0)],
          onAccepted: () => accepted = true,
        ),
        throwsStateError,
      );
      expect(accepted, isFalse);
      expect(c.read(assistantProvider).queue, isEmpty);
      expect(c.read(assistantProvider).running, isTrue);
      await turns.first.finish();
      await until(() => !c.read(assistantProvider).running);
    },
  );
}
