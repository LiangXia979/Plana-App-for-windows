import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../store/app_stores.dart';
import '../platform/diagnostic_operation.dart';

const kNetworkProxyKey = 'network_proxy';
const kDefaultNetworkProxyAddress = 'http://127.0.0.1:7890';

enum ProxySoftware { auto, clash, other }

/// WinHTTP returns either a single proxy or a semicolon-separated protocol map.
/// No PAC, credential-bearing URLs, SOCKS or DIRECT fallback chains.
typedef SystemProxy = ({String http, String https});

SystemProxy? parseSystemProxy(String raw) {
  if (raw.isEmpty || raw.contains('@')) return null;
  final entries = <String, String>{};
  try {
    for (final part in raw.split(';')) {
      if (part.trim().isEmpty) continue;
      final fields = part.trim().split('=');
      if (fields.length > 2) return null;
      final key = fields.length == 1 ? '*' : fields.first.trim().toLowerCase();
      if (!const {'*', 'http', 'https'}.contains(key)) continue;
      if (entries.containsKey(key)) return null;
      final value = fields.last.trim();
      entries[key] = NetworkProxySettings.normalizeAddress(
        value.contains('://') ? value : 'http://$value',
      );
    }
    final common = entries['*'];
    final http = entries['http'] ?? common;
    final https = entries['https'] ?? common;
    if (http == null && https == null) return null;
    return (http: http ?? https!, https: https ?? http!);
  } on FormatException {
    return null;
  }
}

Future<SystemProxy?> readSystemProxy() async {
  if (!Platform.isWindows) return null;
  try {
    final raw = await const MethodChannel('plana/proxy_assist')
        .invokeMethod<String>('readSystemProxy', const <String, Object>{})
        .timeout(const Duration(seconds: 2));
    return parseSystemProxy(raw ?? '');
  } on Exception {
    return null;
  }
}

final systemProxyReaderProvider = Provider<Future<SystemProxy?> Function()>(
  (ref) => readSystemProxy,
);

final systemProxyLifecycleProvider = Provider<void>((ref) {
  final listener = AppLifecycleListener(
    onResume: () {
      final settings = ref.read(networkProxyProvider);
      if (settings.enabled && settings.automatic) {
        unawaited(ref.read(networkProxyProvider.notifier).refreshSystem());
      }
    },
  );
  ref.onDispose(listener.dispose);
});

/// Transport settings are independent of NAI endpoint selection and credentials.
class NetworkProxySettings {
  const NetworkProxySettings({
    this.enabled = false,
    this.address = kDefaultNetworkProxyAddress,
    this.automatic = false,
    this.system,
    this.bypassLocal = true,
    this.software = ProxySoftware.auto,
  });

  final bool enabled;
  final String address;
  final bool automatic;
  // Resolved addresses belong to this Windows session only.
  final SystemProxy? system;
  String? get effectiveAddress => automatic ? system?.https : address;
  final bool bypassLocal;
  final ProxySoftware software;

  static String normalizeAddress(String input) {
    final value = input.trim();
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'http') {
      throw FormatException(l10nNow.proxyHttpAddress);
    }
    // Explicit port prevents a pasted dashboard/subscription URL silently using 80.
    final explicitPort = RegExp(r':(\d+)/?$').firstMatch(value);
    if (uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        explicitPort == null ||
        uri.port < 1 ||
        uri.port > 65535 ||
        !RegExp(r'^[a-zA-Z0-9.\-\[\]:]+$').hasMatch(uri.host)) {
      throw FormatException(l10nNow.proxyInvalidPort);
    }
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    return 'http://$host:${uri.port}';
  }

  NetworkProxySettings validated() => NetworkProxySettings(
    enabled: enabled,
    address: normalizeAddress(address),
    automatic: automatic,
    system: automatic ? system : null,
    bypassLocal: bypassLocal,
    software: software,
  );

  static NetworkProxySettings decode(String? raw) {
    if (raw == null) return const NetworkProxySettings();
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return NetworkProxySettings(
        enabled: json['enabled'] == true,
        address: json['address'] as String,
        automatic: json['automatic'] == true && Platform.isWindows,
        bypassLocal: json['bypassLocal'] != false,
        software:
            ProxySoftware.values
                .where((v) => v.name == json['software'])
                .firstOrNull ??
            ProxySoftware.auto,
      ).validated();
    } catch (_) {
      return const NetworkProxySettings();
    }
  }

  String encode() => jsonEncode({
    'enabled': enabled,
    'address': address,
    if (automatic) 'automatic': true,
    'bypassLocal': bypassLocal,
    'software': software.name,
  });

  NetworkProxySettings withSystem(SystemProxy? resolved) =>
      NetworkProxySettings(
        enabled: enabled,
        address: address,
        automatic: automatic,
        system: resolved,
        bypassLocal: bypassLocal,
        software: software,
      );

  String get directive => _directive(effectiveAddress);

  String _directive(String? selected) {
    if (selected == null) throw SocketException(l10nNow.proxySystemMissing);
    return 'PROXY ${normalizeAddress(selected).substring(7)}';
  }

  String findProxy(Uri uri) {
    // Preserve the SDK's existing environment-proxy behavior when switched off.
    if (!enabled) return HttpClient.findProxyFromEnvironment(uri);
    if (bypassLocal && isLocalProxyDestination(uri.host)) return 'DIRECT';
    // Never silently bypass a selected proxy on connection failure.
    if (automatic && (uri.scheme == 'http' || uri.scheme == 'ws')) {
      return _directive(system?.http);
    }
    return directive;
  }
}

