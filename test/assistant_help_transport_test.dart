import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/net/backend_config.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/app_help_trace.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/assistant/custom_endpoint.dart';
import 'package:plana_app/features/profile/manual/manual_search.dart';
import 'package:plana_app/features/profile/widgets/settings_anchor.dart';

class _Session extends BotSessionNotifier {
  @override
  Future<BotSession?> build() async => const BotSession(sessionId: 'fixture');
}

class _Backend extends BackendBaseNotifier {
  @override
  Future<String> build() async => 'https://channel.invalid';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer c;
  final requests = <http.Request>[];
  setUp(() async {
    requests.clear();
    FlutterSecureStorage.setMockInitialValues({});
    final stores = AppStores.ephemeral();
    c = ProviderContainer(
      overrides: [
        botSessionProvider.overrideWith(_Session.new),
        backendBaseProvider.overrideWith(_Backend.new),
        desktopModeProvider.overrideWithValue(true),
        appStoresProvider.overrideWithValue(stores),
        themeInitProvider.overrideWithValue(const ThemeSettings()),
        manualQueryProvider.overrideWithValue(
          (q, {required extended, topic}) async =>
              (hits: <ManualHit>[], incomplete: false),
        ),
      ],
    );
    addTearDown(() async {
      c.dispose();
      await stores.flushForExit();
      await stores.desktopOutput.root.parent.delete(recursive: true);
    });

    await c.read(assistantSettingsProvider.future);
  });

