import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../store/app_stores.dart' show prefsStoreProvider;

import '../auth/secure_storage.dart';
import 'google_drive_oauth.dart';

export 'google_drive_oauth.dart'
    show DriveException, DriveDesktopClient, kDriveScope;

const _clientKey = 'desktop_google_drive_client';
const _activeClientKey = 'desktop_google_drive_authorized_client';
const _refreshKey = 'desktop_google_drive_refresh';
const _emailKey = 'google_drive_email';
const _personalClientIdKey = 'desktop_google_drive_selected_personal_client';
const _accountClientIdKey = 'desktop_google_drive_account_client_id';

final bundledDriveClientProvider = Provider<DriveDesktopClient?>(
  (ref) => DriveDesktopClient.fromBuild(),
);

final desktopDriveOAuthProvider = Provider<DesktopDriveOAuth>((ref) {
  final httpClient = _NoRedirectDriveClient(http.Client());
  ref.onDispose(httpClient.close);
  return DesktopDriveOAuth(httpClient);
});

final googleDriveAuthProvider = NotifierProvider<GoogleDriveAuth, String?>(
  GoogleDriveAuth.new,
);

class GoogleDriveAuth extends Notifier<String?> {
  DriveGrant? _access;
  Future<DriveGrant>? _refreshing;
  Future<DriveGrant>? _consent;
  int _sessionRevision = 0;
  Future<void> _sessionWrites = Future.value();

