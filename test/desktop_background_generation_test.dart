import 'dart:async';
import 'dart:convert';
import 'package:plana_app/core/platform/codex_bridge.dart';
import 'package:plana_app/features/inspiration/external/oc_sources.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/auth/auth_mode.dart';
import 'package:plana_app/core/auth/nai_keys.dart';
import 'package:plana_app/core/net/gen_abort.dart';
import 'package:plana_app/core/net/nai_client.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/desktop/desktop_library_state.dart';
import 'package:plana_app/features/gallery/albums/album_state.dart';
import 'package:plana_app/features/gallery/albums/album_models.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/desktop_image_save.dart';
import 'package:plana_app/features/gallery/models.dart' show ResultImage;
import 'package:plana_app/features/gallery/widgets/film_strip.dart';
import 'package:plana_app/features/gallery/widgets/result_canvas.dart';
import 'package:plana_app/features/generate/generation_controller.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/gen_jobs.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/shell/shell_state.dart';
import 'package:plana_app/features/workshop/idea_workspace_provider.dart';
import 'package:plana_app/main.dart';

import 'support/pump_until.dart';

class _MockStyles extends TagLibrary {
  @override
  Future<TagLibraryState> build() async => const TagLibraryState(
    entries: [
      TagEntry(
        id: 'artist-test',
        name: 'Test style',
        category: TagCategory.artist,
        positive: 'watercolor',
      ),
    ],
  );
}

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

class _Frames extends NaiClient {
  final requests = <StreamController<NaiFrame>>[];

  @override
  Stream<NaiFrame> generateImageStream({
    required String token,
    required Map<String, dynamic> body,
    GenAbort? abort,
  }) {
    final frames = StreamController<NaiFrame>();
    requests.add(frames);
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

class _HeldAlbums extends AlbumsNotifier {
  Completer<void>? saving, release;
  void hold() {
    saving = Completer<void>();
    release = Completer<void>();
  }

  @override
  Future<AlbumChange> organize(
    Set<String> images,
    Set<String> targets, {
    Set<String>? sources,
  }) async {
    if (release != null) {
      saving!.complete();
      await release!.future;
      release = null;
    }
    return super.organize(images, targets, sources: sources);
  }
}

void main() {
  late AppStores stores;
  late ProviderContainer c;
  late _Frames client;
  late _HeldAlbums heldAlbums;
  late Uint8List bytes;
  late String oldId;
  var disposed = false;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    stores = AppStores.ephemeral();
    disposed = false;
    client = _Frames();
    heldAlbums = _HeldAlbums();
    bytes = Uint8List.fromList(img.encodePng(img.Image(width: 64, height: 96)));
    await stores.prefs.write(
      key: 'editor_settings',
      value: '{"enableCompletion":false}',
    );
    c = ProviderContainer(
      overrides: [
        tagLibraryProvider.overrideWith(_MockStyles.new),
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        authModeProvider.overrideWith(_Auth.new),
        naiKeysStoreProvider.overrideWith(_Keys.new),
        naiClientProvider.overrideWith((ref, base) => client),
        albumsProvider.overrideWith(() => heldAlbums),
      ],
    );
    await c.read(authModeProvider.future);
    await c.read(naiKeysStoreProvider.future);
    c.read(desktopLibraryProvider.notifier).choose(null);
    final gallery = c.read(galleryProvider.notifier);
    for (var i = 0; i < 8; i++) {
      final result = gallery.addResult(
        bytes: bytes,
        width: 64,
        height: 96,
        seed: i,
      );
      if (i == 2) oldId = result.id;
    }
    gallery.select(oldId);
    await stores.gallery.idle;
  });

  tearDown(() {
    for (final frames in client.requests) {
      unawaited(frames.close());
    }
    if (!disposed) c.dispose();
    stores.flushNow();
  });