DiagnosticRoute diagnosticRouteFor(Uri uri) {
  try {
    final override = HttpOverrides.current;
    if (override != null && override is! NetworkProxyOverrides) {
      return DiagnosticRoute.unknown;
    }
    final settings = override is NetworkProxyOverrides
        ? override.settings
        : const NetworkProxySettings();
    final decision = settings.findProxy(uri);
    if (decision == 'DIRECT') {
      return settings.enabled
          ? DiagnosticRoute.localBypass
          : DiagnosticRoute.direct;
    }
    return settings.enabled
        ? DiagnosticRoute.configuredProxy
        : DiagnosticRoute.environmentProxy;
  } catch (_) {
    return DiagnosticRoute.unknown;
  }
}

bool isLocalProxyDestination(String host) {
  var name = host.toLowerCase();
  if (name.startsWith('[') && name.endsWith(']')) {
    name = name.substring(1, name.length - 1);
  }
  if (name.endsWith('.')) name = name.substring(0, name.length - 1);
  if (name == 'localhost' ||
      name.endsWith('.localhost') ||
      name.endsWith('.local')) {
    return true;
  }
  final ip = InternetAddress.tryParse(name);
  if (ip == null) return false; // No blocking DNS or broad hostname bypass.
  if (ip.isLoopback || ip.isLinkLocal) return true;
  final bytes = ip.rawAddress;
  if (bytes.length == 16) {
    if ((bytes[0] & 0xfe) == 0xfc) return true; // IPv6 unique-local.
    // IPv4-mapped IPv6 addresses follow the IPv4 rule too.
    if (bytes.take(10).every((n) => n == 0) &&
        bytes[10] == 255 &&
        bytes[11] == 255) {
      return isLocalProxyDestination(bytes.skip(12).join('.'));
    }
    return false;
  }
  return bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168);
}

/// Installed before runApp: package:http, raw HTTP/SSE, images and WebSockets
/// all use this factory. Existing clients read the current route per new request;
/// in-flight requests/connections are not cancelled when settings change.
class NetworkProxyOverrides extends HttpOverrides {
  NetworkProxyOverrides(this.settings);
  NetworkProxySettings settings;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) => settings.findProxy(uri);
}

final networkProxyRuntimeProvider = Provider<NetworkProxyOverrides>((ref) {
  String? raw;
  try {
    raw = ref.read(prefsStoreProvider).get(kNetworkProxyKey);
  } catch (_) {
    // Standalone widget tests may not install AppStores.
    raw = null;
  }
  return NetworkProxyOverrides(NetworkProxySettings.decode(raw));
});

final networkProxyProvider =
    NotifierProvider<NetworkProxyNotifier, NetworkProxySettings>(
      NetworkProxyNotifier.new,
    );

class NetworkProxyNotifier extends Notifier<NetworkProxySettings> {
  int _readId = 0;

  @override
  NetworkProxySettings build() =>
      ref.read(networkProxyRuntimeProvider).settings;

  /// Refresh in memory only. A late lookup must not undo a switch to manual.
  Future<SystemProxy?> refreshSystem() => _refreshSystem(++_readId);

