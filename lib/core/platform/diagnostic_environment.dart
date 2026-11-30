import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/assistant/custom_endpoint.dart';
import '../app_info.dart';
import '../auth/auth_mode.dart';
import '../auth/bot_session_store.dart';
import '../auth/token_store.dart';
import '../net/network_proxy.dart';
import 'session_history.dart';
import 'windows_diagnostics.dart';

/// Project local settings before they enter either the clipboard or a ZIP.
/// Partial service initialization should still produce a useful snapshot.
final diagnosticEnvironmentProvider = FutureProvider<Map<String, Object?>>((
  ref,
) async {
  final service = ref.watch(windowsDiagnosticsProvider);
  final proxy = ref.watch(
    networkProxyProvider.select((value) => value.enabled),
  );
  final fields = <String, Future<Object?>>{
    'displayAdapters': service.displayAdapters(),
    'accountMode': ref
        .watch(authModeProvider.future)
        .then((x) => x?.name ?? 'unset'),
    'naiAccount': ref
        .watch(primaryNaiKeyProvider.future)
        .then((x) => x == null ? 'unset' : 'configured'),
    'botSession': ref
        .watch(botSessionProvider.future)
        .then(
          (x) => x == null
              ? 'unset'
              : x.expired
              ? 'expired'
              : 'configured',
        ),
    'enabledAiEndpoints': ref
        .watch(customEndpointsProvider.future)
        .then((xs) => xs.where((x) => x.enabled).length),
  };
  final values = await Future.wait(
    fields.entries.map((entry) async {
      try {
        return MapEntry(
          entry.key,
          await entry.value.timeout(const Duration(seconds: 3)),
        );
      } catch (_) {
        return MapEntry<String, Object?>(entry.key, null);
      }
    }),
  );
  return {
    'capturedUtc': DateTime.now().toUtc().toIso8601String(),
    'version': kAppVersion,
    'build': kAppBuild,
    'os': Platform.operatingSystemVersion,
    'abi': Abi.current().toString(),
    'proxyEnabled': proxy,
    ...Map.fromEntries(values),
  };
});

/// Save this session's configuration when it becomes available or changes.
/// An older report must never be filled using settings from the new process.
final recordDiagnosticEnvironmentProvider = Provider<void>((ref) {
  final service = ref.watch(windowsDiagnosticsProvider);
  final refresh = ref.invalidateSelf;
  service.addListener(refresh);
  ref.onDispose(() => service.removeListener(refresh));
  final history = SessionHistory.current;
  if (!service.recentEnabled || history == null) return;
  final environment = ref.watch(diagnosticEnvironmentProvider).asData?.value;
  if (environment != null) {
    history.recordEnvironment({
      ...environment,
      'detailedLogs': service.enabled,
      'briefHistory': service.recentEnabled,
    });
  }
});