  Future<void> settle(WidgetTester tester) => pumpUntil(
    tester,
    () => !tester.binding.hasScheduledFrame,
    reason: 'Desktop layout, image decoding and pending storage must settle',
  );

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: c, child: const PlanaApp()),
    );
    await settle(tester);
  }

  void expectCanvas(WidgetTester tester, String id) {
    expect(c.read(galleryProvider).selectedId, id);
    expect(tester.widget<FilmStrip>(find.byType(FilmStrip)).selectedId, id);
    expect(
      tester.widget<ResultChrome>(find.byType(ResultChrome)).result.id,
      id,
    );
    final view = tester.widget<PageView>(find.byType(PageView));
    final images = c.read(galleryViewProvider).results;
    expect(
      view.controller!.page!.round(),
      images.indexWhere((r) => r.id == id),
    );
    expect(tester.takeException(), isNull);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await pumpUntilComplete(tester, stores.flushForExit());
    c.dispose();
    disposed = true;
  }

  Future<void> expectOriginal(
    WidgetTester tester,
    ResultImage work,
    String album,
  ) async {
    await tester.runAsync(() async {
      final original = stores.gallery.publicOriginal(work.id)!;
      final date = DateTime.fromMillisecondsSinceEpoch(work.createdAt);
      expect(
        await FileSystemEntity.identical(
          original.parent.path,
          stores.desktopOutput.folderFor(date).path,
        ),
        isTrue,
      );
      expect(
        original.uri.pathSegments.last,
        matches(RegExp(r'^\d{4}-\d{2}-\d{2}_\d{4}\.png$')),
      );
      expect(
        await original.readAsBytes(),
        await stores.gallery.readImage(work.savedFromHistory!),
      );
      expect(
        stores.gallery.publicOriginal(work.savedFromHistory!)!.path,
        original.path,
      );
    });
  }

  test(
    'star cards write only to the chosen canvas and respect card style',
    () async {
      final native = c.read(ideaWorkspaceProvider).native!;
      c
          .read(generateProvider.notifier)
          .applyCanvas(
            const CanvasPrompts(
              prompt: 'old subject',
              sections: [
                PromptSection(
                  id: 'ink',
                  name: '墨线',
                  artist: true,
                  positive: 'ink',
                ),
                PromptSection.main(),
              ],
            ),
          );
      final origin = c.read(canvasWorkspaceProvider).activeId;
      final prepare = {
        'op': 'prepare',
        'mode': 'draw',
        'canvasId': origin,
        'newCanvas': true,
        'prompt': 'moonlight',
        'characters': [],
      };
      final first = await native(prepare);
      expect(first['style'], '墨线');
      final created = c.read(canvasWorkspaceProvider).activeId;
      expect(created, isNot(origin));
      await expectLater(
        native({...prepare, 'newCanvas': false}),
        throwsStateError,
      );
      expect(client.requests, isEmpty);
      Future<void> submit(String id) async {
        final draw = native({'op': 'draw', 'id': id});
        final count = client.requests.length;
        for (var i = 0; i < 200 && client.requests.length == count; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(client.requests, hasLength(count + 1));
        client.requests.last.add((step: 28, isFinal: true, bytes: bytes));
        unawaited(client.requests.last.close());
        expect((await draw)['status'], 'done');
      }

      await submit(first['id']);
      expect(c.read(generateProvider).prompt, 'moonlight');
      final second = await native({
        ...prepare,
        'newCanvas': false,
        'canvasId': created,
        'styleId': 'artist-test',
        'prompt': 'clouds',
      });
      await submit(second['id']);
      final canvases = c.read(canvasWorkspaceProvider);
      expect(canvases.canvases, hasLength(2));
      expect(canvases.find(origin)!.prompts.prompt, 'old subject');
      expect(canvases.find(origin)!.prompts.sections.first.positive, 'ink');
      expect(canvases.activeId, created);
      expect(canvases.active.prompts.prompt, 'clouds');
      expect(canvases.active.prompts.sections.first.positive, 'watercolor');
      await stores.flushForExit();
    },
  );

  test(
    'Codex draws once, stages OC portrait and applies only the chosen result',
    () async {
      final root = Directory(
        '${stores.prefs.supportDirectory.path}/codex-local',
      );
      final api = c.read(Provider((ref) => PlanaCommands(ref, root)));
      final lib = await c.read(ocRepositoryProvider).openManager();
      lib.characters.add({
        'id': 'c',
        'name': 'Test',
        'owner': '',
        'aliases': [],
        'forms': [
          <String, dynamic>{
            'id': 'f',
            'name': 'Test',
            'prompt': 'white hair',
            'negativePrompt': 'cap',
          },
        ],
      });
      await c.read(ocRepositoryProvider).saveManager(lib);
      Future<Map<String, dynamic>> run(
        Map<String, dynamic> args,
        int count,
      ) async {
        final prep = await api.call({'op': 'prepare', ...args});
        final id = prep['id'];
        expect(prep['characters'][0]['positive'], contains('white hair'));
        expect(
          RegExp('watercolor').allMatches(prep['positiveBeforePreset']).length,
          1,
        );
        expect(client.requests.length, count - 1);
        await api.call({'op': 'submit', 'id': id});
        await api.call({'op': 'submit', 'id': id});
        for (var i = 0; i < 200 && client.requests.length < count; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(
          client.requests.length,
          count,
          reason: (await api.call({'op': 'status', 'id': id})).toString(),
        );
        client.requests.last.add((step: 28, isFinal: true, bytes: bytes));
        unawaited(client.requests.last.close());
        var status = await api.call({'op': 'status', 'id': id});
        for (var i = 0; i < 300 && status['status'] == 'running'; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          status = await api.call({'op': 'status', 'id': id});
        }
        expect(
          status['status'],
          args['mode'] == 'draw' ? 'done' : 'preview',
          reason: status.toString(),
        );
        final pixels = img.decodePng(
          await File(status['image']).readAsBytes(),
        )!;
        expect([pixels.width, pixels.height], [64, 96]);
        expect(pixels.getBytes(), img.decodePng(bytes)!.getBytes());
        return {'id': id, ...status};
      }

      await run({
        'mode': 'draw',
        'styleId': 'artist-test',
        'prompt': 'rainy street',
        'characters': [
          {'formId': 'f', 'positive': 'waving'},
        ],
      }, 1);
      final galleryCount = c.read(galleryProvider).results.length;
      final portrait = await run({
        'mode': 'portrait',
        'formId': 'f',
        'styleId': 'artist-test',
      }, 2);
      expect(c.read(galleryProvider).results.length, galleryCount);
      expect(lib.items.single.form['originalImage'], isNull);
      final applied = await api.call({'op': 'apply', 'id': portrait['id']});
      expect(applied['status'], 'applied');
      expect(
        await File(lib.items.single.form['originalImage']).readAsBytes(),
        bytes,
      );
      expect(
        (await api.call({'op': 'apply', 'id': portrait['id']}))['image'],
        applied['image'],
      );
      final existing = await api.call({
        'op': 'existing',
        'formId': 'f',
        'imageBase64': base64Encode(bytes),
      });
      await api.call({'op': 'discard', 'id': existing['id']});
      expect(await File(existing['image']).exists(), false);
      expect(client.requests.length, 2);
      await stores.flushForExit();
    },
  );

  testWidgets(
    'stopping an OC portrait leaves the previous preview and gallery intact',
    (tester) async {
      await mount(tester);
      final before = c.read(galleryProvider).results.map((r) => r.id).toList();
      final notifier = c.read(generationProvider.notifier);
      final job = notifier.generateThumbnail(
        using: GenerateState.initial(),
        onJob: notifier.cancelJob,
        onThumbnail: (_) =>
            fail('Cancelled portrait must not replace the image'),
      );
      expect(await pumpUntilComplete(tester, job), GenOutcome.cancelled);
      expect(client.requests, isEmpty);
      expect(c.read(galleryProvider).results.map((r) => r.id), before);
      await finish(tester);
    },
  );

  testWidgets(
    'OC portrait returns generated bytes without changing canvas, history or gallery',
    (tester) async {
      await mount(tester);
      final galleryBefore = c
          .read(galleryProvider)
          .results
          .map((i) => i.id)
          .toList();
      final historyBefore = c
          .read(generationHistoryViewProvider)
          .results
          .map((i) => i.id)
          .toList();
      final tab = c.read(shellIndexProvider);
      Uint8List? received;
      final work = c
          .read(generationProvider.notifier)
          .generateThumbnail(
            using: GenerateState.initial(),
            onJob: (_) {},
            onThumbnail: (b) => received = b,
          );
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      client.requests.single.add((step: 28, isFinal: true, bytes: bytes));
      expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
      expect(received, bytes);
      expect(c.read(galleryProvider).results.map((i) => i.id), galleryBefore);
      expect(
        c.read(generationHistoryViewProvider).results.map((i) => i.id),
        historyBefore,
      );
      expect(c.read(shellIndexProvider), tab);
      await finish(tester);
    },
  );

  testWidgets(
    'switching libraries while saving preserves the final preview and destination',
    (tester) async {
      late String target, browsing;
      await tester.runAsync(() async {
        target = await c.read(albumsProvider.notifier).create('保存目标');
        browsing = await c.read(albumsProvider.notifier).create('正在浏览');
      });
      c.read(desktopLibraryProvider.notifier).choose(target);
      await mount(tester);
      final work = c
          .read(generationProvider.notifier)
          .generate(using: GenerateState.initial());
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      heldAlbums.hold();
      client.requests.single.add((step: 28, isFinal: true, bytes: bytes));
      await pumpUntil(tester, () => heldAlbums.saving!.isCompleted);
      expect(c.read(generationProvider).selected?.stage, GenJobStage.saving);
      await tester.tap(find.byKey(const ValueKey('desktop-library-picker')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(ValueKey('desktop-album-$browsing')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(c.read(generationProvider).selected?.stage, GenJobStage.saving);
      expect(c.read(generationProvider).selected?.preview, bytes);
      c.read(shellIndexProvider.notifier).select(kTabProfile);
      heldAlbums.release!.complete();
      expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
      final result = c.read(galleryProvider).results.first;
      expect(c.read(albumsProvider).ofImage(result.id), {target});
      await expectOriginal(tester, result, target);
      expect(c.read(galleryBrowseAlbumProvider), browsing);
      expect(c.read(shellIndexProvider), kTabProfile);
      c.read(shellIndexProvider.notifier).select(kTabCreate);
      await settle(tester);
      expect(
        tester.widget<ResultChrome>(find.byType(ResultChrome)).result.id,
        result.id,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'with auto-save off, switching galleries keeps the new history preview and Save writes to the chosen gallery',
    (tester) async {
      final albums = c.read(albumsProvider.notifier);
      late String start, destination;
      await tester.runAsync(() async {
        start = await albums.create('提交时的图库');
        destination = await albums.create('手动保存图库');
        await c.read(desktopAutoSaveProvider.notifier).setEnabled(false);
      });
      c.read(desktopLibraryProvider.notifier).choose(start);
      await mount(tester);
      final work = c
          .read(generationProvider.notifier)
          .generate(using: GenerateState.initial());
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      await tester.tap(find.byKey(const ValueKey('desktop-library-picker')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(ValueKey('desktop-album-$destination')));
      await tester.pump(const Duration(milliseconds: 300));
      client.requests.single.add((step: 28, isFinal: true, bytes: bytes));
      expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
      await settle(tester);
      final history = c.read(generationHistoryViewProvider).results.single;
      expect(c.read(libraryImagesProvider), hasLength(8));
      expect(
        tester.widget<ResultChrome>(find.byType(ResultChrome)).result.id,
        history.id,
      );
      expect(
        tester.widget<FilmStrip>(find.byType(FilmStrip)).selectedId,
        history.id,
      );
      expect(stores.gallery.publicOriginal(history.id), isNull);
      await tester.tap(find.byKey(const ValueKey('canvas-save')));
      await pumpUntil(
        tester,
        () => c
            .read(albumsProvider)
            .ofImage(c.read(libraryImagesProvider).first.id)
            .contains(destination),
      );
      final archived = c.read(libraryImagesProvider).first;
      expect(c.read(albumsProvider).ofImage(archived.id), {destination});
      await expectOriginal(tester, archived, destination);
      expect(
        tester.widget<ResultChrome>(find.byType(ResultChrome)).result.id,
        history.id,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'queued jobs submitted on opposite sides of a gallery switch keep their own files and the latest preview',
    (tester) async {
      final albums = c.read(albumsProvider.notifier);
      final library = c.read(desktopLibraryProvider.notifier);
      final generator = c.read(generationProvider.notifier);
      late String firstAlbum, secondAlbum;
      await tester.runAsync(() async {
        firstAlbum = await albums.create('图库 A');
        secondAlbum = await albums.create('图库 B');
      });
      library.choose(firstAlbum);
      await mount(tester);
      final first = generator.generate(using: GenerateState.initial());
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      library.choose(secondAlbum);
      final second = generator.generate(using: GenerateState.initial());
      client.requests.first.add((step: 28, isFinal: true, bytes: bytes));
      expect(await pumpUntilComplete(tester, first), GenOutcome.ok);
      final workA = c.read(libraryImagesProvider).first;
      expect(
        c.read(generationProvider).selected?.galleryTarget.albumId,
        secondAlbum,
      );
      await pumpUntil(tester, () => client.requests.length == 2);
      final secondBytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 80, height: 100)),
      );
      client.requests[1].add((step: 28, isFinal: true, bytes: secondBytes));
      expect(await pumpUntilComplete(tester, second), GenOutcome.ok);
      await settle(tester);
      final workB = c.read(libraryImagesProvider).first;
      expect([workA.width, workB.width], [64, 80]);
      expect(c.read(albumsProvider).ofImage(workA.id), {firstAlbum});
      expect(c.read(albumsProvider).ofImage(workB.id), {secondAlbum});
      await expectOriginal(tester, workA, firstAlbum);
      await expectOriginal(tester, workB, secondAlbum);
      expectCanvas(tester, workB.id);
      await finish(tester);
    },
  );

  testWidgets(
    'background completion keeps source parameters and the newly selected canvas draft',
    (tester) async {
      final gen = c.read(generateProvider.notifier);
      final canvases = c.read(canvasWorkspaceProvider.notifier);
      final sourceCanvas = c.read(canvasWorkspaceProvider).activeId;
      gen.setModel('NAI 5.0 Full');
      gen.setNaiEffort(NaiEffort.medium);
      gen.setPrompts(positive: 'source prompt', negative: 'source negative');
      await mount(tester);
      final work = c
          .read(generationProvider.notifier)
          .generate(using: c.read(generateProvider));
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      final currentCanvas = canvases.create();
      gen.setNaiEffort(NaiEffort.high);
      gen.setPrompts(
        positive: 'current prompt',
        negative: 'current negative',
        positiveRaw: 'current draft',
      );
      c.read(shellIndexProvider.notifier).select(kTabProfile);
      client.requests.single.add((step: 14, isFinal: true, bytes: bytes));
      expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
      final result = c.read(galleryProvider).results.first;
      final input = (await tester.runAsync(
        () => stores.gallery.readInput(result.id),
      ))!;
      expect(input.params.naiEffort, NaiEffort.medium);
      expect(input.prompt, contains('source prompt'));
      expect(c.read(canvasWorkspaceProvider).activeId, currentCanvas);
      expect(c.read(generateProvider).params.naiEffort, NaiEffort.high);
      expect(c.read(generateProvider).promptRaw, 'current draft');
      expect(
        c.read(canvasWorkspaceProvider).find(sourceCanvas)!.prompts.prompt,
        'source prompt',
      );
      c.read(shellIndexProvider.notifier).select(kTabCreate);
      await settle(tester);
      expectCanvas(tester, result.id);
      expect(c.read(generateProvider).promptRaw, 'current draft');
      await finish(tester);
    },
  );

  for (final destination in [kTabGallery, kTabProfile]) {
    for (final resize in [false, true]) {
      testWidgets(
        'returning from tab $destination after background generation shows the completed image (resize: $resize)',
        (tester) async {
          await mount(tester);
          expectCanvas(tester, oldId);
          final work = c
              .read(generationProvider.notifier)
              .generate(using: GenerateState.initial());
          await pumpUntil(tester, () => client.requests.isNotEmpty);
          c.read(shellIndexProvider.notifier).select(destination);
          await settle(tester);
          if (resize) {
            tester.view.physicalSize = const Size(1000, 800);
            await settle(tester);
          }
          client.requests.single.add((step: 28, isFinal: true, bytes: bytes));
          expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
          final result = c.read(galleryProvider).results.first;
          expect(c.read(shellIndexProvider), destination);
          c.read(shellIndexProvider.notifier).select(kTabCreate);
          await settle(tester);
          expectCanvas(tester, result.id);
          await finish(tester);
        },
      );
    }
  }

  testWidgets(
    'queued results completed in a hidden date library keep the followed result',
    (tester) async {
      final albums = c.read(albumsProvider.notifier);
      late String id;
      await tester.runAsync(() async {
        id = await albums.create('示例图库');
        await albums.organize(
          c.read(galleryProvider).results.map((r) => r.id).toSet(),
          {id},
        );
      });
      c.read(desktopLibraryProvider.notifier).choose(id);
      await mount(tester);
      expectCanvas(tester, oldId);
      final jobs = [
        for (var i = 0; i < 5; i++)
          c
              .read(generationProvider.notifier)
              .generate(using: GenerateState.initial()),
      ];
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      c.read(shellIndexProvider.notifier).select(kTabProfile);
      await settle(tester);
      for (var i = 0; i < jobs.length; i++) {
        await pumpUntil(tester, () => client.requests.length > i);
        client.requests[i].add((step: 28, isFinal: true, bytes: bytes));
        expect(await pumpUntilComplete(tester, jobs[i]), GenOutcome.ok);
      }
      final result = c.read(galleryProvider).results.first;
      expect(c.read(galleryProvider).selectedId, result.id);
      c.read(shellIndexProvider.notifier).select(kTabCreate);
      await settle(tester);
      expectCanvas(tester, result.id);
      await finish(tester);
    },
  );

  testWidgets(
    'a history swipe suspended by switching tabs cannot overwrite a completed result',
    (tester) async {
      await mount(tester);
      final pages = find.byType(PageView);
      await tester.fling(pages, const Offset(-200, 0), 1500);
      await tester.pump(const Duration(milliseconds: 16));
      final work = c
          .read(generationProvider.notifier)
          .generate(using: GenerateState.initial());
      c.read(shellIndexProvider.notifier).select(kTabProfile);
      await tester.pump();
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      client.requests.single.add((step: 28, isFinal: true, bytes: bytes));
      expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
      final result = c.read(galleryProvider).results.first;
      expect(c.read(galleryProvider).selectedId, result.id);
      c.read(shellIndexProvider.notifier).select(kTabCreate);
      await settle(tester);
      expectCanvas(tester, result.id);
      await finish(tester);
    },
  );

  testWidgets(
    'a deferred page correction in the hidden canvas does not replace a completed result',
    (tester) async {
      await mount(tester);
      final controller = tester
          .widget<PageView>(find.byType(PageView))
          .controller!;
      final work = c
          .read(generationProvider.notifier)
          .generate(using: GenerateState.initial());
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      c.read(shellIndexProvider.notifier).select(kTabProfile);
      await settle(tester);
      client.requests.single.add((step: 28, isFinal: true, bytes: bytes));
      expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
      final result = c.read(galleryProvider).results.first;
      expect(c.read(galleryProvider).selectedId, result.id);
      // ScrollPosition can report a delayed correction after the data changes.
      // Drive its real notification path while the pane's consumers are paused.
      controller.jumpToPage(3);
      await tester.pump();
      c.read(shellIndexProvider.notifier).select(kTabCreate);
      await settle(tester);
      expectCanvas(tester, result.id);
      await finish(tester);
    },
  );
  for (final viaPicker in [false, true]) {
    testWidgets(
      'browsing another album during generation preserves the completed canvas result (picker: $viaPicker)',
      (tester) async {
        final albums = c.read(albumsProvider.notifier);
        late String target, browsing;
        await tester.runAsync(() async {
          target = await albums.create('生成目标');
          browsing = await albums.create('浏览旧图');
          final images = c.read(galleryProvider).results;
          await albums.organize(images.skip(4).map((r) => r.id).toSet(), {
            target,
          });
          await albums.organize(images.take(4).map((r) => r.id).toSet(), {
            browsing,
          });
        });
        c.read(desktopLibraryProvider.notifier).choose(target);
        await mount(tester);
        expectCanvas(tester, oldId);
        final work = c
            .read(generationProvider.notifier)
            .generate(using: GenerateState.initial());
        await pumpUntil(tester, () => client.requests.isNotEmpty);
        if (viaPicker) {
          await tester.tap(
            find.byKey(const ValueKey('desktop-library-picker')),
          );
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.byKey(ValueKey('desktop-album-$browsing')));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(
            find.byKey(const ValueKey('desktop-nav-$kTabProfile')),
          );
        } else {
          await tester.tap(
            find.byKey(const ValueKey('desktop-nav-$kTabGallery')),
          );
          await settle(tester);
          await tester.tap(
            find.byKey(ValueKey('desktop-library-card-$browsing')),
          );
        }
        await settle(tester);
        expect(c.read(galleryBrowseAlbumProvider), browsing);
        client.requests.single.add((step: 28, isFinal: true, bytes: bytes));
        expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
        final result = c.read(galleryProvider).results.first;
        expect(c.read(albumsProvider).ofImage(result.id), {target});
        expect(
          c.read(shellIndexProvider),
          viaPicker ? kTabProfile : kTabGallery,
        );
        await tester.tap(find.byKey(const ValueKey('desktop-nav-$kTabCreate')));
        await settle(tester);
        expect(
          tester.widget<ResultChrome>(find.byType(ResultChrome)).result.id,
          result.id,
        );
        expect(c.read(galleryResultPreviewProvider)?.imageId, result.id);
        expect(c.read(galleryBrowseAlbumProvider), browsing);
        await finish(tester);
      },
    );
  }

  testWidgets(
    'choosing history before switching tabs remains selected after background generation',
    (tester) async {
      await mount(tester);
      final work = c
          .read(generationProvider.notifier)
          .generate(using: GenerateState.initial());
      await pumpUntil(tester, () => client.requests.isNotEmpty);
      tester.widget<FilmStrip>(find.byType(FilmStrip)).onSelect(oldId);
      await tester.pump();
      c.read(shellIndexProvider.notifier).select(kTabProfile);
      await settle(tester);
      client.requests.single.add((step: 28, isFinal: true, bytes: bytes));
      expect(await pumpUntilComplete(tester, work), GenOutcome.ok);
      c.read(shellIndexProvider.notifier).select(kTabCreate);
      await settle(tester);
      expectCanvas(tester, oldId);
      await finish(tester);
    },
  );
}
