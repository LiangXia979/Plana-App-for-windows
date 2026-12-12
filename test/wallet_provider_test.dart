import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/auth/auth_mode.dart';
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/net/anlas_provider.dart';
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/net/backend_config.dart';
import 'package:plana_app/core/auth/nai_keys.dart';
import 'package:plana_app/core/auth/token_store.dart';
import 'package:plana_app/core/net/nai_client.dart';
import 'package:plana_app/core/net/nai_key_status.dart';
import 'package:plana_app/features/generate/cost.dart';
import 'package:plana_app/features/generate/models.dart';

class _Mode extends AuthModeNotifier {
  _Mode(this.initial);
  final AuthMode? initial;
  @override
  Future<AuthMode?> build() async => initial;
  @override
  Future<void> set(AuthMode mode) async => state = AsyncData(mode);
}

class _Session extends BotSessionNotifier {
  @override
  Future<BotSession?> build() async => const BotSession(sessionId: 'A');
  @override
  Future<void> save(BotSession value) async => state = AsyncData(value);
  @override
  Future<void> clear() async => state = const AsyncData(null);
}

class _Backend extends BackendClient {
  _Backend([this.offset = 0]) : super('http://test.invalid');
  final int offset;
  final walletCalls = <String>[];
  final quotaCalls = <String>[];
  final relayCalls = <(String, bool)>[];
  int anlasCalls = 0;
  bool failAnlas = false;
  Future<WalletSummary> Function(String)? walletResponse;
  Future<NaiQuota> Function(String)? quotaResponse;
  Future<({bool enabled, bool available})> Function(String, bool)?
  relayResponse;

  @override
  Future<({int anlas, NaiUsage? usage})> getAnlas() async {
    anlasCalls++;
    if (failAnlas) throw BackendException('shared Anlas unavailable');
    return (anlas: 9999, usage: null);
  }

  @override
  Future<WalletSummary> wallet(String sessionId, {int limit = 10}) async {
    walletCalls.add(sessionId);
    return walletResponse?.call(sessionId) ??
        WalletSummary(
          userId: sessionId,
          balanceFen: offset + (sessionId == 'A' ? 100 : 200),
        );
  }

  @override
  Future<NaiQuota> myNaiQuota(String sessionId) async {
    quotaCalls.add(sessionId);
    return quotaResponse?.call(sessionId) ??
        const NaiQuota(balance: 10, limit: 20);
  }

  @override
  Future<({bool enabled, bool available})> setMyRelay(
    String sessionId,
    bool enabled,
  ) async {
    relayCalls.add((sessionId, enabled));
    return relayResponse?.call(sessionId, enabled) ??
        (enabled: enabled, available: true);
  }
}

class _Server extends Notifier<BackendClient> {
  _Server(this.initial);
  final BackendClient initial;
  @override
  BackendClient build() => initial;
  void change(BackendClient value) => state = value;
}

class _Key extends Notifier<NaiKey> {
  @override
  NaiKey build() => const NaiKey(id: 'one', token: 'one');
  void change() => state = const NaiKey(id: 'two', token: 'two');
}

final _key = NotifierProvider<_Key, NaiKey>(_Key.new);

class _Nai extends NaiClient {
  final lateRefresh = Completer<NaiSubscription>();
  final calls = <String>[];
  NaiSubscription? result;
  @override
  Future<NaiSubscription> subscription(String token) async {
    calls.add(token);
    if (token == 'one' && calls.length > 1) return lateRefresh.future;
    return result ?? subscriptionOf(token == 'one' ? 100 : 200);
  }
}

NaiSubscription subscriptionOf(int n, {NaiUsage? usage}) => (
  anlas: n,
  fixedAnlas: n,
  purchasedAnlas: 0,
  isOpus: true,
  tier: 3,
  usage: usage,
);

final _server = NotifierProvider<_Server, BackendClient>(
  () => throw UnimplementedError(),
);

class _Base extends BackendBaseNotifier {
  @override
  Future<String> build() async => 'http://test.invalid';
}