  Future<T> _writeSession<T>(Future<T> Function() change) {
    final next = _sessionWrites.then((_) => change());
    _sessionWrites = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  void _checkRevision(int revision) {
    if (revision != _sessionRevision) {
      throw const DriveException('Google 账号已切换，请重试');
    }
  }

  DesktopDriveOAuth get _oauth => ref.read(desktopDriveOAuthProvider);

  String? get backupScope {
    final email = state;
    if (email == null) return null;
    final clientId = ref.read(prefsStoreProvider).get(_accountClientIdKey);
    return jsonEncode([clientId, email.trim().toLowerCase()]);
  }

  @override
  String? build() {
    final prefs = ref.read(prefsStoreProvider);
    final selected =
        prefs.get(_personalClientIdKey) ??
        ref.watch(bundledDriveClientProvider)?.id;
    // Older builds stored an email without identifying its Google project.
    if (selected != null && prefs.get(_accountClientIdKey) != selected) {
      return null;
    }
    return prefs.get(_emailKey);
  }

  Future<DriveDesktopClient?> _selectedClient() async {
    final personalId = ref.read(prefsStoreProvider).get(_personalClientIdKey);
    final bundled = ref.read(bundledDriveClientProvider);
    if (personalId == null && bundled != null) return bundled;
    final raw = await ref.read(secureStorageProvider).read(key: _clientKey);
    if (raw == null) return null;
    final personal = DriveDesktopClient.parse(raw);
    return personalId == null || personal.id == personalId ? personal : null;
  }

  Future<bool> hasClient() async => await _selectedClient() != null;

  Future<void> configure(String json) async {
    if (state != null) throw const DriveException('更换客户端配置前请先断开 Google 账号');
    final client = DriveDesktopClient.parse(json);
    _sessionRevision++;
    await _writeSession(() async {
      await ref
          .read(secureStorageProvider)
          .write(key: _clientKey, value: client.encode());
      await ref
          .read(prefsStoreProvider)
          .write(key: _personalClientIdKey, value: client.id);
    });
  }

  Future<void> useBundledClient() async {
    if (state != null) throw const DriveException('更换客户端配置前请先断开 Google 账号');
    _sessionRevision++;
    await _writeSession(() async {
      await ref.read(prefsStoreProvider).delete(key: _personalClientIdKey);
      await ref.read(secureStorageProvider).delete(key: _clientKey);
    });
  }

  Future<DriveDesktopClient> _activeClient() async {
    final selected = await _selectedClient();
    final raw = await ref
        .read(secureStorageProvider)
        .read(key: _activeClientKey);
    if (raw != null) {
      final active = DriveDesktopClient.parse(raw);
      final owner = ref.read(prefsStoreProvider).get(_accountClientIdKey);
      if ((owner != null && active.id != owner) ||
          (selected != null && active.id != selected.id)) {
        throw const DriveException('Google 客户端已更换，请重新登录');
      }
      return active;
    }
    if (selected != null) return selected;
    throw const DriveException('请重新连接 Google 账号');
  }

  Future<bool> connect() async {
    final revision = ++_sessionRevision;
    await _sessionWrites;
    final client = await _selectedClient();
    if (client == null) {
      throw const DriveException('本版本尚未配置 Google 登录。可在高级设置中导入桌面客户端配置。');
    }
    _checkRevision(revision);
    return await _authorize(client, revision) != null;
  }

  Future<DriveGrant?> _authorize(
    DriveDesktopClient client,
    int revision, {
    String? account,
  }) async {
    final grant = await _oauth.authorize(client, loginHint: account);
    if (grant == null) return null;
    final refresh = grant.refresh;
    if (refresh == null || refresh.isEmpty) {
      throw const DriveException('未获得离线授权，请重新连接');
    }
    final email = await _oauth.accountLabel(grant.access);
    if (account != null && email.toLowerCase() != account.toLowerCase()) {
      throw const DriveException('请选择原先连接的 Google 账号后重试');
    }
    await _writeSession(() async {
      _checkRevision(revision);
      final storage = ref.read(secureStorageProvider);
      final prefs = ref.read(prefsStoreProvider);
      // An interruption while changing projects must leave a signed-out session.
      if (prefs.get(_emailKey) != null) {
        await prefs.delete(key: _emailKey);
        await prefs.idle;
      }
      await storage.write(key: _refreshKey, value: refresh);
      await storage.write(key: _activeClientKey, value: client.encode());
      await prefs.write(key: _accountClientIdKey, value: client.id);
      await prefs.write(key: _emailKey, value: email);
      await prefs.idle;
      _checkRevision(revision);
      _access = grant;
      state = email;
    });
    return grant;
  }

  Future<void> disconnect() async {
    _sessionRevision++;
    _access = null;
    state = null;
    final refresh = await _writeSession(() async {
      final storage = ref.read(secureStorageProvider);
      final token = await storage.read(key: _refreshKey);
      await storage.delete(key: _refreshKey);
      await storage.delete(key: _activeClientKey);
      await ref.read(prefsStoreProvider).delete(key: _emailKey);
      await ref.read(prefsStoreProvider).delete(key: _accountClientIdKey);
      return token;
    });
    if (refresh != null) {
      try {
        await _oauth.revoke(refresh);
      } catch (_) {}
    }
  }

  Future<String> token({bool interactive = false}) async {
    final account = state;
    if (account == null) throw const DriveException('请连接 Google 账号');
    final revision = _sessionRevision;
    final access = _access;
    if (access != null &&
        access.expires.isAfter(
          DateTime.now().add(const Duration(minutes: 1)),
        )) {
      return access.access;
    }
    final pending = _refreshing ??= _refresh(revision);
    try {
      return (await pending).access;
    } on DriveConsentRequired {
      if (!interactive ||
          revision != _sessionRevision ||
          !account.contains('@')) {
        rethrow;
      }
      final consent = _consent ??= _renewConsent(account, revision);
      try {
        return (await consent).access;
      } finally {
        if (identical(_consent, consent)) _consent = null;
      }
    } finally {
      if (identical(pending, _refreshing)) _refreshing = null;
    }
  }

  Future<DriveGrant> _renewConsent(String account, int revision) async {
    final client = await _activeClient();
    _checkRevision(revision);
    final grant = await _authorize(client, revision, account: account);
    if (grant == null) throw const DriveException('已取消 Google 授权');
    return grant;
  }

  Future<DriveGrant> _refresh(int revision) async {
    final storage = ref.read(secureStorageProvider);
    final refresh = await storage.read(key: _refreshKey);
    if (refresh == null) throw const DriveConsentRequired();
    final grant = await _oauth.exchange(await _activeClient(), {
      'grant_type': 'refresh_token',
      'refresh_token': refresh,
    });
    await _writeSession(() async {
      _checkRevision(revision);
      if (await storage.read(key: _refreshKey) != refresh) {
        throw const DriveException('Google 账号已切换，请重试');
      }
      if (grant.refresh != null && grant.refresh != refresh) {
        await storage.write(key: _refreshKey, value: grant.refresh);
      }
      _access = grant;
    });
    return grant;
  }

  Future<void> dropToken(String token) async {
    if (_access?.access == token) _access = null;
  }
}

/// [props] 是建文件时附上的 appProperties。
typedef DriveFile = ({
  String id,
  String name,
  int size,
  Map<String, String> props,
});

abstract interface class DriveFiles {
  void close();
  Future<List<DriveFile>> list({String? nameContains});
  Future<int?> free();
  Future<String> createBytes(
    String name,
    Uint8List bytes, {
    String mime = 'application/octet-stream',
    Map<String, String>? props,
    void Function(int sent)? onSent,
  });
  Future<String> createFile(
    String name,
    File file, {
    String mime = 'application/octet-stream',
    void Function(int sent)? onSent,
  });
  Future<Uint8List> download(String id);
  Future<void> delete(String id);
}

/// 云端硬盘隐藏数据区的文件接口。令牌失效自动换一次。
class DriveClient implements DriveFiles {
  /// [interactive] = 第一次取令牌时允许弹授权(用户刚点过按钮)。
  DriveClient(this._auth, {this._interactive = false})
    : _revision = _auth._sessionRevision;