  Future<SystemProxy?> _refreshSystem(int id) async {
    final resolved = await ref.read(systemProxyReaderProvider)();
    if (ref.mounted &&
        id == _readId &&
        state.automatic &&
        resolved != state.system) {
      final next = state.withSystem(resolved);
      ref.read(networkProxyRuntimeProvider).settings = next;
      state = next;
    }
    return resolved;
  }

  /// Toggle the applied connection, without committing a page's draft fields.
  Future<void> setEnabled(bool enabled) async {
    if (enabled && state.automatic) {
      final id = ++_readId;
      await _refreshSystem(id);
      // A newer toggle or configuration save also supersedes this enable.
      if (!ref.mounted || id != _readId) return;
    }
    await save(
      NetworkProxySettings(
        enabled: enabled,
        address: state.address,
        automatic: state.automatic,
        system: state.system,
        bypassLocal: state.bypassLocal,
        software: state.software,
      ),
    );
  }

  /// Saving connection details never changes whether the proxy is enabled.
  Future<void> saveConfiguration({
    required String address,
    required bool bypassLocal,
    required ProxySoftware software,
    bool? automatic,
    SystemProxy? system,
  }) => save(
    NetworkProxySettings(
      enabled: state.enabled,
      address: address,
      automatic: automatic ?? state.automatic,
      system: automatic == null ? state.system : system,
      bypassLocal: bypassLocal,
      software: software,
    ),
  );

  Future<void> save(NetworkProxySettings next) async {
    next = next.validated();
    if (next.enabled && next.effectiveAddress == null) {
      throw FormatException(l10nNow.proxySystemMissing);
    }
    _readId++;
    ref.read(networkProxyRuntimeProvider).settings = next;
    state = next;
    final prefs = ref.read(prefsStoreProvider);
    await prefs.write(key: kNetworkProxyKey, value: next.encode());
    // PrefsStore retains failed writes for retry; don't report them as saved.
    await prefs.idle;
  }
}

typedef ProxyProbe = Future<String> Function(NetworkProxySettings settings);
final networkProxyProbeProvider = Provider<ProxyProbe>(
  (ref) => testNetworkProxy,
);

/// Probe the typed proxy, without changing saved settings or sending credentials.
/// A real HTTPS response proves CONNECT + TLS, not merely an open local TCP port.
Future<String> testNetworkProxy(
  NetworkProxySettings settings, {
  Uri? target,
  Duration timeout = const Duration(seconds: 10),
  SecurityContext? securityContext,
}) async {
  final validated = settings.validated();
  final diagnostic = DiagnosticOperation(
    DiagnosticKind.proxyProbe,
    route: DiagnosticRoute.configuredProxy,
  )..start(DiagnosticPhase.request);
  final client =
      NetworkProxyOverrides(validated).createHttpClient(securityContext)
        ..findProxy = ((uri) => validated._directive(
          validated.automatic && uri.scheme == 'http'
              ? validated.system?.http
              : validated.effectiveAddress,
        ))
        ..connectionTimeout = timeout;
  try {
    return await (() async {
      final request = await client.headUrl(
        target ?? Uri.parse('https://image.novelai.net/'),
      );
      request.followRedirects = false;
      final response = await request.close();
      await response.drain<void>();
      diagnostic.end(
        response.statusCode == 407
            ? DiagnosticOutcome.proxyAuth
            : DiagnosticOutcome.ok,
        status: response.statusCode,
      );
      if (response.statusCode == 407) {
        return l10nNow.proxyAuthRequired;
      }
      return l10nNow.proxyProbeResponse(response.statusCode);
    })().timeout(timeout);
  } on TimeoutException catch (error) {
    diagnostic.fail(error);
    return l10nNow.proxyProbeTimeout;
  } on SocketException catch (error) {
    diagnostic.fail(error);
    return l10nNow.proxyProbeOffline;
  } on HandshakeException catch (error) {
    diagnostic.fail(error);
    return l10nNow.proxyProbeTls;
  } on HttpException catch (error) {
    // Dart rejects a failed CONNECT before exposing an HttpClientResponse.
    if (RegExp(
      r'failed to establish tunnel \(407(?:\s|\))',
    ).hasMatch(error.message.toLowerCase())) {
      diagnostic.end(DiagnosticOutcome.proxyAuth, status: 407);
      return l10nNow.proxyAuthRequired;
    }
    diagnostic.fail(error);
    return l10nNow.proxyProbeFailed;
  } catch (error) {
    diagnostic.fail(error);
    rethrow;
  } finally {
    client.close(force: true);
  }
}
