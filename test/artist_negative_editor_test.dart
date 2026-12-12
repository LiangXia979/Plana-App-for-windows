import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/ui/expand_body.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_sections.dart';
import 'package:plana_app/features/inspiration/save_style.dart';
import 'package:plana_app/features/inspiration/public_tags.dart';
import 'package:plana_app/features/inspiration/tag_editor_page.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

class _StyleBackend extends BackendClient {
  _StyleBackend() : super('https://example.invalid');

  final covers = <String?>[];
  Completer<void>? pending;

  @override
  Future<({String id, String name})> createPublicArtist({
    required String sessionId,
    required String artistString,
    String? name,
    String negative = '',
    String? previewBase64,
    String? addedBy,
    List<String>? models,
    Map<String, dynamic>? recipe,
  }) async {
    covers.add(previewBase64);
    await pending?.future;
    return (id: 'new-public-style', name: name!);
  }

  @override
  Future<void> updatePublicArtist({
    required String sessionId,
    required String id,
    String? artistString,
    String? negative,
    String? previewBase64,
    String? addedBy,
    List<String>? models,
    Map<String, dynamic>? recipe,
  }) async {
    covers.add(previewBase64);
    await pending?.future;
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const saved = TagEntry(
    id: 'artist-fixture',
    category: TagCategory.artist,
    name: '测试画风',
    positive: 'artist:test, soft color',
    negative: 'bad anatomy, worst quality',
    createdAt: 1,
  );
  late Directory temp;
  late File libraryFile;
  late AppStores stores;
  late ProviderContainer container;
  late _StyleBackend backend;
  final capture = GlobalKey();
  final example = File('assets/app_icon.png').readAsBytesSync();
  late GenerateState result;

  setUpAll(loadDesktopCaptureFonts);

  setUp(() {
    result = GenerateState.initial();
    FlutterSecureStorage.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('plana_artist_negative_');
    libraryFile = File('${temp.path}/tag_library.json')
      ..writeAsStringSync(jsonEncode({'entries': []}));
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (_) async => temp.path,
    );
    stores = AppStores.ephemeral();
    backend = _StyleBackend();
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        backendClientProvider.overrideWithValue(backend),
        publicTagsProvider.overrideWith((ref, cat) async => []),
      ],
    );
  });
  tearDown(() {
    container.dispose();
    stores.flushNow();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    expect(temp.parent.absolute.path, Directory.systemTemp.absolute.path);
    temp.deleteSync(recursive: true);
  });

  Finder key(String value) => find.byKey(ValueKey(value));
  Finder field(String hint) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.hintText == hint,
  );
  Finder nameField() => field('给画风起个名字');
  Finder positiveField() => field('例如: wlop, rurudo');
  Finder negativeField() => field('例如: bad anatomy, worst quality');
  String textIn(WidgetTester tester, Finder input) =>
      tester.widget<TextField>(input).controller!.text;
  bool negativeOpen(WidgetTester tester) => tester
      .widget<ExpandBody>(
        find
            .ancestor(of: negativeField(), matching: find.byType(ExpandBody))
            .first,
      )
      .expanded;

  List<TagEntry> diskEntries() => [
    for (final raw
        in (jsonDecode(libraryFile.readAsStringSync()) as Map)['entries']
            as List)
      TagEntry.fromJson(Map<String, dynamic>.from(raw as Map))!,
  ];

  Future<void> mount(WidgetTester tester, {TagEntry? initial}) async {
    if (initial != null) {
      libraryFile.writeAsStringSync(
        jsonEncode({
          'entries': [initial.toJson()],
        }),
      );
    }
    await tester.runAsync(() => container.read(tagLibraryProvider.future));
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light().copyWith(
              textTheme: AppTheme.light().textTheme.apply(
                fontFamily: 'Microsoft YaHei',
              ),
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        key: const ValueKey('result-style'),
                        onPressed: () => showSaveStyle(
                          context,
                          bytes: example,
                          input: result,
                        ),
                        child: const Text('保存结果画风'),
                      ),
                      TextButton(
                        key: const ValueKey('new-artist'),
                        onPressed: () =>
                            showTagEditor(context, cat: TagCategory.artist),
                        child: const Text('新建测试画风'),
                      ),
                      TextButton(
                        key: const ValueKey('edit-artist'),
                        onPressed: () => showTagEditor(
                          context,
                          cat: TagCategory.artist,
                          edit: container
                              .read(tagLibraryProvider)
                              .requireValue
                              .entries
                              .single,
                        ),
                        child: const Text('打开测试画风'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, Finder finder, String value) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.enterText(finder, value);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, {bool create = false}) async {
    await tap(tester, key(create ? 'new-artist' : 'edit-artist'));
    expect(key('tag-editor-dialog'), findsOneWidget);
  }

  Future<void> openPublishing(WidgetTester tester) async {
    await tap(tester, key('style-more-settings'));
    await tester.scrollUntilVisible(
      key('style-publish'),
      300,
      scrollable: find
          .descendant(
            of: key('tag-editor-details'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pump();
    for (
      var attempt = 0;
      attempt < 100 && key('tag-editor-dialog').evaluate().isNotEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 15));
    }
    await tester.pumpAndSettle();
    expect(key('tag-editor-dialog'), findsNothing);
  }

  Future<void> reloadLibrary(WidgetTester tester) async {
    container.invalidate(tagLibraryProvider);
    await tester.runAsync(() => container.read(tagLibraryProvider.future));
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  }

  Future<void> captureResult(
    WidgetTester tester, {
    bool existing = false,
  }) async {
    await tap(tester, key('result-style'));
    final target = key(existing ? 'style-example-dialog' : 'tag-editor-dialog');
    await pumpUntil(tester, () => target.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
  }

  GenerateState styleResult(TagEntry source, {String? positive}) =>
      composeSections(
        GenerateState.initial().copyWith(
          prompt: 'subject, landscape',
          negativePrompt: 'global UC',
          promptPresetId: 'none',
          sections: [
            const PromptSection.main(),
            PromptSection(
              id: 'style',
              artist: true,
              name: source.name,
              positive: positive ?? source.positive,
              negative: source.negative,
              sources: [source.id],
            ),
            const PromptSection(id: 'light', name: '灯光', positive: 'sunlight'),
            const PromptSection(
              id: 'disabled',
              artist: true,
              name: '关闭的串',
              positive: 'blue',
              enabled: false,
            ),
          ],
        ),
      );

  testWidgets(
    'result style defaults to a local variant and preserves the source',
    (tester) async {
      final source = saved.copyWith(name: '蓝画师串11', tags: ['混合风格串', '冬景']);
      await mount(tester, initial: source);
      result = styleResult(source, positive: '1.3::artist:test::, soft color');
      await captureResult(tester);
      expect(textIn(tester, nameField()), '蓝画师串11 变体1');
      expect(textIn(tester, positiveField()), '1.3::artist:test::, soft color');
      expect(textIn(tester, negativeField()), saved.negative);
      expect(
        tester.widget<ChoiceChip>(key('style-group-mixed')).selected,
        isTrue,
      );
      expect(find.text('保存并发布'), findsNothing);
      await captureDesktop(tester, capture, 'save-style-variant');
      await save(tester, '另存为变体');
      final entries = diskEntries();
      expect(entries.length, 2);
      expect(entries.first.toJson(), source.toJson());
      final variant = entries.last;
      expect(variant.positive, '1.3::artist:test::, soft color');
      expect(variant.negative, saved.negative);
      expect(variant.tags, unorderedEquals(source.tags));
      expect(variant.recipe?.promptPresetId, 'none');
      expect(variant.previews.length, 1);
      expect(variant.origin, TagOrigin.local);
      expect(File(variant.previewUrl!).existsSync(), isTrue);
      expect(backend.covers, isEmpty);
      await finish(tester);
    },
  );

  testWidgets(
    'explicit update requires confirmation, preserves the source id, name and tags',
    (tester) async {
      final original = saved.copyWith(tags: ['画师串', '冬景'], favorite: true);
      await mount(tester, initial: original);
      result = styleResult(original, positive: 'ink');
      await captureResult(tester);
      await tap(tester, key('style-update-original'));
      await tap(tester, find.text('取消'));
      expect(diskEntries().single.positive, original.positive);
      await tap(tester, key('style-update-original'));
      await tap(tester, key('style-example-save'));
      await pumpUntil(
        tester,
        () => key('tag-editor-dialog').evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      final updated = diskEntries().single;
      expect(updated.id, original.id);
      expect(updated.name, original.name);
      expect(updated.positive, 'ink');
      expect(updated.isFavorite, isTrue);
      expect(updated.tags, unorderedEquals(original.tags));
      expect(updated.previews.length, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'identical style adds a sample, preserves settings, and can promote the new cover',
    (tester) async {
      final cover = File('${temp.path}/first.png')..writeAsBytesSync(example);
      final original = saved.copyWith(previews: [cover.path], tags: ['旧画师串']);
      await mount(tester, initial: original);
      result = styleResult(original);
      await captureResult(tester, existing: true);
      await captureDesktop(tester, capture, 'save-style-sample');
      await tap(tester, key('style-example-save'));
      await pumpUntil(
        tester,
        () => key('style-example-dialog').evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      final first = diskEntries().single;
      expect(first.previews.length, 2);
      expect(first.previewUrl, cover.path);
      expect(first.recipe, isNull);
      expect(first.tags, original.tags);
      await captureResult(tester, existing: true);
      await tap(tester, key('style-set-cover'));
      await tap(tester, key('style-example-save'));
      await pumpUntil(
        tester,
        () => key('style-example-dialog').evaluate().isEmpty,
      );
      final promoted = diskEntries().single;
      expect(promoted.previews.skip(1), first.previews);
      expect(promoted.previewUrl, isNot(cover.path));
      await finish(tester);
    },
  );

  testWidgets(
    'four samples require choosing a replacement and never evict the cover implicitly',
    (tester) async {
      final previews = [
        for (var i = 0; i < 4; i++)
          (File('${temp.path}/sample-$i.png')..writeAsBytesSync(example)).path,
      ];
      final original = saved.copyWith(previews: previews);
      await mount(tester, initial: original);
      result = styleResult(original);
      await captureResult(tester, existing: true);
      expect(
        tester.widget<FilledButton>(key('style-example-save')).onPressed,
        isNull,
      );
      await tap(tester, key('style-replace-2'));
      await tap(tester, key('style-example-save'));
      await pumpUntil(
        tester,
        () => key('style-example-dialog').evaluate().isEmpty,
      );
      final updated = diskEntries().single;
      expect(updated.previews.length, 4);
      expect(updated.previews[2], isNot(previews[2]));
      for (final i in [0, 1, 3]) {
        expect(updated.previews[i], previews[i]);
      }
      await finish(tester);
    },
  );

  testWidgets(
    'unmarked prompts are opt-in and global negatives are never copied',
    (tester) async {
      await mount(tester);
      result = GenerateState.initial().copyWith(
        prompt: 'my first style',
        negativePrompt: 'global UC',
      );
      await captureResult(tester);
      expect(textIn(tester, positiveField()), isEmpty);
      await tap(tester, find.text('选择画风用词'));
      await tap(tester, key('style-source-main'));
      await tap(tester, find.text('确认'));
      expect(textIn(tester, positiveField()), 'my first style');
      await tap(tester, key('style-save-recipe'));
      await save(tester, '保存到本地');
      final entry = diskEntries().single;
      expect(entry.negative, isEmpty);
      expect(entry.recipe, isNull);
      expect(entry.previews.length, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'saving from a narrow result view combines only enabled style sections',
    (tester) async {
      await mount(tester);
      tester.view.physicalSize = const Size(440, 680);
      result = GenerateState.initial().copyWith(
        prompt: 'person',
        negativePrompt: 'unrelated negative',
        sections: const [
          PromptSection.main(),
          PromptSection(
            id: '1',
            name: 'A3',
            artist: true,
            positive: 'artist:first',
            negative: 'soft',
          ),
          PromptSection(
            id: '2',
            name: 'A6',
            artist: true,
            positive: '1.2::artist:second::',
            negative: 'bad',
          ),
          PromptSection(
            id: '3',
            name: '关闭',
            artist: true,
            positive: 'disabled',
            enabled: false,
          ),
        ],
      );
      await captureResult(tester);
      await tester.scrollUntilVisible(
        key('style-group-mixed'),
        160,
        scrollable: find
            .descendant(
              of: key('tag-editor-details'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ChoiceChip>(key('style-group-mixed')).selected,
        isTrue,
      );
      await save(tester, '保存到本地');
      final entry = diskEntries().single;
      expect(entry.positive, 'artist:first, 1.2::artist:second::');
      expect(entry.negative, 'soft, bad');
      expect(entry.tags, contains('混合风格串'));
      await finish(tester);
    },
  );

  testWidgets(
    'new local style can import actual style fields without the subject',
    (tester) async {
      await mount(tester);
      container
          .read(generateProvider.notifier)
          .setPrompts(positive: 'subject', negative: 'global');
      container.read(generateProvider.notifier).addEntrySections([saved]);
      await open(tester, create: true);
      await tap(tester, find.text('导入画风分区'));
      expect(textIn(tester, positiveField()), saved.positive);
      expect(textIn(tester, negativeField()), saved.negative);
      await finish(tester);
    },
  );

  testWidgets(
    'saving and publishing keeps the edited local original through a failed publication',
    (tester) async {
      final bytes = img.encodePng(img.Image(width: 96, height: 64));
      stores.gallery.initialResults = [
        ResultImage(
          id: 'publish-cover',
          width: 96,
          height: 64,
          seed: 2,
          bytes: bytes,
        ),
      ];
      await mount(tester, initial: saved);
      await container.read(botSessionProvider.future);
      await container
          .read(botSessionProvider.notifier)
          .save(const BotSession(sessionId: 'test'));
      await open(tester);
      await tap(tester, find.text('图库'));
      await tap(tester, key('quick-gallery-image-publish-cover'));
      await openPublishing(tester);
      await tap(tester, find.text('保存并发布'));
      backend.pending = Completer<void>();
      await tester.tap(find.text('我已确认,发布'));
      await pumpUntil(tester, () => backend.covers.isNotEmpty);
      final local = diskEntries().single;
      expect(local.id, saved.id);
      expect(local.origin, TagOrigin.local);
      expect(File(local.previewUrl!).readAsBytesSync(), orderedEquals(bytes));
      backend.pending!.completeError(BackendException('测试发布失败'));
      await pumpUntil(
        tester,
        () => key('tag-editor-dialog').evaluate().isEmpty,
      );
      backend.pending = null;

      await open(tester);
      await openPublishing(tester);
      await tap(tester, find.text('保存并发布'));
      await tester.tap(find.text('我已确认,发布'));
      await pumpUntil(
        tester,
        () => key('tag-editor-dialog').evaluate().isEmpty,
      );
      final published = diskEntries().single;
      expect(published.id, local.id);
      expect(published.publicId, 'new-public-style');
      expect(published.origin, TagOrigin.created);
      expect(published.previewUrl, local.previewUrl);
      expect(backend.covers, [base64Encode(bytes), base64Encode(bytes)]);
      await finish(tester);
    },
  );

  testWidgets(
    'gallery replaces one style slot and its saved cover survives failed sync and retry',
    (tester) async {
      final original = File('assets/app_icon.png').readAsBytesSync();
      final first = File('${temp.path}/first.png')..writeAsBytesSync(original);
      final second = File('${temp.path}/second.png')
        ..writeAsBytesSync(original);
      final bytes = img.encodePng(img.Image(width: 80, height: 40));
      stores.gallery.initialResults = [
        ResultImage(id: 'wide', width: 80, height: 40, seed: 92, bytes: bytes),
      ];
      final entry = saved.copyWith(
        origin: TagOrigin.created,
        publicId: 'style',
        previews: [first.path, second.path],
      );
      await mount(tester, initial: entry);
      await container.read(botSessionProvider.future);
      await container
          .read(botSessionProvider.notifier)
          .save(const BotSession(sessionId: 'test'));

      await open(tester);
      await tap(tester, key('style-other-examples'));
      await tap(tester, key('tag-preview-slot-drop-1'));
      await tap(tester, find.widgetWithText(ListTile, '从图库选取'));
      await tap(tester, key('quick-gallery-image-wide'));
      await save(tester, '保存到本地');
      final slots = diskEntries().single.previews;
      expect(slots.first, first.path);
      expect(File(slots[1]).readAsBytesSync(), orderedEquals(bytes));
      expect(backend.covers, isEmpty);

      await open(tester);
      await tap(tester, key('style-other-examples'));
      await tap(tester, key('tag-preview-slot-drop-1'));
      await tap(tester, find.text('设为封面'));
      backend.pending = Completer<void>();
      await openPublishing(tester);
      await tester.tap(find.text('保存并同步'));
      await pumpUntil(tester, () => backend.covers.isNotEmpty);
      expect(diskEntries().single.previews, slots.reversed.toList());
      expect(backend.covers.single, base64Encode(bytes));
      backend.pending!.completeError(BackendException('测试离线'));
      await pumpUntil(
        tester,
        () => key('tag-editor-dialog').evaluate().isEmpty,
      );
      expect(find.textContaining('公共库同步失败'), findsOneWidget);

      backend.pending = null;
      await reloadLibrary(tester);
      await open(tester);
      await openPublishing(tester);
      await save(tester, '保存并同步');
      expect(backend.covers, [base64Encode(bytes), base64Encode(bytes)]);
      expect(diskEntries().single.previews, slots.reversed.toList());
      await finish(tester);
    },
  );

  testWidgets(
    'new artist starts folded, saves entered negative, and reopens it expanded from disk',
    (tester) async {
      await mount(tester);
      await open(tester, create: true);
      expect(find.text('负面提示词'), findsOneWidget);
      expect(negativeOpen(tester), isFalse);
      await enter(tester, nameField(), '新画风');
      await enter(tester, positiveField(), 'artist:test, light colors');
      await tap(tester, find.text('负面提示词'));
      expect(negativeOpen(tester), isTrue);
      await enter(tester, negativeField(), '  bad hands, bad eyes  ');
      await tap(tester, find.text('负面提示词'));
      expect(negativeOpen(tester), isFalse);
      await tap(tester, find.text('负面提示词'));
      expect(textIn(tester, negativeField()), '  bad hands, bad eyes  ');
      await save(tester, '保存到本地');
      expect(diskEntries().single.negative, 'bad hands, bad eyes');
      expect(diskEntries().single.positive, 'artist:test, light colors');
      await reloadLibrary(tester);
      await open(tester);
      expect(negativeOpen(tester), isTrue);
      expect(textIn(tester, negativeField()), 'bad hands, bad eyes');
      await captureDesktop(
        tester,
        capture,
        'windows40-artist-negative-expanded',
      );
      await finish(tester);
    },
  );

  testWidgets(
    'existing artist negative can be modified and then cleared persistently',
    (tester) async {
      await mount(tester, initial: saved);
      await open(tester);
      expect(negativeOpen(tester), isTrue);
      expect(textIn(tester, negativeField()), saved.negative);
      await enter(tester, negativeField(), '  edited exclusion  ');
      await save(tester, '保存修改');
      expect(diskEntries().single.negative, 'edited exclusion');
      expect(diskEntries().single.id, saved.id);
      await reloadLibrary(tester);
      await open(tester);
      expect(textIn(tester, negativeField()), 'edited exclusion');
      await enter(tester, negativeField(), '');
      await save(tester, '保存修改');
      expect(diskEntries().single.negative, isEmpty);
      expect(diskEntries().single.positive, saved.positive);
      await reloadLibrary(tester);
      await open(tester);
      expect(negativeOpen(tester), isFalse);
      expect(textIn(tester, negativeField()), isEmpty);
      await finish(tester);
    },
  );

  for (final create in [false, true]) {
    testWidgets(
      'cancelling ${create ? 'new' : 'existing'} artist discards negative edits without touching the library',
      (tester) async {
        await mount(tester, initial: saved);
        final before = libraryFile.readAsStringSync();
        await open(tester, create: create);
        if (create) {
          await enter(tester, nameField(), '未保存');
          await enter(tester, positiveField(), 'uncommitted positive');
          await tap(tester, find.text('负面提示词'));
        }
        await enter(tester, negativeField(), 'uncommitted exclusion');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(key('tag-editor-dialog'), findsNothing);
        expect(libraryFile.readAsStringSync(), before);
        expect(
          container
              .read(tagLibraryProvider)
              .requireValue
              .entries
              .single
              .negative,
          saved.negative,
        );
        await open(tester);
        expect(textIn(tester, negativeField()), saved.negative);
        await finish(tester);
      },
    );
  }

  testWidgets(
    'importing main positive preserves the independently edited artist negative',
    (tester) async {
      container
          .read(generateProvider.notifier)
          .setPrompts(
            positive: 'imported artist, imported color',
            negative: 'global negative should not replace style',
          );
      await mount(tester, initial: saved);
      await open(tester);
      await tap(tester, find.text('导入主提示词'));
      expect(
        textIn(tester, positiveField()),
        'imported artist, imported color',
      );
      expect(textIn(tester, negativeField()), saved.negative);
      await enter(tester, negativeField(), 'my edited style negative');
      await tap(tester, find.text('导入主提示词'));
      expect(textIn(tester, negativeField()), 'my edited style negative');
      await save(tester, '保存修改');
      expect(diskEntries().single.negative, 'my edited style negative');
      expect(diskEntries().single.positive, 'imported artist, imported color');
      await finish(tester);
    },
  );

  testWidgets(
    'favorited public artist shows negative read-only and tag-only save preserves source text',
    (tester) async {
      final favorite = saved.copyWith(
        origin: TagOrigin.favorited,
        publicId: 'public-test',
      );
      container
          .read(generateProvider.notifier)
          .setPrompts(positive: 'available import', negative: 'other');
      await mount(tester, initial: favorite);
      await open(tester);
      expect(negativeOpen(tester), isTrue);
      expect(textIn(tester, negativeField()), saved.negative);
      expect(tester.widget<TextField>(negativeField()).readOnly, isTrue);
      expect(tester.widget<TextField>(positiveField()).readOnly, isTrue);
      expect(tester.widget<TextField>(nameField()).readOnly, isTrue);
      expect(find.text('导入主提示词'), findsNothing);
      expect(find.text('粘贴'), findsNothing);
      expect(find.text('保存修改'), findsNothing);
      expect(find.text('保存并发布'), findsNothing);
      await save(tester, '保存标签修改');
      final result = diskEntries().single;
      expect(result.negative, saved.negative);
      expect(result.positive, saved.positive);
      expect(result.origin, TagOrigin.favorited);
      expect(result.publicId, 'public-test');
      await finish(tester);
    },
  );
}