  final GoogleDriveAuth _auth;
  final int _revision;
  bool _interactive;
  String? _token;
  final http.Client _http = _NoRedirectDriveClient(http.Client());

  static const _api = 'https://www.googleapis.com/drive/v3';
  static const _upload = 'https://www.googleapis.com/upload/drive/v3/files';

  /// 校验分段上传会话地址:只允许 HTTPS 且主机属于 googleapis.com。
  @visibleForTesting
  static Uri validateUploadSessionUri(String raw) {
    final uri = Uri.tryParse(raw);
    final host = uri?.host.toLowerCase() ?? '';
    final validHost =
        host == 'googleapis.com' ||
        (host.length > '.googleapis.com'.length &&
            host.endsWith('.googleapis.com') &&
            !host.startsWith('.'));
    if (uri == null ||
        !uri.hasScheme ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.userInfo.isNotEmpty ||
        !validHost) {
      throw DriveException('Google 云端硬盘上传地址异常');
    }
    return uri;
  }

  /// 超过这个大小分段续传。
  static const _single = 5 << 20;

  /// 每段大小(须是 256KB 的整数倍)。
  static const _chunk = 8 << 20;

  @override
  void close() => _http.close();

  Future<http.Response> _send(
    Future<http.Response> Function(Map<String, String> auth) request, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    for (var attempt = 0; ; attempt++) {
      _auth._checkRevision(_revision);
      final token = _token ??= await _auth.token(interactive: _interactive);
      _auth._checkRevision(_revision);
      _interactive = false;
      final http.Response r;
      try {
        r = await request({'Authorization': 'Bearer $token'}).timeout(timeout);
      } on TimeoutException {
        throw DriveException('连接 Google 超时,请检查网络');
      } catch (_) {
        throw DriveException('连不上 Google,请检查网络');
      }
      _auth._checkRevision(_revision);
      if (r.statusCode == 401 && attempt == 0) {
        await _auth.dropToken(token);
        _token = null;
        continue;
      }
      if ((r.statusCode >= 200 && r.statusCode < 300) || r.statusCode == 308) {
        return r;
      }
      throw DriveException(_errText(r), status: r.statusCode);
    }
  }

