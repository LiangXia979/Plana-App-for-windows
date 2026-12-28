import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plana_app/core/app_info.dart' show kAppVersion;
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/net/backend_http.dart';
import 'package:plana_app/core/platform/generation_trace.dart';
import 'package:plana_app/core/platform/session_history.dart';

const _origin = 'https://backend.test';
const _path = '/api/i/image-private.webp?fmt=png';
const _signed = 'https://storage.test/api/blob?sig=private%2Bvalue%3D&part=1';

enum _Outcome { ok }

http.Response _redirect(String location, [int code = 302]) => http.Response(
  '',
  code,
  headers: {'location': location, 'set-cookie': 'test=private'},
);

void main() {
  late List<http.Request> seen;
  setUp(() => seen = []);
  Future<Uint8List> fetch(
    http.Response Function(http.Request) reply, {
    String path = _path,
  }) => http.runWithClient(
    () => BackendClient(_origin).fetchResultImage(path),
    () => MockClient((request) async {
      seen.add(request);
      return reply(request);
    }),
  );

  test('首包或正文无响应时，空闲超时独立于请求的总时限', () async {
    for (final waitHeaders in [false, true]) {
      final response = Completer<http.StreamedResponse>();
      final stream = StreamController<List<int>>();
      if (!waitHeaders) {
        response.complete(http.StreamedResponse(stream.stream, 200));
        stream.add([137, 80]);
      }
      await expectLater(
        http.runWithClient(
          () => BackendClient(_origin)
              .fetchResultImage(
                _path,
                idleTimeout: const Duration(milliseconds: 40),
              )
              .timeout(const Duration(seconds: 2)),
          () => MockClient.streaming((request, _) => response.future),
        ),
        throwsA(
          isA<BackendException>().having(
            (e) => e.message,
            'message',
            contains('超时'),
          ),
        ),
      );
      if (waitHeaders) {
        response.complete(http.StreamedResponse(stream.stream, 200));
      }
      await stream.close();
    }
  });

  test('签名地址和首跳的 fmt 参数各自保留，跳转只发匿名 GET，日志不含地址', () async {
    final dir = Directory.systemTemp.createTempSync('plana-result-trace-');
    const id = '134371441230000000-643';
    SessionHistory.current = SessionHistory(dir, id);
    addTearDown(() {
      SessionHistory.current = null;
      dir.deleteSync(recursive: true);
    });
    await GenerationTrace.run(() async {
      final image = await fetch(
        (_) => switch (seen.length) {
          1 => _redirect('next?part=2'),
          2 => _redirect(_signed, 307),
          _ => MockClient.pngResponse(),
        },
      );
      expect(image, MockClient.pngResponse().bodyBytes);
      return _Outcome.ok;
    });
    expect(seen.map((r) => r.url.toString()), [
      '$_origin$_path',
      '$_origin/api/i/next?part=2',
      _signed,
    ]);
    expect(seen.first.headers[kAppVersionHeader], kAppVersion);
    for (final request in seen) {
      expect(request.method, 'GET');
      expect(request.followRedirects, isFalse);
      expect(request.headers['authorization'], isNull);
      expect(request.headers['cookie'], isNull);
    }
    for (final request in seen.skip(1)) {
      expect(request.headers[kAppVersionHeader], isNull);
    }
    final log = File('${dir.path}/$id.events').readAsStringSync();
    expect(log, contains('generation-result-redirect'));
    expect(log, contains('external-https'));
    expect(log, isNot(contains('private')));
    expect(log, isNot(contains('storage.test')));
  });

  test('允许三次跳转，保留 WebP 原始字节，兼容二进制和缺失类型', () async {
    final webp = File('test/fixtures/nai_sample.webp').readAsBytesSync();
    for (final headers in [
      <String, String>{},
      {'content-type': 'application/octet-stream'},
      {'content-type': 'image/webp'},
    ]) {
      seen.clear();
      final result = await fetch(
        (_) => switch (seen.length) {
          1 => _redirect('/a', 301),
          2 => _redirect('//storage.test/b', 303),
          3 => _redirect('c', 308),
          _ => http.Response.bytes(webp, 200, headers: headers),
        },
      );
      expect(result, webp);
      expect(seen.last.url.toString(), 'https://storage.test/c');
    }
  });

  test('缺失、无效、降级、内网或含凭据的目标均不会收到请求', () async {
    for (final location in [
      '',
      '   ',
      'http://storage.test/image',
      'https://u:pass@storage.test/i',
      'https://127.0.0.1/image',
      'https://0.0.0.0/image',
      'https://[::]/image',
      'https://[::1]/image',
      'https://localhost/a',
      'https://192.168.1.2/a',
      'https://[bad',
      'file:///tmp/a',
      'data:text/plain,a',
      'https://storage.test:70000/image',
    ]) {
      seen.clear();
      await expectLater(
        fetch(
          (_) =>
              location.isEmpty ? http.Response('', 302) : _redirect(location),
        ),
        throwsA(isA<BackendException>()),
      );
      expect(seen, hasLength(1), reason: location);
    }
  });

  test('首个结果地址不能改写后端域名', () async {
    for (final path in ['//wrong.test/a', '@wrong.test/a', _signed]) {
      await expectLater(
        fetch((_) => MockClient.pngResponse(), path: path),
        throwsA(isA<BackendException>()),
      );
    }
    expect(seen, isEmpty);
  });

  test('重复地址立即停止，不跟随第四次跳转', () async {
    await expectLater(
      fetch((_) => _redirect('$_path#fragment')),
      throwsA(isA<BackendException>()),
    );
    expect(seen, hasLength(1));
    seen.clear();
    await expectLater(
      fetch((_) => _redirect('/next/${seen.length}')),
      throwsA(isA<BackendException>()),
    );
    expect(seen, hasLength(4));
  });

  test('跳转后的登录页、伪装的图片、空响应都不能作为成图', () async {
    for (final type in [
      'text/html; charset=utf-8',
      'text/plain',
      'image/png',
      'application/octet-stream',
      null,
    ]) {
      seen.clear();
      await expectLater(
        fetch(
          (_) => seen.length == 1
              ? _redirect(_signed)
              : http.Response.bytes(
                  type == null ? [] : utf8.encode('<html>Login</html>'),
                  200,
                  headers: {'content-type': ?type},
                ),
        ),
        throwsA(
          isA<BackendException>().having(
            (e) => e.message,
            'message',
            contains('取结果图失败'),
          ),
        ),
      );
      expect(seen, hasLength(2));
    }
  });

  test('跳转响应没有声明文件大小时，读取到上限就停止', () async {
    var chunks = 0;
    Stream<List<int>> data() async* {
      final block = Uint8List(1024 * 1024);
      for (var i = 0; i < 70; i++) {
        chunks++;
        yield block;
      }
    }

    await expectLater(
      http.runWithClient(
        () => BackendClient(_origin).fetchResultImage(_path),
        () => MockClient.streaming((request, _) async {
          if (request.url.host == 'backend.test') {
            return http.StreamedResponse(
              const Stream.empty(),
              302,
              headers: {'location': _signed},
            );
          }
          return http.StreamedResponse(data(), 200);
        }),
      ),
      throwsA(
        isA<BackendException>().having(
          (e) => e.message,
          'message',
          contains('64 MB'),
        ),
      ),
    );
    expect(chunks, 65);
  });

  test('保留过期提示和其他失败状态，不把签名写进错误', () async {
    await expectLater(
      fetch((_) => http.Response('', 404)),
      throwsA(
        isA<BackendException>().having(
          (e) => e.message,
          'message',
          contains('过期'),
        ),
      ),
    );
    seen.clear();
    await expectLater(
      fetch(
        (_) =>
            seen.length == 1 ? _redirect(_signed) : http.Response(_signed, 403),
      ),
      throwsA(
        isA<BackendException>()
            .having((e) => e.status, 'status', 403)
            .having((e) => e.message, 'message', isNot(contains('private'))),
      ),
    );
  });

  test('其他 API 和带鉴权请求仍禁止跳转', () async {
    await http.runWithClient(
      () async {
        final client = backendHttpClient();
        try {
          await client.get(Uri.parse('$_origin/api/user/quota'));
          await client.get(
            Uri.parse('$_origin/task'),
            headers: {'Authorization': 'Bearer fake'},
          );
        } finally {
          client.close();
        }
      },
      () => MockClient((request) async {
        seen.add(request);
        return _redirect(_signed);
      }),
    );
    expect(seen, hasLength(2));
    expect(seen.every((r) => !r.followRedirects), isTrue);
  });
}
