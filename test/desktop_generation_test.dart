import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/auth/auth_mode.dart';
import 'package:plana_app/core/auth/nai_keys.dart';
import 'package:plana_app/core/net/gen_abort.dart';
import 'package:plana_app/core/net/nai_client.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/platform/generation_trace.dart';
import 'package:plana_app/core/platform/session_history.dart';
import 'package:plana_app/core/platform/windows_incident_report.dart';
import 'package:archive/archive.dart';
import 'package:plana_app/core/store/gen_settings.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/desktop/desktop_library_state.dart';
import 'package:plana_app/features/gallery/albums/album_state.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/generation_controller.dart';
import 'package:plana_app/features/generate/loop_controller.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_presets.dart';
import 'package:plana_app/features/shell/shell_state.dart';

class _Auth extends AuthModeNotifier {
  @override
  Future<AuthMode?> build() async => AuthMode.token;
}

class _Keys extends NaiKeysNotifier {
  @override
  Future<List<NaiKey>> build() async => [
    const NaiKey(id: 'test', token: 'local-test-only', primary: true),
  ];
}

class _Client extends NaiClient {
  final started = Completer<void>();
  final frames = StreamController<NaiFrame>();
  @override
  Stream<NaiFrame> generateImageStream({
    required String token,
    required Map<String, dynamic> body,
    GenAbort? abort,
  }) {
    started.complete();
    return frames.stream;
  }

  @override
  Future<NaiSubscription> subscription(String token) async => (
    anlas: 10000,
    fixedAnlas: 10000,
    purchasedAnlas: 0,
    isOpus: true,
    tier: 3,
    usage: null,
  );
}

class _RealHttp extends HttpOverrides {}

class _LoopClient extends _Client {
  _LoopClient(this.bytes, {this.steps = 28, int capacity = 4})
    : requests = List.generate(capacity, (_) => Completer<void>()),
      finish = List.generate(capacity, (_) => Completer<void>());

  final Uint8List bytes;
  final int steps;
  final bodies = <Map<String, dynamic>>[];
  final List<Completer<void>> requests;
  final List<Completer<void>> finish;
  int count = 0;

