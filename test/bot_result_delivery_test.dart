import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/auth/auth_mode.dart';
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/net/backend_config.dart';
import 'package:plana_app/core/net/bot_socket.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/gen_settings.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/generate/generation_controller.dart';
import 'package:plana_app/features/generate/models.dart';

class _LocalHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.host != '127.0.0.1') throw StateError('Local requests only');
          return 'DIRECT';
        };
}

class _Bot extends AuthModeNotifier {
  @override
  Future<AuthMode?> build() async => AuthMode.bot;
}

class _Session extends BotSessionNotifier {
  @override
  Future<BotSession?> build() async => const BotSession(sessionId: 'test');
}

class _Base extends BackendBaseNotifier {
  _Base(this.url);
  final String url;
  @override
  Future<String> build() async => url;
}

enum _RateLimit { none, submission, download }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (model, wireModel, limit) in [
    ('NAI 4.5 Full', 'nai-diffusion-4-5-full', _RateLimit.none),
    ('NAI 4.5 Curated', 'nai-diffusion-4-5-curated', _RateLimit.none),
    ('NAI 4.5 Full', 'nai-diffusion-4-5-full', _RateLimit.submission),
    ('NAI 4.5 Full', 'nai-diffusion-4-5-full', _RateLimit.download),
  ]) {
    test('$model 任务完成后 302 取图，限流阶段=${limit.name}', () async {
      final limitDownload = limit == _RateLimit.download;
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final base = 'http://127.0.0.1:${server.port}';
        final webp = File('test/fixtures/nai_sample.webp').readAsBytesSync();
        final submissions = <String>[];
        var downloads = 0;
        server.listen((request) async {
          final response = request.response;
          switch (request.uri.path) {
            case '/api/bot/generate':
              final body = jsonDecode(await utf8.decodeStream(request));
              submissions.add(body['params']['model'] as String);
              if (limit == _RateLimit.submission && submissions.length == 1) {
                response.statusCode = 429;
                response.write('{"message":"rate limited"}');
              } else {
                response.write('{"success":true,"task_id":"fixture-task"}');
              }
            case '/ws/bot':
              final socket = await WebSocketTransformer.upgrade(request);
              socket.listen((message) {
                final action = jsonDecode(message as String)['action'];
                if (action == 'bind_session') {
                  socket.add('{"action":"session_bound","success":true}');
                } else if (action == 'subscribe_task') {
                  socket.add(
                    '{"action":"task_update","task_id":"fixture-task",'
                    '"status":"completed","result":{"url":"/api/i/fixture.webp"}}',
                  );
                }
              });
              return;
            case '/api/i/fixture.webp':
              await response.redirect(Uri.parse('/storage/file?sig=test'));
              return;
            case '/storage/file':
              downloads++;
              expect(request.uri.query, 'sig=test');
              expect(request.headers.value('Authorization'), isNull);
              expect(request.headers.value('X-App-Version'), isNull);
              if (limitDownload) {
                response.statusCode = 429;
              } else {
                response.headers.contentType = ContentType('image', 'webp');
                response.add(webp);
              }
            default:
              response.write('{}');
          }
          await response.close();
        });
        final stores = AppStores.ephemeral();
        final container = ProviderContainer(
          overrides: [
            appStoresProvider.overrideWithValue(stores),
            desktopModeProvider.overrideWithValue(true),
            authModeProvider.overrideWith(_Bot.new),
            botSessionProvider.overrideWith(_Session.new),
            backendBaseProvider.overrideWith(() => _Base(base)),
            backendClientProvider.overrideWithValue(BackendClient(base)),
          ],
        );
        try {
          await container.read(authModeProvider.future);
          await container.read(botSessionProvider.future);
          await container.read(backendBaseProvider.future);
          await container.read(genSettingsProvider.future);
          await container
              .read(genSettingsProvider.notifier)
              .patch(
                (s) => s.copyWith(
                  retryOn429: true,
                  retryCount: 1,
                  retryDelaySecs: 0,
                ),
              );
          final input = GenerateState.initial().copyWith(
            prompt: 'offline fixture',
            params: GenParams(model: model),
          );
          final outcome = await container
              .read(generationProvider.notifier)
              .generate(using: input)
              .timeout(const Duration(seconds: 15));
          expect(
            submissions,
            [wireModel, if (limit == _RateLimit.submission) wireModel],
            reason: '$outcome ${container.read(generationProvider).error}',
          );
          // 取图 429 时只重试下载两次，不能重新提交已计费的生成任务。
          expect(downloads, limitDownload ? 3 : 1);
          final images = container.read(galleryProvider).results;
          if (limitDownload) {
            expect(outcome, GenOutcome.maybeCharged);
            expect(images, isEmpty);
          } else {
            expect(outcome, GenOutcome.ok);
            await stores.gallery.idle;
            final saved = await stores.gallery.readImage(images.single.id);
            final result = img.decodePng(saved!)!;
            final source = img.decodeWebP(webp)!;
            expect(
              (result.width, result.height),
              (source.width, source.height),
            );
            expect(result.getBytes(), source.getBytes());
          }
        } finally {
          BotSocket.instance.stop();
          container.dispose();
          await stores.flushForExit();
          await server.close(force: true);
        }
      }, _LocalHttp());
    });
  }
}
