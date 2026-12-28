import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plana_app/core/auth/secure_storage.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/custom_endpoint.dart';
import 'package:plana_app/features/assistant/endpoint_balance.dart';
import 'package:plana_app/features/assistant/endpoints_page.dart';
import 'package:plana_app/features/assistant/image_gen/image_models.dart';

import 'support/desktop_capture.dart';

CustomEndpoint official(String service) {
  final p = kEndpointPresets.firstWhere((p) => p.label == service);
  return CustomEndpoint(
    id: service,
    name: service,
    format: p.format,
    baseUrl: p.base,
    apiKey: 'fixture',
    model: 'chat',
    models: const ['chat'],
    headers: const {'X-Private': 'ignored'},
  );
}

http.Response deepSeek(String amount) => http.Response(
  jsonEncode({
    'balance_infos': [
      {'currency': 'CNY', 'total_balance': amount},
    ],
  }),
  200,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopCaptureFonts);
  final deep = official('DeepSeek'), router = official('OpenRouter');

  test('Grok uses the official developer console, no balance request', () {
    final g = official('Grok');
    final names = kEndpointPresets.map((p) => p.label).toList();
    final i = names.indexOf('Grok');
    expect(names.sublist(i - 1, i + 2), ['Claude', 'Grok', 'DeepSeek']);
    expect(g.preset!.keyUrl, 'https://console.x.ai/team/default/api-keys');
    expect(g.offersImages, isTrue);
    expect(
      EndpointBilling.of(g)!.page,
      'https://console.x.ai/team/default/billing',
    );
    expect(EndpointBilling.of(g)!.supportsBalance, isFalse);
    expect(
      EndpointBilling.of(g.copyWith(baseUrl: 'https://api.x.ai/v1/')),
      EndpointBilling.grok,
    );
    expect(
      EndpointBilling.of(g.copyWith(baseUrl: 'https://api.x.ai.other/v1')),
      isNull,
    );
    expect(EndpointBilling.of(g.copyWith(customService: true)), isNull);
  });

  test(
    'uses the official balance address only, with no redirects or extra headers',
    () async {
      final client = MockClient((request) async {
        expect(request.url.toString(), 'https://api.deepseek.com/user/balance');
        expect(request.method, 'GET');
        expect(request.headers['Authorization'], 'Bearer fixture');
        expect(request.headers.containsKey('X-Private'), isFalse);
        expect(request.followRedirects, isFalse);
        return http.Response(
          jsonEncode({
            'balance_infos': [
              {'currency': 'CNY', 'total_balance': '0.00'},
              {'currency': 'USD', 'total_balance': '0.001234'},
            ],
          }),
          200,
        );
      });
      final result = await fetchEndpointBalance(deep, client);
      expect(result.amount, r'¥0.00 · $0.001234');
      expect(result.kind, BalanceKind.account);
    },
  );

  test('shared account credits and per-key limits are distinct', () async {
    final account = await fetchEndpointBalance(
      router,
      MockClient((request) async {
        expect(request.url.toString(), 'https://openrouter.ai/api/v1/credits');
        return http.Response(
          '{"data":{"total_credits":12.50,"total_usage":2.25}}',
          200,
        );
      }),
    );
    expect(account.kind, BalanceKind.account);
    expect(account.amount, r'$10.25');
    for (final remaining in [null, 0, 1.65]) {
      final result = await fetchEndpointBalance(
        router,
        MockClient((request) async {
          if (request.url.path.endsWith('/credits')) {
            return http.Response('', 403);
          }
          expect(request.url.toString(), 'https://openrouter.ai/api/v1/key');
          return http.Response(
            jsonEncode({
              'data': {
                'limit_remaining': remaining,
                'limit': remaining == null ? null : 5,
              },
            }),
            200,
          );
        }),
      );
      expect(
        result.kind,
        remaining == null ? BalanceKind.keyUncapped : BalanceKind.keyRemaining,
      );
      expect(
        result.amount,
        remaining == null ? '' : '\$${remaining.toStringAsFixed(2)}',
      );
    }
  });

  test(
    'cannot send a key for a relay, disabled row, or billing-only provider',
    () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return deepSeek('1');
      });
      for (final e in [
        deep.copyWith(baseUrl: 'http://api.deepseek.com/v1'),
        deep.copyWith(baseUrl: 'https://api.deepseek.com.example.org/v1'),
        router.copyWith(customService: true),
        router.copyWith(enabled: false),
        router.copyWith(apiKey: ''),
        official('OpenAI'),
        official('Claude'),
        official('Grok'),
        official('Gemini'),
      ]) {
        await expectLater(
          fetchEndpointBalance(e, client),
          throwsA(BalanceError.unavailable),
        );
      }
      expect(calls, 0);
      for (final preset in kEndpointPresets) {
        expect(
          EndpointBilling.of(official(preset.label))?.page,
          startsWith('https://'),
        );
      }
    },
  );

  test('errors do not expose a server response or substitute zero', () async {
    for (final reply in [
      http.Response('secret reflected', 401),
      http.Response('{"balance_infos":[]}', 200),
      http.Response('<html>login</html>', 200),
      http.Response('', 302),
      deepSeek('NaN'),
    ]) {
      await expectLater(
        fetchEndpointBalance(deep, MockClient((_) async => reply)),
        throwsA(BalanceError.unavailable),
      );
    }
  });

  testWidgets(
    'saved rows refresh independently and discard obsolete key requests',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'assistant_endpoints': jsonEncode([
          for (final service in [
            'OpenAI',
            'DeepSeek',
            'OpenRouter',
            'Gemini',
            'Claude',
          ])
            official(service).toJson(),
        ]),
      });
      var count = 0;
      final pending = Completer<http.Response>();
      final c = ProviderContainer(
        overrides: [
          secureStorageProvider.overrideWithValue(const FlutterSecureStorage()),
          agentModelsProvider.overrideWith((_) async => const AgentModelList()),
          assistantBotAuthorizedProvider.overrideWithValue(false),
          planaImageChannelsProvider.overrideWith(
            (_) async => (channels: <PlanaImageChannel>[], authorized: false),
          ),
          balanceClientProvider.overrideWithValue(
            () => MockClient((request) async {
              if (request.url.host == 'openrouter.ai') {
                return http.Response(
                  '{"data":{"total_credits":42,"total_usage":2.5}}',
                  200,
                );
              }
              expect(request.url.host, 'api.deepseek.com');
              count++;
              if (count == 4) return pending.future;
              if (count == 5) {
                expect(request.headers['Authorization'], 'Bearer new-fixture');
              }
              if (count == 6) return http.Response('private error', 401);
              return deepSeek('$count');
            }),
          ),
        ],
      );
      addTearDown(c.dispose);
      await c.read(customEndpointsProvider.future);
      tester.view.physicalSize = const Size(1280, 930);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final capture = GlobalKey();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: RepaintBoundary(
            key: capture,
            child: MaterialApp(
              theme: AppTheme.light().copyWith(
                textTheme: AppTheme.light().textTheme.apply(
                  fontFamily: 'Microsoft YaHei',
                ),
              ),
              home: const EndpointsPage(editId: 'OpenAI'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('查看余额'), findsNWidgets(3));
      expect(find.text('余额 ¥1.00'), findsOneWidget);
      expect(find.text(r'余额 $39.50'), findsOneWidget);
      await captureDesktop(tester, capture, 'pr3-endpoint-balances');
      final refresh = find.byKey(const ValueKey('endpoint-refresh-DeepSeek'));
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text('余额 ¥2.00'), findsOneWidget);
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();
      expect(find.text('余额 ¥3.00'), findsOneWidget);
      await tester.tap(refresh);
      await tester.pump();
      expect(tester.widget<IconButton>(refresh).onPressed, isNull);
      await tester.pump();
      expect(count, 4, reason: 'previous refresh in flight');
      await c
          .read(customEndpointsProvider.notifier)
          .put(deep.copyWith(apiKey: 'new-fixture'));
      await tester.pump();
      await tester.pump();
      expect(count, 5, reason: 'new key triggers an independent refresh');
      pending.complete(deepSeek('100'));
      await tester.pumpAndSettle();
      expect(count, 5, reason: 'changing the key starts only one new read');
      expect(find.text('余额 ¥5.00'), findsOneWidget);
      expect(find.text('余额 ¥100.00'), findsNothing);
      tester.view.physicalSize = const Size(800, 800);
      await tester.pumpAndSettle();
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('余额 · 暂不可用'), findsOneWidget);
      expect(find.textContaining('private error'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
      expect(count, 6);
    },
  );
}