  @override
  Stream<NaiFrame> generateImageStream({
    required String token,
    required Map<String, dynamic> body,
    GenAbort? abort,
  }) async* {
    final index = count++;
    bodies.add(body);
    requests[index].complete();
    await finish[index].future;
    yield (step: steps, isFinal: true, bytes: bytes);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'one exported generation links references, real 429 retry, stream fallback and gallery save',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'plana-generation-report-',
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 32, height: 32)),
      );
      final store = AppStores.ephemeral();
      final wire = <Map>[];
      final client = NaiClient(base: 'http://127.0.0.1:${server.port}');
      server.listen((req) async {
        if (req.uri.path == '/user/subscription') {
          req.response.write(
            '{"active":true,"tier":3,"trainingStepsLeft":{"fixedTrainingStepsLeft":10000}}',
          );
        } else {
          wire.add(jsonDecode(await utf8.decodeStream(req)) as Map);
          if (wire.length <= 2) {
            req.response.statusCode = wire.length == 1 ? 429 : 404;
            req.response.write('{"message":"private-server-body"}');
          } else {
            req.response.add(bytes);
          }
        }
        await req.response.close();
      });
      final c = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(store),
          desktopModeProvider.overrideWithValue(true),
          authModeProvider.overrideWith(_Auth.new),
          naiKeysStoreProvider.overrideWith(_Keys.new),
          naiClientProvider.overrideWith((ref, base) => client),
        ],
      );
      const id = '134371441230000000-417';
      final sessions = Directory('${root.path}/recent-sessions')..createSync();
      SessionHistory.current = SessionHistory(sessions, id);
      try {
        await c.read(authModeProvider.future);
        await c.read(naiKeysStoreProvider.future);
        await c.read(genSettingsProvider.future);
        await c
            .read(genSettingsProvider.notifier)
            .patch((s) => s.copyWith(retryOn429: true, retryDelaySecs: 0));
        final input = GenerateState.initial().copyWith(
          prompt: 'private-prompt-canary',
          params: const GenParams(model: 'NAI 4.5 Full', width: 64, height: 64),
          img2img: Img2ImgConfig(image: bytes),
          charRefs: [
            CharRefItem(id: 'private-reference-id', image: bytes),
            CharRefItem(
              id: 'private-disabled-reference',
              image: bytes,
              enabled: false,
            ),
          ],
        );
        final outcome = await HttpOverrides.runWithHttpOverrides(
          () => GenerationTrace.fromAssistant(
            77,
            () => c.read(generationProvider.notifier).generate(using: input),
          ),
          _RealHttp(),
        );
        expect(outcome, GenOutcome.ok);
        expect(wire, hasLength(3));
        for (final actual in wire) {
          expect(actual['action'], 'img2img');
          expect(
            actual['parameters']['director_reference_images'],
            hasLength(1),
          );
        }
        expect(c.read(galleryProvider).results, hasLength(1));
        final target = File('${root.path}/report.zip');
        await WindowsIncidentReport(
          Directory('${root.path}/logs'),
          id,
          isCurrent: true,
        ).export(target, includeDump: false);
        final zip = ZipDecoder().decodeBytes(
          target.readAsBytesSync(),
          verify: true,
        );
        final readable = utf8.decode(zip.findFile('summary.txt')!.content);
        expect(readable, contains('接口返回 HTTP 429'));
        expect(readable, contains('参考图 2 张，启用 1 张'));
        expect(readable, contains('成功保存 1 / 1 张'));
        final actions = utf8.decode(zip.findFile('actions.jsonl')!.content);
        final entries = const LineSplitter()
            .convert(actions)
            .map((s) => jsonDecode(s) as Map)
            .toList();
        List<Map> at(String stage) =>
            entries.where((e) => e['event'] == 'generation-$stage').toList();
        expect(at('start').single['parentOp'], 77);
        expect(at('input').single['references'], 2);
        expect(at('preparing').single['enabledReferences'], 1);
        expect(
          at('request').map(
            (e) =>
                (e['attempt'], e['transport'], e['img2img'], e['references']),
          ),
          [
            (1, 'nai-stream', true, 1),
            (2, 'nai-stream', true, 1),
            (3, 'nai-single', true, 1),
          ],
        );
        expect(at('response').map((e) => e['http']), [429, 404, 200]);
        expect(at('retry').map((e) => e['reason']), [
          'rate-limit',
          'stream-to-single',
        ]);
        expect(at('received').single['bytes'], bytes.length);
        expect(at('saving').single['target'], 'standard');
        expect(at('save-result').single['saved'], 1);
        expect(at('end').single['outcome'], 'ok');
        final lastGen =
            jsonDecode(
                  utf8.decode(zip.findFile('report.json')!.content),
                )['lastGeneration']
                as List;
        expect(
          lastGen.length,
          entries
              .where((e) => (e['event'] as String).startsWith('generation-'))
              .length,
        );
        for (final secret in [
          'private-',
          'local-test-only',
          base64Encode(bytes),
          '127.0.0.1',
        ]) {
          expect(actions, isNot(contains(secret)));
        }
      } finally {
        SessionHistory.current = null;
        c.dispose();
        store.flushNow();
        await store.gallery.idle;
        await store.albums.idle;
        await server.close(force: true);
        root.deleteSync(recursive: true);
      }
    },
  );
  test(
    'custom loop sends exactly the requested images and locks total at start',
    () async {
      final stores = AppStores.ephemeral();
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 32, height: 32)),
      );
      final client = _LoopClient(bytes, capacity: 8);
      final c = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(true),
          authModeProvider.overrideWith(_Auth.new),
          naiKeysStoreProvider.overrideWith(_Keys.new),
          naiClientProvider.overrideWith((ref, base) => client),
        ],
      );
      try {
        await c.read(authModeProvider.future);
        await c.read(naiKeysStoreProvider.future);
        final gen = c.read(generateProvider.notifier);
        gen.setCustomLoopCount(7);
        gen.setLoop(LoopCount.custom);
        final work = c.read(loopStatusProvider.notifier).start();
        for (var i = 0; i < 7; i++) {
          await client.requests[i].future.timeout(const Duration(seconds: 10));
          expect(c.read(loopStatusProvider).total, 7);
          if (i == 0) gen.setCustomLoopCount(2);
          client.finish[i].complete();
        }
        await work.timeout(const Duration(seconds: 10));
        expect(client.count, 7);
        expect(client.requests[7].isCompleted, isFalse);
        expect(c.read(galleryProvider).results, hasLength(7));
        expect(c.read(loopStatusProvider).active, isFalse);
        expect(gen.state.params.loopCount, 2);
      } finally {
        c.dispose();
        stores.flushNow();
        await stores.gallery.idle;
        await stores.albums.idle;
      }
    },
  );
  test(
    'gallery and desktop export use returned image size, keeping input size',
    () async {
      final stores = AppStores.ephemeral();
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 128, height: 96)),
      );
      final client = _LoopClient(bytes);
      final c = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(true),
          authModeProvider.overrideWith(_Auth.new),
          naiKeysStoreProvider.overrideWith(_Keys.new),
          naiClientProvider.overrideWith((ref, base) => client),
        ],
      );
      try {
        await c.read(authModeProvider.future);
        await c.read(naiKeysStoreProvider.future);
        final input = GenerateState.initial().copyWith(
          prompt: 'blue sky',
          params: const GenParams(width: 1024, height: 1024, seed: '123'),
        );
        final work = c.read(generationProvider.notifier).generate(using: input);
        await client.requests[0].future.timeout(const Duration(seconds: 10));
        final sent = client.bodies.single['parameters'] as Map;
        expect((sent['width'], sent['height']), (1024, 1024));
        client.finish[0].complete();
        expect(await work, GenOutcome.ok);
        await stores.gallery.idle;
        final result = c.read(galleryProvider).results.single;
        expect((result.width, result.height), (128, 96));
        final saved = (await stores.gallery.readInput(result.id))!;
        expect((saved.params.width, saved.params.height), (1024, 1024));
        final sidecars = await stores.desktopOutput.root
            .list(recursive: true)
            .where((f) => f.path.endsWith('.json'))
            .toList();
        final meta =
            jsonDecode(await File(sidecars.single.path).readAsString()) as Map;
        expect((meta['width'], meta['height']), (128, 96));
      } finally {
        c.dispose();
        stores.flushNow();
        await stores.gallery.idle;
        await stores.albums.idle;
      }
    },
  );
  test('Medium keeps its effort through save and regenerate', () async {
    final stores = AppStores.ephemeral();
    final client = _LoopClient(
      await File('assets/app_icon.png').readAsBytes(),
      steps: 14,
    );
    final c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        authModeProvider.overrideWith(_Auth.new),
        naiKeysStoreProvider.overrideWith(_Keys.new),
        naiClientProvider.overrideWith((ref, base) => client),
      ],
    );
    try {
      await c.read(authModeProvider.future);
      await c.read(naiKeysStoreProvider.future);
      var input = GenerateState.initial().copyWith(
        prompt: 'blue sky',
        negativePrompt: 'saved High negative',
        params: const GenParams(
          model: 'NAI 5.0 Full',
          naiEffort: NaiEffort.medium,
          steps: 35,
          sampler: 'Euler',
          cfgRescale: .6,
          seed: '123',
        ),
      );
      // The workbench stays High; regenerating a saved Medium result uses its
      // own snapshot rather than the current workbench selection.
      expect(c.read(generateProvider).params.naiEffort, NaiEffort.high);
      for (var i = 0; i < 2; i++) {
        final work = c.read(generationProvider.notifier).generate(using: input);
        await client.requests[i].future.timeout(const Duration(seconds: 10));
        expect(c.read(generationProvider).jobs.single.total, 14);
        expect(client.bodies[i]['model'], 'nai-diffusion-5-full-medium');
        expect((client.bodies[i]['parameters'] as Map)['steps'], 14);
        client.finish[i].complete();
        expect(await work, GenOutcome.ok);
        await stores.gallery.idle;
        final result = c.read(galleryProvider).results.first;
        input = (await stores.gallery.readInput(result.id))!;
        expect(input.params.naiEffort, NaiEffort.medium);
        expect(input.params.steps, 35);
        expect(input.params.sampler, 'Euler');
        expect(input.params.cfgRescale, .6);
        expect(input.negativePrompt, 'saved High negative');
      }
      final sidecars = await stores.desktopOutput.root
          .list(recursive: true)
          .where((f) => f.path.endsWith('.json'))
          .toList();
      expect(sidecars, hasLength(2));
      for (final f in sidecars) {
        final m = jsonDecode(await File(f.path).readAsString()) as Map;
        expect(m['naiEffort'], 'medium');
        expect(m['steps'], 14);
        expect(m['sampler'], 'Euler Ancestral');
        expect(m['cfgRescale'], 0);
        expect(
          m['negativePrompt'],
          kDefaultPromptPresets
              .firstWhere((p) => p.id == 'v5-standard')
              .negative,
        );
      }
    } finally {
      c.dispose();
      stores.flushNow();
      await stores.gallery.idle;
      await stores.albums.idle;
    }
  });
  for (final scenario in [
    (desktop: true, stop: false),
    (desktop: false, stop: false),
    (desktop: true, stop: true),
  ]) {
    test('循环生成保留桌面页与主动切页，移动端仅开始时切图库：$scenario', () async {
      final stores = AppStores.ephemeral();
      final client = _LoopClient(
        await File('assets/app_icon.png').readAsBytes(),
      );
      final c = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(scenario.desktop),
          authModeProvider.overrideWith(_Auth.new),
          naiKeysStoreProvider.overrideWith(_Keys.new),
          naiClientProvider.overrideWith((ref, base) => client),
        ],
      );
      try {
        await c.read(authModeProvider.future);
        await c.read(naiKeysStoreProvider.future);
        c.read(generateProvider.notifier).setLoop(LoopCount.x4);
        final loop = c.read(loopStatusProvider.notifier);
        final work = loop.start();
        final pages = <int>[];
        final count = scenario.stop ? 1 : 4;
        for (var i = 0; i < count; i++) {
          await client.requests[i].future.timeout(const Duration(seconds: 10));
          pages.add(c.read(shellIndexProvider));
          if (scenario.stop) loop.stop();
          if (i == 1) {
            c.read(shellIndexProvider.notifier).select(kTabAssistant);
          }
          client.finish[i].complete();
        }
        await work.timeout(const Duration(seconds: 10));
        final initialPage = scenario.desktop ? kTabCreate : kTabGallery;
        expect(
          pages,
          scenario.stop
              ? [initialPage]
              : [initialPage, initialPage, kTabAssistant, kTabAssistant],
        );
        expect(
          c.read(shellIndexProvider),
          scenario.stop ? kTabCreate : kTabAssistant,
        );
        expect(client.count, count);
        expect(c.read(galleryProvider).results, hasLength(count));
        expect(c.read(generationProvider).jobs, isEmpty);
        expect(c.read(loopStatusProvider).active, isFalse);
      } finally {
        c.dispose();
        stores.flushNow();
        await stores.gallery.idle;
        await stores.albums.idle;
      }
    });
  }
  for (final automatic in [true, false]) {
    test('真实生成状态流保持任务图库，不打断正在浏览的网格：auto=$automatic', () async {
      final stores = AppStores.ephemeral();
      final client = _Client();
      final c = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(true),
          authModeProvider.overrideWith(_Auth.new),
          naiKeysStoreProvider.overrideWith(_Keys.new),
          naiClientProvider.overrideWith((ref, base) => client),
        ],
      );
      await c.read(authModeProvider.future);
      await c.read(naiKeysStoreProvider.future);
      final albums = c.read(albumsProvider.notifier);
      final a = automatic
          ? dailyAlbumId(DateTime.now())
          : await albums.create('提交时图库');
      final b = await albums.create('后来查看的图库');
      if (!automatic) c.read(desktopLibraryProvider.notifier).choose(a);
      final work = c
          .read(generationProvider.notifier)
          .generate(using: GenerateState.initial());
      await client.started.future.timeout(const Duration(seconds: 10));
      expect(c.read(shellIndexProvider), kTabCreate);
      c.read(desktopLibraryProvider.notifier).choose(b);
      c.read(shellIndexProvider.notifier).select(kTabGallery);
      final bytes = await File('assets/app_icon.png').readAsBytes();
      client.frames.add((step: 28, isFinal: true, bytes: bytes));
      expect(await work, GenOutcome.ok);
      expect(c.read(shellIndexProvider), kTabGallery);
      expect(c.read(galleryBrowseAlbumProvider), b);
      final image = c.read(galleryProvider).results.single;
      expect(c.read(albumsProvider).ofImage(image.id), {a});
      final directory = stores.desktopOutput.folderFor(a, DateTime.now());
      final output = await directory
          .list()
          .where((f) => f.path.endsWith('.png'))
          .single;
      expect(await File(output.path).readAsBytes(), bytes);
      expect(c.read(generationProvider).jobs, isEmpty);
      await client.frames.close();
      stores.flushNow();
      await stores.gallery.idle;
      await stores.albums.idle;
      c.dispose();
    });
  }
}
