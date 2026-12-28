import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart' show MockClient;
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/net/bot_connection_trace.dart';
import 'package:plana_app/core/net/bot_socket.dart';
import 'package:plana_app/core/net/bot_stream.dart';
import 'package:plana_app/core/net/gen_abort.dart';
import 'package:plana_app/core/platform/diagnostic_operation.dart';
import 'package:plana_app/core/platform/session_history.dart';
import 'package:plana_app/core/util/runtime_diagnostics.dart';

class _RealHttp extends HttpOverrides {}

/// 假后端:`/ws/bot` 照服务端协议应答;[pushResult] 为 true 时在完成消息前推成图帧
/// (新服务端),否则只给 URL(旧服务端)。`/api/i/*` 回 [png] 并记下被取过。
Future<({HttpServer server, List<String> fetched, List<Map> binds})>
_fakeBackend(
  Uint8List png, {
  required bool pushResult,
  bool redirect = false,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final fetched = <String>[];
  final binds = <Map>[];
  server.listen((req) async {
    if (req.uri.path == '/ws/bot') {
      final ws = await WebSocketTransformer.upgrade(req);
      ws.listen((m) {
        final j = jsonDecode(m as String) as Map;
        switch (j['action']) {
          case 'bind_session':
            binds.add(j);
            ws.add(jsonEncode({'action': 'session_bound', 'success': true}));
          case 'subscribe_task':
            final tid = j['task_id'] as String;
            ws.add(
              jsonEncode({
                'action': 'task_update',
                'task_id': tid,
                'status': 'generating',
              }),
            );
            ws.add(
              jsonEncode({
                'action': 'subscribed',
                'task_id': tid,
                'success': true,
              }),
            );
            if (pushResult) {
              ws.add(
                Uint8List.fromList([
                  1, 2, 0, 0, 0, 1, 1, 0, //
                  ...ascii.encode(tid).take(16),
                  ...List.filled(16 - tid.length, 0),
                  ...png,
                ]),
              );
            }
            ws.add(
              jsonEncode({
                'action': 'task_update',
                'task_id': tid,
                'status': 'completed',
                'result': {'type': 'url', 'url': '/api/i/abc.png', 'count': 1},
              }),
            );
        }
      });
    } else if (req.uri.path.startsWith('/api/i/')) {
      fetched.add(req.uri.toString());
      if (redirect) {
        await req.response.redirect(Uri.parse('/storage/image?sig=local'));
        return;
      }
      req.response.add(png);
      await req.response.close();
    } else if (req.uri.path == '/storage/image') {
      fetched.add(req.uri.toString());
      req.response.headers.contentType = ContentType('image', 'png');
      req.response.add(MockClient.pngResponse().bodyBytes);
      await req.response.close();
    } else {
      req.response.statusCode = 404;
      await req.response.close();
    }
  });
  return (server: server, fetched: fetched, binds: binds);
}

void main() {
  final png = MockClient.pngResponse().bodyBytes;

  Future<void> withRealHttp(Future<void> Function() body) =>
      HttpOverrides.runWithHttpOverrides(body, _RealHttp());

  tearDown(() {
    BotSocket.instance
      ..ackTimeout = const Duration(seconds: 8)
      ..busyAckTimeout = const Duration(seconds: 25)
      ..stop();
  });

  group('Bot diagnostics', () {
    late Directory root;
    late RuntimeDiagnostics detail;
    const session = '134371441230000000-417';
    setUp(() {
      root = Directory.systemTemp.createTempSync('plana-bot-trace-');
      SessionHistory.current = SessionHistory(root, session);
      RuntimeDiagnostics.current = detail = RuntimeDiagnostics.open(
        root,
        shareable: true,
      )!;
    });
    tearDown(() {
      BotSocket.instance.stop();
      SessionHistory.current = null;
      detail.dispose();
      root.deleteSync(recursive: true);
    });
    List<Map> events() {
      final file = File('${root.path}/$session.events');
      for (final log in [file, detail.file]) {
        expect(log.readAsStringSync(), isNot(contains('bot-canary')));
        expect(log.readAsStringSync(), isNot(contains('127.0.0.1')));
      }
      return file
          .readAsLinesSync()
          .map((line) => jsonDecode(line) as Map)
          .toList();
    }

    test(
      'subscription recovery requires confirmation, and a new journal starts fresh',
      () {
        const base = 'https://bot-canary.invalid';
        final trace = BotConnectionTrace();
        void failed() => trace.failed(
          base,
          DiagnosticPhase.subscription,
          outcome: DiagnosticOutcome.timeout,
          elapsed: const Duration(seconds: 5),
        );
        failed();
        trace.connected(hasSubscriptions: true);
        trace.received();
        expect(events().single['outcome'], 'timeout');
        trace.received(subscribed: true);
        expect(events().last['outcome'], 'recovered');
        failed();
        final oldOp = events().last['op'];
        SessionHistory.current = null;
        failed();
        SessionHistory.current = SessionHistory(root, session);
        failed();
        expect(events().last['op'], isNot(oldOp));
        expect(events().last['retries'], 0);
      },
    );

    test(
      'repeat failures are sampled, changes and exact recovery count survive',
      () {
        final trace = BotConnectionTrace();
        const base = 'https://bot-canary.invalid';
        for (var i = 0; i < 9; i++) {
          trace.failed(
            base,
            DiagnosticPhase.connect,
            error: const HandshakeException('bot-canary'),
            elapsed: const Duration(milliseconds: 25),
          );
        }
        trace.failed(
          base,
          DiagnosticPhase.connect,
          error: const SocketException('bot-canary'),
          elapsed: Duration.zero,
        );
        trace.failed(
          base,
          DiagnosticPhase.heartbeat,
          error: TimeoutException('bot-canary'),
          elapsed: const Duration(seconds: 60),
        );
        trace.connected();
        trace.received();
        trace.connected();
        final rows = events();
        expect(rows.map((r) => r['retries']), [0, 1, 3, 7, 9, 10, 11]);
        expect(rows.map((r) => r['op']).toSet(), hasLength(1));
        expect(rows.first['outcome'], 'tls');
        expect(rows.first['attemptMs'], 25);
        expect(rows[4]['outcome'], 'socket');
        expect(rows[5]['phase'], 'heartbeat');
        expect(rows[5]['outcome'], 'timeout');
        expect(rows.last['outcome'], 'recovered');
        trace.failed(
          base,
          DiagnosticPhase.subscription,
          outcome: DiagnosticOutcome.timeout,
          elapsed: Duration.zero,
        );
        trace.reset();
        trace.connected();
        expect(events().last['outcome'], 'timeout');
      },
    );

    test(
      'a failed upgrade retries on loopback and logs one recovery',
      () => withRealHttp(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final bound = Completer<void>();
        var seen = 0;
        server.listen((request) async {
          if (++seen == 1) {
            request.response.statusCode = 503;
            await request.response.close();
            return;
          }
          final socket = await WebSocketTransformer.upgrade(request);
          socket.listen((_) {
            if (!bound.isCompleted) bound.complete();
          });
        });
        try {
          BotSocket.instance.warm(
            'http://127.0.0.1:${server.port}',
            'bot-canary',
            resident: true,
          );
          await bound.future.timeout(const Duration(seconds: 8));
          final rows = events();
          expect(rows.map((e) => e['event']), [
            'diagnostic-failure',
            'diagnostic-end',
          ]);
          expect(rows.first['phase'], 'connect');
          expect(rows.first['http'], 503);
          expect(rows.last['outcome'], 'recovered');
          expect(rows.last['retries'], 1);
        } finally {
          BotSocket.instance.stop();
          await server.close(force: true);
        }
      }),
    );
  });

  test('任务完成只给 URL，结果图经 302 跳转后一次取回', () async {
    await withRealHttp(() async {
      final b = await _fakeBackend(png, pushResult: false, redirect: true);
      addTearDown(() => b.server.close(force: true));
      final base = 'http://127.0.0.1:${b.server.port}';
      final out = await streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'abcd0000abcd0000',
        client: BackendClient(base),
      );
      expect(out.single, png);
      expect(b.fetched, ['/api/i/abc.png', '/storage/image?sig=local']);
    });
  });

  test('新服务端推成图帧:直接用,不再下载;绑定时带 result_frames', () async {
    await withRealHttp(() async {
      final b = await _fakeBackend(png, pushResult: true);
      addTearDown(() => b.server.close(force: true));
      final base = 'http://127.0.0.1:${b.server.port}';
      final out = await streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'abcd1234abcd1234',
        client: BackendClient(base),
      );
      expect(out.single, png);
      expect(b.fetched, isEmpty);
      expect(b.binds.single['result_frames'], isTrue);
    });
  });

  test('推送的 WebP 无法还原时，通过 302 取回服务端转换的 PNG', () async {
    await withRealHttp(() async {
      final broken = Uint8List.fromList(ascii.encode('RIFF0000WEBP'));
      final b = await _fakeBackend(broken, pushResult: true, redirect: true);
      addTearDown(() => b.server.close(force: true));
      final base = 'http://127.0.0.1:${b.server.port}';
      final out = await streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'abcf0000abcf0000',
        client: BackendClient(base),
      );
      expect(out.single, png);
      expect(b.fetched, ['/api/i/abc.png?fmt=png', '/storage/image?sig=local']);
    });
  });

  test('成图是 WebP(推帧或下载):交出去的是还原好的 PNG', () async {
    final webp = File('test/fixtures/nai_sample.webp').readAsBytesSync();
    for (final push in [true, false]) {
      await withRealHttp(() async {
        final b = await _fakeBackend(webp, pushResult: push);
        addTearDown(() => b.server.close(force: true));
        final base = 'http://127.0.0.1:${b.server.port}';
        final out = await streamBotTask(
          baseUrl: base,
          sessionId: 'sid',
          taskId: push ? 'aaaa1111aaaa1111' : 'bbbb2222bbbb2222',
          client: BackendClient(base),
        );
        expect(out.single.sublist(0, 4), [0x89, 0x50, 0x4e, 0x47]);
      });
    }
  });

  test('生成设置选了保持 WebP:成图原样交', () async {
    final webp = File('test/fixtures/nai_sample.webp').readAsBytesSync();
    await withRealHttp(() async {
      final b = await _fakeBackend(webp, pushResult: true);
      addTearDown(() => b.server.close(force: true));
      final base = 'http://127.0.0.1:${b.server.port}';
      final out = await streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'cccc3333cccc3333',
        client: BackendClient(base),
        keepWebp: true,
      );
      expect(out.single, webp);
    });
  });

  test('旧服务端不推成图帧:照旧按 URL 下载', () async {
    await withRealHttp(() async {
      final b = await _fakeBackend(png, pushResult: false);
      addTearDown(() => b.server.close(force: true));
      final base = 'http://127.0.0.1:${b.server.port}';
      final out = await streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'ffff0000ffff0000',
        client: BackendClient(base),
      );
      expect(out.single, png);
      expect(b.fetched, ['/api/i/abc.png']);
    });
  });
  test('并发订阅被大帧阻塞时顺延等待不误杀 WS,两张图均走推送完成', () async {
    await withRealHttp(() async {
      BotSocket.instance
        ..ackTimeout = const Duration(milliseconds: 120)
        ..busyAckTimeout = const Duration(milliseconds: 600);

      var wsConns = 0;
      final fetched = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      Uint8List resultFrame(String tid, Uint8List data) => Uint8List.fromList([
        1,
        2,
        0,
        0,
        0,
        1,
        1,
        0,
        ...ascii.encode(tid).take(16),
        ...List.filled(16 - tid.length, 0),
        ...data,
      ]);

      server.listen((req) async {
        if (req.uri.path == '/ws/bot') {
          wsConns++;
          final ws = await WebSocketTransformer.upgrade(req);
          ws.listen((m) {
            final j = jsonDecode(m as String) as Map;
            switch (j['action']) {
              case 'bind_session':
                ws.add(
                  jsonEncode({'action': 'session_bound', 'success': true}),
                );
              case 'subscribe_task':
                final tid = j['task_id'] as String;
                if (tid == 'task111111111111') {
                  ws.add(
                    jsonEncode({
                      'action': 'subscribed',
                      'task_id': tid,
                      'success': true,
                    }),
                  );
                  Timer(const Duration(milliseconds: 220), () {
                    if (ws.readyState != WebSocket.open) return;
                    ws.add(resultFrame(tid, png));
                    ws.add(
                      jsonEncode({
                        'action': 'task_update',
                        'task_id': tid,
                        'status': 'completed',
                        'result': {
                          'type': 'url',
                          'url': '/api/i/t1.png',
                          'count': 1,
                        },
                      }),
                    );
                  });
                } else {
                  // 模拟 task2 的 subscribed 排在 task1 成图帧之后到达(超过单任务 ackTimeout)
                  Timer(const Duration(milliseconds: 260), () {
                    if (ws.readyState != WebSocket.open) return;
                    ws.add(
                      jsonEncode({
                        'action': 'subscribed',
                        'task_id': tid,
                        'success': true,
                      }),
                    );
                    ws.add(resultFrame(tid, png));
                    ws.add(
                      jsonEncode({
                        'action': 'task_update',
                        'task_id': tid,
                        'status': 'completed',
                        'result': {
                          'type': 'url',
                          'url': '/api/i/t2.png',
                          'count': 1,
                        },
                      }),
                    );
                  });
                }
            }
          });
        } else if (req.uri.path.startsWith('/api/i/')) {
          fetched.add(req.uri.path);
          req.response.add(png);
          await req.response.close();
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
      });

      final base = 'http://127.0.0.1:${server.port}';
      final client = BackendClient(base);
      final f1 = streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'task111111111111',
        client: client,
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final f2 = streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'task222222222222',
        client: client,
      );

      final outs = await Future.wait([f1, f2]);
      expect(outs[0].single, png);
      expect(outs[1].single, png);
      expect(wsConns, 1, reason: '并发大帧阻塞回执时不应误断重连 WS');
      expect(fetched, isEmpty);
    });
  });

  test('单任务 WS 静默无确认超时后自动重连恢复', () async {
    await withRealHttp(() async {
      BotSocket.instance
        ..ackTimeout = const Duration(milliseconds: 120)
        ..busyAckTimeout = const Duration(milliseconds: 300);

      var wsConns = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        if (req.uri.path == '/ws/bot') {
          final connNo = ++wsConns;
          final ws = await WebSocketTransformer.upgrade(req);
          ws.listen((m) {
            final j = jsonDecode(m as String) as Map;
            if (connNo == 1) {
              // 第一次连接模拟静默半开:既不回 session_bound 也不回 subscribed
              return;
            }
            if (j['action'] == 'bind_session') {
              ws.add(jsonEncode({'action': 'session_bound', 'success': true}));
            } else if (j['action'] == 'subscribe_task') {
              final tid = j['task_id'] as String;
              ws.add(
                jsonEncode({
                  'action': 'subscribed',
                  'task_id': tid,
                  'success': true,
                }),
              );
              ws.add(
                jsonEncode({
                  'action': 'task_update',
                  'task_id': tid,
                  'status': 'completed',
                  'result': {'type': 'url', 'url': '/api/i/ok.png', 'count': 1},
                }),
              );
            }
          });
        } else if (req.uri.path.startsWith('/api/i/')) {
          req.response.add(png);
          await req.response.close();
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
      });

      final base = 'http://127.0.0.1:${server.port}';
      final out = await streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'dead1111dead1111',
        client: BackendClient(base),
      );
      expect(out.single, png);
      expect(wsConns, greaterThanOrEqualTo(2));
    });
  });

  test('取结果图遇 5xx 与截断流自动按退避重试至多 3 次成功;404 直接失败不重试', () async {
    await withRealHttp(() async {
      var hitsOk = 0;
      var hits404 = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        if (req.uri.path == '/ws/bot') {
          final ws = await WebSocketTransformer.upgrade(req);
          ws.listen((m) {
            final j = jsonDecode(m as String) as Map;
            if (j['action'] == 'bind_session') {
              ws.add(jsonEncode({'action': 'session_bound', 'success': true}));
            } else if (j['action'] == 'subscribe_task') {
              final tid = j['task_id'] as String;
              final imgPath = tid.startsWith('gone')
                  ? '/api/i/gone.png'
                  : '/api/i/flaky.png';
              ws.add(
                jsonEncode({
                  'action': 'subscribed',
                  'task_id': tid,
                  'success': true,
                }),
              );
              ws.add(
                jsonEncode({
                  'action': 'task_update',
                  'task_id': tid,
                  'status': 'completed',
                  'result': {'type': 'url', 'url': imgPath, 'count': 1},
                }),
              );
            }
          });
        } else if (req.uri.path == '/api/i/flaky.png') {
          hitsOk++;
          if (hitsOk == 1) {
            // 第 1 次模拟 502
            req.response.statusCode = 502;
            await req.response.close();
          } else if (hitsOk == 2) {
            // 第 2 次模拟传输中途截断(声明 50B 只发 4B 即关闭 socket)
            final sock = await req.response.detachSocket(writeHeaders: false);
            sock.add(
              ascii.encode(
                'HTTP/1.1 200 OK\r\nContent-Length: 50\r\nConnection: close\r\n\r\n',
              ),
            );
            sock.add(png.sublist(0, 4));
            await sock.flush();
            sock.destroy();
          } else {
            req.response.statusCode = 200;
            req.response.contentLength = png.length;
            req.response.add(png);
            await req.response.close();
          }
        } else if (req.uri.path == '/api/i/gone.png') {
          hits404++;
          req.response.statusCode = 404;
          await req.response.close();
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
      });

      final base = 'http://127.0.0.1:${server.port}';
      final client = BackendClient(base);
      const fastDelays = [
        Duration(milliseconds: 10),
        Duration(milliseconds: 20),
      ];

      final out = await streamBotTask(
        baseUrl: base,
        sessionId: 'sid',
        taskId: 'flak1111flak1111',
        client: client,
        fetchRetryDelays: fastDelays,
      );
      expect(out.single, png);
      expect(hitsOk, 3);

      await expectLater(
        streamBotTask(
          baseUrl: base,
          sessionId: 'sid',
          taskId: 'gone1111gone1111',
          client: client,
          fetchRetryDelays: fastDelays,
        ),
        throwsA(isA<BackendException>().having((e) => e.status, 'status', 404)),
      );
      expect(hits404, 1, reason: '404 结果已过期不应白等重试');
    });
  });

  test('取结果图在退避等待或下载期间被 GenAbort 中止时立即退出', () async {
    await withRealHttp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final reqArrived = Completer<void>();

      server.listen((req) async {
        if (req.uri.path == '/api/i/stall.png') {
          req.response.statusCode = 200;
          req.response.contentLength = 1024;
          req.response.add([1, 2, 3]);
          await req.response.flush();
          if (!reqArrived.isCompleted) reqArrived.complete();
          // 刻意挂起不写完,等待客户端中止
          await Future<void>.delayed(const Duration(seconds: 5));
          try {
            await req.response.close();
          } catch (_) {}
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
      });

      final base = 'http://127.0.0.1:${server.port}';
      final abort = GenAbort();
      final sw = Stopwatch()..start();
      final future = BackendClient(base).fetchResultImage(
        '/api/i/stall.png',
        abort: abort,
        timeout: const Duration(seconds: 5),
        idleTimeout: const Duration(seconds: 5),
      );
      await reqArrived.future;
      abort.abort();
      await expectLater(future, throwsA(isA<BackendException>()));
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });
  });
}