  static String _errText(http.Response r) {
    var reason = '';
    try {
      final e = (jsonDecode(r.body) as Map)['error'] as Map;
      reason = '${((e['errors'] as List?)?.firstOrNull as Map?)?['reason']}';
    } catch (_) {}
    return switch (reason) {
      'storageQuotaExceeded' => 'Google 云端硬盘空间不足',
      'rateLimitExceeded' || 'userRateLimitExceeded' => 'Google 云端硬盘请求太频繁,稍后再试',
      _ => 'Google 云端硬盘出错(${r.statusCode})',
    };
  }

  static Duration _sendTimeout(int bytes) =>
      Duration(seconds: 60 + bytes ~/ 50000);

  /// 隐藏数据区的全部文件;[nameContains] 只列名字含它的。
  @override
  Future<List<DriveFile>> list({String? nameContains}) async {
    final out = <DriveFile>[];
    String? page;
    do {
      final q = {
        'spaces': 'appDataFolder',
        'fields': 'nextPageToken,files(id,name,size,appProperties)',
        'pageSize': '1000',
        if (nameContains != null) 'q': "name contains '$nameContains'",
        'pageToken': ?page,
      };
      final r = await _send(
        (h) => _http.get(
          Uri.parse('$_api/files').replace(queryParameters: q),
          headers: h,
        ),
      );
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      for (final f in (j['files'] as List?) ?? const []) {
        if (f is! Map) continue;
        out.add((
          id: '${f['id']}',
          name: '${f['name']}',
          size: int.tryParse('${f['size']}') ?? 0,
          props: {
            for (final e in ((f['appProperties'] as Map?) ?? const {}).entries)
              '${e.key}': '${e.value}',
          },
        ));
      }
      page = j['nextPageToken'] as String?;
    } while (page != null);
    return out;
  }

  /// 剩余空间(字节);null = 不限。
  @override
  Future<int?> free() async {
    final r = await _send(
      (h) => _http.get(
        Uri.parse('$_api/about?fields=storageQuota(limit,usage)'),
        headers: h,
      ),
    );
    final q = (jsonDecode(r.body) as Map)['storageQuota'] as Map?;
    final limit = int.tryParse('${q?['limit']}');
    if (limit == null) return null;
    return limit - (int.tryParse('${q?['usage']}') ?? 0);
  }

  /// 新建文件,返回 id。[props] 附在文件上(列文件时能读到),[onSent] 报已传字节。
  @override
  Future<String> createBytes(
    String name,
    Uint8List bytes, {
    String mime = 'application/octet-stream',
    Map<String, String>? props,
    void Function(int sent)? onSent,
  }) => _create(
    name,
    bytes.length,
    (offset, n) async => Uint8List.sublistView(bytes, offset, offset + n),
    mime,
    props,
    onSent,
  );

  @override
  Future<String> createFile(
    String name,
    File file, {
    String mime = 'application/octet-stream',
    void Function(int sent)? onSent,
  }) async {
    final raf = await file.open();
    try {
      return await _create(
        name,
        await raf.length(),
        (offset, n) async {
          await raf.setPosition(offset);
          return raf.read(n);
        },
        mime,
        null,
        onSent,
      );
    } finally {
      await raf.close();
    }
  }

