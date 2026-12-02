import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../store/app_stores.dart';
import '../store/prefs_store.dart';
import 'secure_storage.dart';

const extendedAccessKey = 'desktop_extended_access';
const storedAuthModeKey = 'auth_mode';
const storedBotSessionKey = 'bot_session';

/// Read the installation preference before the first Windows frame. Older
/// installs may have a saved session even when generation uses a direct key.
Future<bool> loadWindowsExtendedAccess(
  PrefsStore prefs, {
  Future<String?> Function(String key)? readCredential,
}) async {
  final explicit = prefs.get(extendedAccessKey);
  if (explicit != null) return explicit == '1';
  final read = readCredential ?? (key) => kSecureStorage.read(key: key);
  bool migrate = false;
  try {
    migrate = await read(storedAuthModeKey) == 'bot';
  } catch (_) {}
  if (!migrate) {
    try {
      final raw = await read(storedBotSessionKey);
      if (raw != null) {
        final data = jsonDecode(raw);
        migrate =
            data is Map &&
            data['sessionId'] is String &&
            (data['sessionId'] as String).isNotEmpty;
      }
    } catch (_) {}
  }
  if (migrate) await prefs.write(key: extendedAccessKey, value: '1');
  return migrate;
}

final initialExtendedAccessProvider = Provider<bool>(
  (_) => defaultTargetPlatform != TargetPlatform.windows,
);

final extendedAccessProvider = NotifierProvider<ExtendedAccess, bool>(
  ExtendedAccess.new,
);

class ExtendedAccess extends Notifier<bool> {
  @override
  bool build() => ref.watch(initialExtendedAccessProvider);

  Future<void> setEnabled(bool enabled) async {
    final prefs = ref.read(prefsStoreProvider);
    state = enabled;
    await prefs.write(key: extendedAccessKey, value: enabled ? '1' : '0');
  }
}