ProviderContainer harness(
  BackendClient backend, {
  AuthMode mode = AuthMode.bot,
}) {
  final c = ProviderContainer(
    overrides: [
      authModeProvider.overrideWith(() => _Mode(mode)),
      backendBaseProvider.overrideWith(_Base.new),
      botSessionProvider.overrideWith(_Session.new),
      _server.overrideWith(() => _Server(backend)),
      backendClientProvider.overrideWith((ref) => ref.watch(_server)),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 100; i++) {
    if (condition()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('Expected asynchronous request did not start');
}

void main() {
  for (final failShared in [false, true]) {
    test(
      'balance refresh awaits personal points once, shared Anlas failure=$failShared',
      () async {
        final backend = _Backend();
        final c = harness(backend);
        await c.read(walletSummaryProvider.future);
        await c.read(anlasProvider.future);
        backend.failAnlas = failShared;
        final response = Completer<WalletSummary>();
        backend.walletResponse = (_) => response.future;
        var finished = false;
        final refresh = c
            .read(anlasProvider.notifier)
            .refresh()
            .then((_) => finished = true);
        await until(
          () => backend.walletCalls.length == 2 && backend.anlasCalls == 2,
        );
        await Future<void>.delayed(Duration.zero);
        expect(finished, isFalse);
        response.complete(
          const WalletSummary(userId: 'A', balanceFen: -44, pointsTenths: 265),
        );
        await refresh;
        expect(c.read(walletSummaryProvider).requireValue!.pointsTenths, 265);
        expect(c.read(walletSummaryProvider).requireValue!.balanceFen, -44);
        expect(backend.walletCalls, ['A', 'A']);
        expect(c.read(anlasProvider).requireValue!.anlas, 9999);
      },
    );
  }

  for (final mode in [null, AuthMode.token]) {
    test(
      'late direct Anlas refresh cannot overwrite a different primary key ($mode)',
      () async {
        final nai = _Nai();
        final c = ProviderContainer(
          overrides: [
            authModeProvider.overrideWith(() => _Mode(mode)),
            primaryNaiKeyProvider.overrideWith((ref) async => ref.watch(_key)),
            naiClientProvider('').overrideWithValue(nai),
          ],
        );
        addTearDown(c.dispose);
        expect((await c.read(anlasProvider.future))!.anlas, 100);
        final pending = c.read(anlasProvider.notifier).refresh();
        await until(() => nai.calls.length == 2);
        c.read(_key.notifier).change();
        expect((await c.read(anlasProvider.future))!.anlas, 200);
        nai.lateRefresh.complete(subscriptionOf(999));
        await pending;
        expect(c.read(anlasProvider).requireValue!.anlas, 200);
        expect(nai.calls, ['one', 'one', 'two']);
      },
    );
  }

  test(
    'saved Opus key with no access mode supplies the home balance and estimate',
    () async {
      const key = NaiKey(id: 'primary', token: 'fixture', primary: true);
      final nai = _Nai();
      NaiSubscription subscription(bool exhausted) => subscriptionOf(
        1200,
        usage: (
          percent: exhausted ? 0.0 : 35.0,
          isNegative: exhausted,
          secondsToNextPct: 0,
          accounts: 1,
          purchasedPercent: 0.0,
        ),
      );
      nai.result = subscription(false);
      final c = ProviderContainer(
        overrides: [
          authModeProvider.overrideWith(() => _Mode(null)),
          primaryNaiKeyProvider.overrideWith((ref) async => key),
          naiClientProvider('').overrideWithValue(nai),
        ],
      );
      addTearDown(c.dispose);
      final row = await c.read(naiKeyStatusProvider(naiTargetOf(key)).future);
      expect(await c.read(anlasProvider.future), row);
      expect(c.read(generationOpusProvider), isTrue);
      expect(c.read(v5ChargedProvider), isFalse);
      final params = const GenParams().copyWith(
        model: 'NAI 5.0 Full',
        width: 1216,
        height: 832,
        steps: 26,
      );
      int cost(List<CharRefItem> refs) => estimateCost(
        GenerateState.initial().copyWith(params: params, charRefs: refs),
        isOpus: c.read(generationOpusProvider),
        v5Charged: c.read(v5ChargedProvider),
      );
      const refs = [CharRefItem(id: 'reference')];
      expect([cost([]), cost(refs)], [0, 5]);
      final before = nai.calls.length;
      nai.result = subscription(true);
      await c.read(anlasProvider.notifier).refresh();
      expect(nai.calls.length, before + 1);
      expect(c.read(anlasProvider).requireValue, nai.result);
      expect(c.read(v5ChargedProvider), isTrue);
      expect([cost([]), cost(refs)], [29, 34]);
      expect(c.read(authModeProvider).requireValue, isNull);
    },
  );

  test(
    'an unconfigured profile leaves the balance empty without a request',
    () async {
      final nai = _Nai();
      final c = ProviderContainer(
        overrides: [
          authModeProvider.overrideWith(() => _Mode(null)),
          primaryNaiKeyProvider.overrideWith((ref) async => null),
          naiClientProvider('').overrideWithValue(nai),
        ],
      );
      addTearDown(c.dispose);
      expect(await c.read(anlasProvider.future), isNull);
      await c.read(anlasProvider.notifier).refresh();
      expect(c.read(generationOpusProvider), isFalse);
      expect(nai.calls, isEmpty);
    },
  );
  test(
    'direct mode without a Bot session never requests wallet, quota or relay',
    () async {
      final backend = _Backend();
      final c = harness(backend, mode: AuthMode.token);
      await c.read(botSessionProvider.future);
      await c.read(botSessionProvider.notifier).clear();
      expect(await c.read(walletSummaryProvider.future), isNull);
      expect(await c.read(naiQuotaProvider.future), isNull);
      await c.read(walletSummaryProvider.notifier).refresh();
      await c.read(naiQuotaProvider.notifier).refresh();
      await expectLater(
        c.read(naiQuotaProvider.notifier).setRelay(true),
        throwsStateError,
      );
      expect(backend.walletCalls, isEmpty);
      expect(backend.quotaCalls, isEmpty);
      expect(backend.relayCalls, isEmpty);
    },
  );

  test(
    'explicit statistics wallet uses the saved Bot session while generation remains direct',
    () async {
      final backend = _Backend();
      final c = harness(backend, mode: AuthMode.token);
      expect((await c.read(walletSummaryProvider.future))!.userId, 'A');
      expect(await c.read(naiQuotaProvider.future), isNull);
      await expectLater(
        c.read(naiQuotaProvider.notifier).setRelay(true),
        throwsStateError,
      );
      expect(backend.walletCalls, ['A']);
      expect(backend.quotaCalls, isEmpty);
      expect(backend.relayCalls, isEmpty);
    },
  );

  test('unsupported wallet falls back; server failures stay errors', () async {
    for (final status in [404, 405, 501, 500, 401]) {
      final backend = _Backend()
        ..walletResponse = (_) async =>
            throw BackendException('unavailable', status: status);
      final c = harness(backend);
      if ([404, 405, 501].contains(status)) {
        expect(await c.read(walletSummaryProvider.future), isNull);
      } else {
        await expectLater(
          c.read(walletSummaryProvider.future),
          throwsA(isA<BackendException>()),
        );
        expect(c.read(walletSummaryProvider).hasError, isTrue);
      }
    }
  });

  test(
    'late wallet refresh cannot overwrite a different Bot account',
    () async {
      final backend = _Backend();
      final c = harness(backend);
      expect((await c.read(walletSummaryProvider.future))!.balanceFen, 100);
      final late = Completer<WalletSummary>();
      backend.walletResponse = (id) async =>
          id == 'A' ? late.future : WalletSummary(userId: id, balanceFen: 200);
      final refresh = c.read(walletSummaryProvider.notifier).refresh();
      await until(() => backend.walletCalls.length == 2);
      await c
          .read(botSessionProvider.notifier)
          .save(const BotSession(sessionId: 'B'));
      expect((await c.read(walletSummaryProvider.future))!.balanceFen, 200);
      late.complete(const WalletSummary(userId: 'A', balanceFen: 999));
      await refresh;
      expect(c.read(walletSummaryProvider).requireValue!.userId, 'B');
      expect(c.read(walletSummaryProvider).requireValue!.balanceFen, 200);
    },
  );

  test(
    'backend change invalidates balances even with the same session ID',
    () async {
      final backend = _Backend();
      final c = harness(backend);
      await c.read(walletSummaryProvider.future);
      final late = Completer<WalletSummary>();
      backend.walletResponse = (_) => late.future;
      final refresh = c.read(walletSummaryProvider.notifier).refresh();
      await until(() => backend.walletCalls.length == 2);
      c.read(_server.notifier).change(_Backend(500));
      expect((await c.read(walletSummaryProvider.future))!.balanceFen, 600);
      late.complete(const WalletSummary(balanceFen: 999));
      await refresh;
      expect(c.read(walletSummaryProvider).requireValue!.balanceFen, 600);
    },
  );

  test(
    'the most recent refresh wins; failed refresh preserves its last balance',
    () async {
      final backend = _Backend();
      final c = harness(backend);
      await c.read(walletSummaryProvider.future);
      final late = Completer<WalletSummary>();
      backend.walletResponse = (_) => late.future;
      final first = c.read(walletSummaryProvider.notifier).refresh();
      await until(() => backend.walletCalls.length == 2);
      backend.walletResponse = (_) async =>
          const WalletSummary(balanceFen: 250);
      await c.read(walletSummaryProvider.notifier).refresh();
      late.complete(const WalletSummary(balanceFen: 150));
      await first;
      expect(c.read(walletSummaryProvider).requireValue!.balanceFen, 250);
      backend.walletResponse = (_) async => throw BackendException('offline');
      await c.read(walletSummaryProvider.notifier).refresh();
      expect(c.read(walletSummaryProvider).requireValue!.balanceFen, 250);
    },
  );

  test(
    'relay acknowledgement cannot restore quota after switching to direct mode',
    () async {
      final backend = _Backend();
      final c = harness(backend);
      await c.read(naiQuotaProvider.future);
      final late = Completer<({bool enabled, bool available})>();
      backend.relayResponse = (_, _) => late.future;
      final setting = c.read(naiQuotaProvider.notifier).setRelay(true);
      await until(() => backend.relayCalls.isNotEmpty);
      await c.read(authModeProvider.notifier).set(AuthMode.token);
      expect(await c.read(naiQuotaProvider.future), isNull);
      late.complete((enabled: true, available: true));
      await setting;
      expect(c.read(naiQuotaProvider).requireValue, isNull);
    },
  );

  test('confirmed relay setting survives an older quota refresh', () async {
    final backend = _Backend();
    final c = harness(backend);
    await c.read(naiQuotaProvider.future);
    final late = Completer<NaiQuota>();
    backend.quotaResponse = (_) => late.future;
    final refresh = c.read(naiQuotaProvider.notifier).refresh();
    await until(() => backend.quotaCalls.length == 2);
    await c.read(naiQuotaProvider.notifier).setRelay(true);
    expect(c.read(naiQuotaProvider).requireValue!.relayEnabled, isTrue);
    late.complete(const NaiQuota(relayEnabled: false));
    await refresh;
    expect(c.read(naiQuotaProvider).requireValue!.relayEnabled, isTrue);
  });

  test('failed relay update preserves the server-confirmed setting', () async {
    final backend = _Backend();
    final c = harness(backend);
    await c.read(naiQuotaProvider.future);
    backend.relayResponse = (_, _) async => throw BackendException('offline');
    await expectLater(
      c.read(naiQuotaProvider.notifier).setRelay(true),
      throwsA(isA<BackendException>()),
    );
    expect(c.read(naiQuotaProvider).requireValue!.relayEnabled, isFalse);
  });
}
