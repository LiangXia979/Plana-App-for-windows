import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/net/gen_abort.dart';
import '../../../core/store/app_stores.dart';
import '../domain/agent_event.dart';
import 'agy_acp.dart';

const agyHubId = '@antigravity';
const agyTitle = 'Google Antigravity';
const agyInstallUrl = 'https://antigravity.google/docs/install/?tab=cli';
const agyUnavailable = 'Antigravity 订阅未启用或模型已失效，请在「接口与订阅」检查 Google 登录和模型。';

typedef AgyChoice = ({String client, String model});

/// Even damaged saved keys stay on the subscription route. Never forward
/// them to an API or a hosted channel.
AgyChoice? agyChoiceOf(String key) {
  if (!key.startsWith('agy:')) return null;
  final parts = key.substring(4).split('/');
  try {
    if (parts.length == 2) {
      return (client: parts.first, model: Uri.decodeComponent(parts.last));
    }
  } on FormatException {
    /* Invalid percent escape. */
  } catch (_) {
    /* Invalid UTF-8. */
  }
  return (client: '', model: '');
}

class AgyAccount {
  const AgyAccount({
    this.id = '',
    this.tier = '',
    this.models = const {},
    this.selected = const {},
    this.enabled = false,
  });
  final String id, tier;
  final Map<String, String> models;
  final Set<String> selected;
  final bool enabled;
  bool get connected => id.isNotEmpty;
  String key(String model) => 'agy:$id/${Uri.encodeComponent(model)}';

  Map<String, String> get selectedModels => {
    for (final model in models.entries)
      if (selected.contains(model.key)) model.key: model.value,
  };
  bool allows(AgyChoice choice) =>
      enabled &&
      connected &&
      id == choice.client &&
      selected.contains(choice.model) &&
      models.containsKey(choice.model);
}

final agyClientProvider = Provider<AgyClient>((ref) {
  final client = AgyClient();
  ref.onDispose(client.cancelAll);
  return client;
});

final agyAccountProvider =
    AsyncNotifierProvider<AgyAccountNotifier, AgyAccount>(
      AgyAccountNotifier.new,
    );

/// Only model labels, visibility and a local selection generation are saved.
/// A new Google login invalidates queued turns belonging to the old login.
class AgyAccountNotifier extends AsyncNotifier<AgyAccount> {
  static const _key = 'assistant.antigravity.selection.v1';

  @override
  Future<AgyAccount> build() async {
    try {
      final json = await ref.read(prefsStoreProvider).read(key: _key);
      if (json != null) {
        final data = jsonDecode(json);
        return AgyAccount(
          id: data['id'] as String,
          tier: data['tier'] as String,
          enabled: data['enabled'] == true,
          models: Map<String, String>.from(data['models'] as Map),
          selected: Set<String>.from(data['selected'] as List),
        );
      }
    } catch (_) {}
    return const AgyAccount();
  }

  Future<void> _save(AgyAccount account) async {
    final store = ref.read(prefsStoreProvider);
    await store.write(
      key: _key,
      value: jsonEncode({
        'id': account.id,
        'tier': account.tier,
        'enabled': account.enabled,
        'models': account.models,
        'selected': account.selected.toList(),
      }),
    );
    if (ref.mounted) state = AsyncData(account);
  }

  Future<AgyAccount> login(GenAbort abort) async {
    final client = ref.read(agyClientProvider);
    // The browser can switch identities even if the user cancels the dialog.
    // Drop the old binding before requesting any new credentials.
    if ((await future).connected) {
      await _save(const AgyAccount());
    }
    if (abort.aborted) throw AgentFailure('登录已取消', retryable: false);
    final catalog = await client.catalog(login: true, abort: abort);
    if (abort.aborted) throw AgentFailure('登录已取消', retryable: false);
    final random = Random.secure();
    final account = AgyAccount(
      id: base64Url.encode(List.generate(12, (_) => random.nextInt(256))),
      models: catalog.models,
      tier: catalog.tier,
      enabled: true,
      selected: {
        catalog.models.containsKey(catalog.current)
            ? catalog.current
            : catalog.models.keys.first,
      },
    );
    await _save(account);
    return account;
  }

  Future<void> disconnect() async {
    // agy logout would also affect other clients using the Windows keyring.
    ref.read(agyClientProvider).cancelAll();
    await _save(const AgyAccount());
  }

  Future<void> enable(bool value) async {
    final old = await future;
    if (!old.connected) return;
    if (!value) ref.read(agyClientProvider).cancelAll();
    await _save(
      AgyAccount(
        id: old.id,
        tier: old.tier,
        models: old.models,
        selected: old.selected,
        enabled: value,
      ),
    );
  }

  Future<void> select(
    String id,
    AgyCatalog catalog,
    Set<String> selected,
  ) async {
    final old = await future;
    if (!old.connected || old.id != id) {
      throw AgentFailure(agyUnavailable, retryable: false);
    }
    await _save(
      AgyAccount(
        id: id,
        models: catalog.models,
        tier: catalog.tier,
        selected: selected.where(catalog.models.containsKey).toSet(),
        enabled: old.enabled,
      ),
    );
  }
}
