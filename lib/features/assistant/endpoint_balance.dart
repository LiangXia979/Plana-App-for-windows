import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import 'custom_endpoint.dart';

enum EndpointBilling {
  openAI('https://platform.openai.com/settings/organization/billing/overview'),
  gemini('https://aistudio.google.com/billing'),
  claude('https://platform.claude.com/spending/billing'),
  grok('https://console.x.ai/team/default/billing'),
  deepSeek('https://platform.deepseek.com/usage'),
  openRouter('https://openrouter.ai/settings/credits');

  const EndpointBilling(this.page);
  final String page;

  bool get supportsBalance => this == deepSeek || this == openRouter;

  // The preset is recognized by format and exact official base URL, never
  // by the editable display name. Explicitly custom services have no preset.
  static EndpointBilling? of(CustomEndpoint endpoint) =>
      switch (endpoint.preset?.label) {
        'OpenAI' => openAI,
        'Gemini' => gemini,
        'Claude' => claude,
        'Grok' => grok,
        'DeepSeek' => deepSeek,
        'OpenRouter' => openRouter,
        _ => null,
      };
}

enum BalanceKind { account, keyRemaining, keyUncapped }

class EndpointBalance {
  EndpointBalance(this.amount, {this.kind = BalanceKind.account})
    : checkedAt = DateTime.now();

  final String amount;
  final BalanceKind kind;
  final DateTime checkedAt;
}

enum BalanceError implements Exception { unavailable, denied }

double _number(Object? value) {
  final n = double.tryParse('$value');
  if (n == null || !n.isFinite) throw BalanceError.unavailable;
  return n;
}

String _money(double value, String currency) {
  if (!value.isFinite) throw BalanceError.unavailable;
  final prefix = switch (currency) {
    'USD' => r'$',
    'CNY' => '¥',
    _ => throw BalanceError.unavailable,
  };
  return '$prefix${NumberFormat('0.00####', 'en_US').format(value)}';
}

/// Only the saved key is sent. Ignore custom paths and headers, and do not
/// allow a redirect to forward the Authorization header to another service.
Future<EndpointBalance> fetchEndpointBalance(
  CustomEndpoint endpoint,
  http.Client client,
) async {
  final service = EndpointBilling.of(endpoint);
  final key = endpoint.apiKey.trim();
  if (service == null ||
      !service.supportsBalance ||
      !endpoint.enabled ||
      key.isEmpty ||
      key.contains(RegExp(r'\s'))) {
    throw BalanceError.unavailable;
  }

  Future<Map> get(String url) async {
    final request = http.Request('GET', Uri.parse(url))
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $key';
    final response = await client.send(request);
    if (response.statusCode != 200) {
      await response.stream.listen(null).cancel();
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw BalanceError.denied;
      }
      throw BalanceError.unavailable;
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > 65536) throw BalanceError.unavailable;
      bytes.addAll(chunk);
    }
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map) throw BalanceError.unavailable;
    return data;
  }

  try {
    if (service == EndpointBilling.deepSeek) {
      final account = await get('https://api.deepseek.com/user/balance');
      final balances = account['balance_infos'];
      if (balances is! List || balances.isEmpty) throw BalanceError.unavailable;
      final amounts = [
        for (final row in balances)
          _money(_number(row['total_balance']), row['currency'] as String),
      ];
      return EndpointBalance(amounts.join(' · '));
    }

    try {
      final credits = await get('https://openrouter.ai/api/v1/credits');
      final data = credits['data'] as Map;
      final remaining =
          _number(data['total_credits']) - _number(data['total_usage']);
      return EndpointBalance(_money(remaining, 'USD'));
    } on BalanceError catch (error) {
      if (error != BalanceError.denied) rethrow;
      // Regular member keys can read their own limit, not the account balance.
      final reply = await get('https://openrouter.ai/api/v1/key');
      final data = reply['data'] as Map;
      if (data['limit_remaining'] != null) {
        return EndpointBalance(
          _money(_number(data['limit_remaining']), 'USD'),
          kind: BalanceKind.keyRemaining,
        );
      }
      if (data.containsKey('limit') && data['limit'] == null) {
        return EndpointBalance('', kind: BalanceKind.keyUncapped);
      }
      throw BalanceError.unavailable;
    }
  } catch (_) {
    // Never propagate server bodies, HTTP errors or key fragments into UI/logs.
    throw BalanceError.unavailable;
  }
}

final balanceClientProvider = Provider<http.Client Function()>(
  (_) => http.Client.new,
);

// One request per saved row even while its drag proxy is mounted. A changed
// endpoint invalidates the old response. No keys or balances go to disk.
final endpointBalanceProvider = FutureProvider.autoDispose
    .family<EndpointBalance, String>((ref, id) async {
      final endpoint = ref.watch(
        customEndpointsProvider.select(
          (state) => state.value?.where((e) => e.id == id).firstOrNull,
        ),
      );
      if (endpoint == null) throw BalanceError.unavailable;
      final client = ref.watch(balanceClientProvider)();
      final removeClose = ref.onDispose(client.close);
      try {
        return await fetchEndpointBalance(
          endpoint,
          client,
        ).timeout(const Duration(seconds: 12));
      } finally {
        if (ref.mounted) {
          removeClose();
          client.close();
          final timer = Timer(const Duration(minutes: 5), ref.invalidateSelf);
          ref.onDispose(timer.cancel);
        }
      }
    }, retry: (_, _) => null);
