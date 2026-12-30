import 'dart:async';
import 'dart:convert';

import '../domain/agent_event.dart';

typedef AgySessionLink = ({String id, String digest});

/// Local to this installation. No raw identity, history, prompts or tokens.
/// A saved session is consumed *before* resuming it. A crash or a failed turn
/// must never leave a previously valid handle to a now-diverged conversation.
class AgySessionLinks {
  AgySessionLinks({required this.read, required this.write});

  final Future<String?> Function() read;
  final Future<void> Function(String? value) write;
  Future<void> _tail = Future.value();
  Future<void> get settled => _tail;

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Map<String, dynamic>?> _load() async {
    final data = await read();
    if (data == null) return null;
    final decoded = jsonDecode(data) as Map<String, dynamic>;
    if (decoded['owner'] is! String || decoded['links'] is! Map) {
      throw const FormatException();
    }
    // An upgrade can adopt still-linked conversations. An unlinked file on
    // disk is never evidence that a Plana chat was deliberately deleted.
    final sessions = (decoded['sessions'] ??= <String, dynamic>{}) as Map;
    for (final link in (decoded['links'] as Map).entries) {
      final chat = int.tryParse(link.key as String);
      if (chat == null) continue;
      if (link.value case {'id': final String id}) {
        if (localId(id)) {
          sessions.putIfAbsent(id, () => <String, dynamic>{'chat': chat});
        }
      }
    }
    return decoded;
  }

  /// Missing or unreadable bindings require explicit sign-in. Never adopt
  /// whichever account happens to be active during an automatic quota read.
  Future<void> connect(String owner) =>
      _serial(() => write(jsonEncode({'owner': owner, 'links': {}})));

  Future<Map<String, dynamic>> _owned(String owner) async {
    final data = await _load();
    if (data == null || data['owner'] != owner) {
      throw AgentFailure(
        '本机 agy 登录账号已变化或无法确认。本次未发送，请在「接口与订阅」重新登录 Antigravity。',
        retryable: false,
      );
    }
    return data;
  }

  Future<void> verifyOwner(String owner) => _serial(() async {
    await _owned(owner);
  });

  Future<AgySessionLink?> take(String owner, int? conversation) => _serial(
    () async {
      final data = await _owned(owner);
      if (conversation == null) return null;
      final entry = (data['links'] as Map).remove('$conversation');
      if (entry == null) return null;
      await write(jsonEncode(data));
      if (entry case {'id': final String id, 'digest': final String digest}) {
        if (validId(id) && digest.length == 64) return (id: id, digest: digest);
      }
      return null;
    },
  );

  static bool validId(String id) =>
      RegExp(r'^[a-zA-Z0-9_.:-]{1,160}$').hasMatch(id);

  // Only canonical, complete ACP ids can ever be passed to the cleanup CLI.
  static bool localId(String id) =>
      RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$').hasMatch(id);

  /// A chat can span several ACP sessions. Keep ownership separate from the
  /// short-lived resume link, including across edits and cancelled requests.
  Future<void> track(String owner, int chat, String id) => _serial(() async {
    if (!localId(id)) return;
    final data = await _load();
    if (data == null || data['owner'] != owner) return;
    final sessions = data['sessions'] as Map;
    sessions[id] = {'chat': chat};
    // Bound local metadata. Eviction never grants permission to remove a file.
    while (sessions.length > 1024) {
      sessions.remove(sessions.keys.first);
    }
    await write(jsonEncode(data));
  });

  Future<void> markDeleted(Set<int> chats) => _serial(() async {
    final data = await _load();
    if (data == null || chats.isEmpty) return;
    final links = data['links'] as Map;
    var changed = false;
    for (final chat in chats) {
      if (links.remove('$chat') != null) changed = true;
    }
    for (final record in (data['sessions'] as Map).values) {
      if (record is Map && chats.contains(record['chat'])) {
        record['deleted'] = true;
        changed = true;
      }
    }
    if (changed) await write(jsonEncode(data));
  });

  Future<Set<String>> pending(String owner, Set<int> live) => _serial(() async {
    final data = await _load();
    if (data == null) return <String>{};
    if (data['owner'] != owner) {
      throw AgentFailure('本机 agy 登录账号已变化，已停止清理。', retryable: false);
    }
    final linked = (data['links'] as Map).values
        .whereType<Map>()
        .map((entry) => entry['id'])
        .toSet();
    final ids = <String>{};
    for (final entry in (data['sessions'] as Map).entries) {
      final id = entry.key as String;
      if (entry.value case {'chat': final int chat, 'deleted': true}) {
        if (localId(id) && !live.contains(chat) && !linked.contains(id)) {
          ids.add(id);
        }
      }
    }
    return ids;
  });

  Future<void> cleaned(String owner, Set<String> ids) => _serial(() async {
    final data = await _load();
    if (data == null || data['owner'] != owner) return;
    (data['sessions'] as Map).removeWhere(
      (id, record) => ids.contains(id) && record['deleted'] == true,
    );
    await write(jsonEncode(data));
  });

  Future<void> remember(String owner, int conversation, AgySessionLink link) =>
      _serial(() async {
        if (!validId(link.id)) return;
        final data = await _load();
        if (data == null || data['owner'] != owner) return;
        final entries = data['links'] as Map;
        entries['$conversation'] = {'id': link.id, 'digest': link.digest};
        // Bounded even if old unpinned chats have been pruned automatically.
        while (entries.length > 64) {
          entries.remove(entries.keys.first);
        }
        await write(jsonEncode(data));
      });

  Future<void> forget([int? conversation]) => _serial(() async {
    final data = await _load();
    if (data == null) return;
    final entries = data['links'] as Map;
    if (conversation == null) {
      entries.clear();
    } else if (entries.remove('$conversation') == null) {
      return;
    }
    await write(jsonEncode(data));
  });

  Future<void> disconnect() => _serial(() => write(null));
}