  Future<String> _create(
    String name,
    int size,
    Future<Uint8List> Function(int offset, int n) read,
    String mime,
    Map<String, String>? props,
    void Function(int sent)? onSent,
  ) async {
    final meta = jsonEncode({
      'name': name,
      'parents': ['appDataFolder'],
      'appProperties': ?props,
    });
    if (size <= _single) {
      final boundary = 'plana${DateTime.now().microsecondsSinceEpoch}';
      final body =
          (BytesBuilder(copy: false)
                ..add(
                  utf8.encode(
                    '--$boundary\r\n'
                    'Content-Type: application/json; charset=UTF-8\r\n\r\n'
                    '$meta\r\n'
                    '--$boundary\r\nContent-Type: $mime\r\n\r\n',
                  ),
                )
                ..add(await read(0, size))
                ..add(utf8.encode('\r\n--$boundary--')))
              .takeBytes();
      final r = await _send(
        (h) => _http.post(
          Uri.parse('$_upload?uploadType=multipart&fields=id'),
          headers: {
            ...h,
            'Content-Type': 'multipart/related; boundary=$boundary',
          },
          body: body,
        ),
        timeout: _sendTimeout(body.length),
      );
      return _done(r, size, onSent);
    }

    final init = await _send(
      (h) => _http.post(
        Uri.parse('$_upload?uploadType=resumable&fields=id'),
        headers: {
          ...h,
          'Content-Type': 'application/json; charset=UTF-8',
          'X-Upload-Content-Type': mime,
          'X-Upload-Content-Length': '$size',
        },
        body: meta,
      ),
    );
    final session = init.headers['location'];
    if (session == null) throw DriveException('Google 云端硬盘没给上传地址');
    final sessionUri = validateUploadSessionUri(session);
    var offset = 0;
    var retries = 0;
    while (true) {
      final n = min(_chunk, size - offset);
      final chunk = await read(offset, n);
      final http.Response r;
      try {
        r = await _send(
          (h) => _http.put(
            sessionUri,
            headers: {
              ...h,
              'Content-Range': 'bytes $offset-${offset + n - 1}/$size',
            },
            body: chunk,
          ),
          timeout: _sendTimeout(n),
        );
      } on DriveException catch (e) {
        // 断网 / 超时:问一下传到哪了,从那接着传
        if (e.status != null || ++retries > 3) rethrow;
        final s = await _send(
          (h) => _http.put(
            sessionUri,
            headers: {...h, 'Content-Range': 'bytes */$size'},
          ),
        );
        if (s.statusCode != 308) return _done(s, size, onSent);
        offset = _rangeEnd(s.headers['range']);
        continue;
      }
      if (r.statusCode != 308) return _done(r, size, onSent);
      offset = _rangeEnd(r.headers['range']);
      onSent?.call(offset);
    }
  }

  static String _done(
    http.Response r,
    int size,
    void Function(int sent)? onSent,
  ) {
    onSent?.call(size);
    return '${(jsonDecode(r.body) as Map)['id']}';
  }

  /// 「bytes=0-524287」→ 下一段起点;没有 = 一个字节都没收到。
  static int _rangeEnd(String? range) {
    final end = int.tryParse(range?.split('-').last ?? '');
    return end == null ? 0 : end + 1;
  }

  @override
  Future<Uint8List> download(String id) async => (await _send(
    (h) => _http.get(Uri.parse('$_api/files/$id?alt=media'), headers: h),
    timeout: const Duration(minutes: 5),
  )).bodyBytes;

  /// v2 exposes the file ETag in metadata. A concurrent password reset must
  /// never silently replace another device's newer key envelope.
  Future<void> replaceEnvelope(
    String id,
    Uint8List expected,
    Uint8List next,
  ) async {
    final metadata = await _send(
      (h) => _http.get(
        Uri.https('www.googleapis.com', '/drive/v2/files/$id', {
          'fields': 'etag',
        }),
        headers: h,
      ),
    );
    final etag = (jsonDecode(metadata.body) as Map)['etag'];
    if (etag is! String ||
        etag.isEmpty ||
        !listEquals(await download(id), expected)) {
      throw const DriveException('Drive header changed', status: 412);
    }
    await _send(
      (h) => _http.put(
        Uri.https('www.googleapis.com', '/upload/drive/v2/files/$id', {
          'uploadType': 'media',
          'newRevision': 'false',
        }),
        headers: {
          ...h,
          'If-Match': etag,
          'Content-Type': 'application/octet-stream',
        },
        body: next,
      ),
    );
  }

  @override
  Future<void> delete(String id) async {
    try {
      await _send(
        (h) => _http.delete(Uri.parse('$_api/files/$id'), headers: h),
      );
    } on DriveException catch (e) {
      if (e.status != 404) rethrow;
    }
  }
}

class _NoRedirectDriveClient extends http.BaseClient {
  _NoRedirectDriveClient(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.followRedirects = false;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