  test(
    'Plana channel receives only the current question and verifies its suggestion locally',
    () async {
      final a = c.read(assistantProvider.notifier);
      await c.read(assistantModelPrefProvider.notifier).set('text-fixture');
      await http.runWithClient(
        () async {
          await a.submit('查设置 工具箱');
          expect(requests, isEmpty);
          const q = '查设置 标题左边那排小图标里的小锤子怎么藏起来';
          await a.submit(q);
          final req = requests.single;
          expect(
            req.url.toString(),
            'https://channel.invalid/api/agent/channel',
          );
          final body = jsonDecode(utf8.decode(req.bodyBytes));
          expect(body['model'], 'text-fixture');
          expect(body['history'], isEmpty);
          expect(body['messages'], [
            {'role': 'user', 'content': q},
          ]);
          expect(body['system'], isNot(contains('nai_draw')));
          final result = c.read(assistantProvider).msgs.last;
          expect(result.appHelp?.matched, isTrue, reason: result.text);
          expect(result.appHelp?.setting, SettingId.showTools);
          expect(result.appHelp?.change, isNull);
        },
        () => MockClient((request) async {
          requests.add(request);
          final payload = jsonEncode({'text': '{"setting":"showTools"}'});
          return http.Response(
            'event: final\ndata: $payload\n\n',
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }),
      );
    },
  );

  test(
    'experimental help keeps the same text turn, refuses to answer without local verification',
    () async {
      final a = c.read(assistantProvider.notifier);
      await c.read(assistantModelPrefProvider.notifier).set('text-fixture');
      await c
          .read(assistantSettingsProvider.notifier)
          .patch(
            (s) =>
                s.copyWith(helpMode: AppHelpMode.aiFirst, autoGenerate: true),
          );
      const q = '图片比对有什么用？';
      final replies = [
        '{"name":"search_features","arguments":{"query":"图片比对"}}',
        '{"sources":[1],"answer":"图片比对能让你并排查看两张原图。"}',
      ];
      await http.runWithClient(
        () async {
          await a.submit(q);
          expect(requests, hasLength(2));
          expect(
            jsonDecode(utf8.decode(requests.first.bodyBytes))['system'],
            contains('并排查看两张原图'),
          );
          final ids = <String>{};
          for (final request in requests) {
            final payload = jsonDecode(utf8.decode(request.bodyBytes));
            ids.add(payload['turn_id']);
            expect(payload['messages'], [
              {'role': 'user', 'content': q},
            ]);
            expect(payload['history'], isEmpty);
            expect(payload['system'], isNot(contains('nai_draw')));
            expect(payload['model'], 'text-fixture');
          }
          expect(ids, hasLength(1));
          final result = c.read(assistantProvider).msgs.last;
          expect(result.text, contains('没查到'));
          expect(result.appHelp!.articles, isEmpty);
          expect(result.draw, isNull);
        },
        () => MockClient((req) async {
          final value = replies[requests.length];
          requests.add(req);
          final data = jsonEncode({'text': value});
          return http.Response(
            'event: final\ndata: $data\n\n',
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }),
      );
    },
  );

  group('AI-first transport errors', () {
    const question = '目前plana支持上传自己的图片做app背景吗喵？';
    const private = 'DO_NOT_DISPLAY_FIXTURE';
    http.Response streamFrame(String name, Map<String, Object> data) =>
        http.Response(
          'event: $name\ndata: ${jsonEncode(data)}\n\n',
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );

    setUp(() async {
      await c.read(assistantModelPrefProvider.notifier).set('text-fixture');
      await c
          .read(assistantSettingsProvider.notifier)
          .patch(
            (s) =>
                s.copyWith(helpMode: AppHelpMode.aiFirst, autoGenerate: true),
          );
      c.read(helpTraceProvider.notifier).enable(true);
    });

    Future<String> simulate(
      http.Response Function() reply, {
      int count = 1,
    }) async {
      await http.runWithClient(
        () => c.read(assistantProvider.notifier).submit(question),
        () => MockClient((req) async {
          requests.add(req);
          return reply();
        }),
      );
      final state = c.read(assistantProvider);
      expect(state.running, isFalse);
      final result = state.msgs.last;
      expect(result.appHelp!.matched, isFalse);
      expect(result.appHelp!.change, isNull);
      expect(result.draw, isNull);
      expect(result.text, isNot(contains(private)));
      expect(result.text, isNot(contains('没查到')));
      expect(requests, hasLength(count));
      final trace = c.read(helpTraceProvider)!.single;
      expect(trace, contains('AI 查询 $count 次'));
      expect(trace, isNot(contains(private)));
      return result.text;
    }

    test('Plana 200 followed by 429 SSE stops on the first error', () async {
      final result = await simulate(
        () => streamFrame('error', {
          'status': 429,
          'code': 'upstream',
          'message': private,
        }),
      );
      expect(result, contains('Plana 后端'));
      expect(result, contains('限流（429）'));
      expect(result, isNot(contains('订阅')));
      expect(result, isNot(contains('API')));
      expect(c.read(helpTraceProvider)!.single, contains('限流'));
      expect(requests.single.url.host, 'channel.invalid');
    });

    test(
      'Plana 200 followed by 402 reports the channel without guessing a cause',
      () async {
        final result = await simulate(
          () => streamFrame('error', {
            'status': 402,
            'code': 'upstream',
            'message': private,
          }),
        );
        expect(result, contains('Plana 后端'));
        expect(result, contains('402'));
        expect(result, isNot(contains(RegExp('限流|欠费|余额|订阅|API'))));
        expect(c.read(helpTraceProvider)!.single, contains('402'));
      },
    );

    test(
      'a rate limit on a second lookup is terminal without failover',
      () async {
        final result = await simulate(
          () => requests.length == 1
              ? streamFrame('final', {
                  'text': '{"name":"search_manual","arguments":{"query":"外观"}}',
                })
              : http.Response(private, 429),
          count: 2,
        );
        expect(
          requests.every((req) => req.url.host == 'channel.invalid'),
          isTrue,
        );
        expect(result, contains('限流（429）'));
      },
    );

    for (final (label, expected, run)
        in <(String, String, http.Response Function())>[
          (
            'Plana timeout event',
            '超时',
            () => streamFrame('error', {'code': 'timeout', 'message': private}),
          ),
          ('Plana HTTP timeout', '超时', () => http.Response(private, 504)),
          ('Plana slow headers', '超时', () => throw TimeoutException(private)),
          (
            'Plana refused connection',
            '网络连接异常',
            () => throw const SocketException(private),
          ),
          (
            'Plana proxy transport',
            '网络连接异常',
            () => throw http.ClientException(private),
          ),
          ('Plana authorization', '权限', () => http.Response(private, 401)),
          ('Plana channel HTTP 402', '402', () => http.Response(private, 402)),
          ('Plana busy', '服务暂时不可用', () => http.Response(private, 503)),
          ('Plana truncated stream', '没有返回完整回答', () => http.Response('', 200)),
          (
            'Plana empty reply',
            '没有返回完整回答',
            () => streamFrame('final', {'text': ''}),
          ),
          (
            'Plana incomplete reply',
            '没有返回完整回答',
            () => streamFrame('final', {
              'text': '{"sources":[1],"answer":"$private',
            }),
          ),
        ]) {
      test(label, () async {
        final retryable = const {
          'Plana refused connection',
          'Plana proxy transport',
          'Plana busy',
        }.contains(label);
        final result = await simulate(run, count: retryable ? 2 : 1);
        if (retryable) {
          expect(requests.first.bodyBytes, requests.last.bodyBytes);
          expect(requests.last.url, requests.first.url);
        }
        expect(result, contains('Plana 后端'));
        expect(result, contains(expected));
        expect(result, isNot(contains('限流')));
      });
    }

    for (final (label, expected, run)
        in <(String, String, http.Response Function())>[
          ('custom API HTTP 429', '限流（429）', () => http.Response(private, 429)),
          ('custom API HTTP 402', '402', () => http.Response(private, 402)),
          (
            'custom API streamed limit',
            '限流',
            () => streamFrame('error', {
              'error': {'type': 'rate_limit_error', 'message': private},
            }),
          ),
          (
            'custom API slow headers',
            '超时',
            () => throw TimeoutException(private),
          ),
          (
            'custom API lost connection',
            '网络连接异常',
            () => throw http.ClientException(private),
          ),
        ]) {
      test(label, () async {
        const ep = CustomEndpoint(
          id: 'other',
          name: 'fixture',
          format: AgentApiFormat.openai,
          baseUrl: 'https://custom.invalid/v1',
          apiKey: 'fixture',
          model: 'model',
        );
        await c.read(customEndpointsProvider.future);
        await c.read(customEndpointsProvider.notifier).put(ep);
        await c
            .read(assistantModelPrefProvider.notifier)
            .set(customModelKey(ep.id, ep.model));
        final result = await simulate(
          run,
          count: label == 'custom API lost connection' ? 2 : 1,
        );
        expect(requests.map((r) => r.url.host), everyElement('custom.invalid'));
        expect(result, contains('自定义 API'));
        expect(result, contains(expected));
        expect(result, isNot(contains('Plana 后端')));
      });
    }
  });

  test(
    'Plana feature tool shares a turn ID, checks sources and sends no earlier turn',
    () async {
      final a = c.read(assistantProvider.notifier);
      await c.read(assistantModelPrefProvider.notifier).set('text-fixture');
      const q = 'Plana 有没有替换老照片里出图配方的工具喵？';
      await http.runWithClient(
        () async {
          await a.submit('查设置 文本分类');
          expect(requests, isEmpty);
          await a.submit(q);
          expect(
            requests,
            hasLength(2),
            reason: c.read(assistantProvider).msgs.last.text,
          );
          final bodies = requests
              .map((r) => jsonDecode(utf8.decode(r.bodyBytes)))
              .toList();
          for (final b in bodies) {
            expect(b['messages'], [
              {'role': 'user', 'content': q},
            ]);
            expect(b['model'], 'text-fixture');
            expect(b['history'], isEmpty);
            expect(b['system'], isNot(contains('查设置 文本分类')));
            expect(b['system'], isNot(contains('nai_draw')));
            expect(b['turn_id'], isNotEmpty);
          }
          expect(bodies.first['turn_id'], bodies.last['turn_id']);
          expect(bodies.last['system'], contains('写入元数据并导出'));
          // This fixture returns no local manual hits, even for a real topic.
          // Public examples and the model cannot substitute for a verified result.
          final result = c.read(assistantProvider).msgs.last;
          expect(result.appHelp?.articles, isEmpty);
          expect(result.text, contains('没查到'));
        },
        () => MockClient((r) async {
          requests.add(r);
          final payload = jsonEncode({
            'text': requests.length == 1
                ? '{"name":"search_features","arguments":{"query":"修改元数据"}}'
                : '{"sources":[1]}',
          });
          return http.Response(
            'event: final\ndata: $payload\n\n',
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }),
      );
    },
  );

  test(
    'a missing endpoint or image model cannot fall through to the text channel',
    () async {
      await http.runWithClient(
        () async {
          await c.read(customEndpointsProvider.future);
          for (final key in [
            'image:fixture',
            customModelKey('missing', 'model'),
          ]) {
            await c.read(assistantModelPrefProvider.notifier).set(key);
            await c.read(assistantProvider.notifier).submit('查设置 某个藏起来的小图标');
            expect(requests, isEmpty);
            expect(c.read(assistantProvider).msgs.last.text, contains('没查到'));
          }
        },
        () => MockClient((r) async {
          requests.add(r);
          return http.Response('', 403);
        }),
      );
    },
  );

  test(
    'a miss uses one isolated request on the selected text endpoint',
    () async {
      const ep = CustomEndpoint(
        id: 'match-test',
        name: 'Selection',
        format: AgentApiFormat.openai,
        baseUrl: 'https://match.invalid/v1',
        apiKey: 'fixture',
        model: 'local-test',
      );
      await c.read(customEndpointsProvider.future);
      await c.read(customEndpointsProvider.notifier).put(ep);
      await c
          .read(assistantModelPrefProvider.notifier)
          .set(customModelKey(ep.id, ep.model));
      final a = c.read(assistantProvider.notifier);
      var status = 200;
      await http.runWithClient(
        () async {
          const local = '图片元数据的设置在哪喵？';
          await a.submit(local);
          expect(
            c.read(assistantProvider).msgs.last.appHelp?.setting,
            SettingId.saveMeta,
          );
          expect(requests, isEmpty);

          const question = '查设置 能不能把文章里的一段词变成能收起来的标题';
          await a.submit(question);
          final request = requests.single;
          expect(request.url.host, 'match.invalid');
          final body = jsonDecode(utf8.decode(request.bodyBytes));
          expect(body['model'], ep.model);
          expect(body['stream'], isTrue);
          expect(body['messages'], hasLength(2));
          expect(body['messages'].first['role'], 'system');
          expect(body['messages'].last, {'role': 'user', 'content': question});
          expect(body.toString(), isNot(contains(local)));
          expect(body.toString(), isNot(contains('nai_draw')));
          final result = c.read(assistantProvider).msgs.last;
          expect(result.appHelp?.matched, isTrue, reason: result.text);
          expect(result.appHelp?.setting, SettingId.textCategories);
          expect(result.text, contains('关闭'));
          expect(result.appHelp?.change, isNull);

          status = 503;
          await c
              .read(assistantSettingsProvider.notifier)
              .patch((s) => s.copyWith(stream: false));
          await a.submit('查手册 怎么找到藏起来的小锤子');
          expect(requests, hasLength(3));
          expect(requests[1].bodyBytes, requests[2].bodyBytes);
          expect(requests[1].url, requests[2].url);
          expect(
            jsonDecode(utf8.decode(requests.last.bodyBytes))['stream'],
            isNot(true),
          );
          final failure = c.read(assistantProvider).msgs.last;
          expect(failure.text, contains('自定义 API）。服务暂时不可用'));
          expect(failure.text, isNot(contains('fixture')));
          expect(failure.appHelp?.matched, isFalse);
        },
        () => MockClient((request) async {
          requests.add(request);
          return http.Response(
            status != 200
                ? 'fixture'
                : jsonEncode({
                    'choices': [
                      {
                        'message': {'content': '{"setting":"textCategories"}'},
                      },
                    ],
                  }),
            status,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
    },
  );
}
