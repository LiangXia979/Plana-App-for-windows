import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/ui/horizontal_scroll_strip.dart';
import 'package:plana_app/core/util/prompt_block.dart';
import 'package:plana_app/features/assistant/assistant_models.dart';
import 'package:plana_app/features/assistant/assistant_state.dart'
    show proposalSendState;
import 'package:plana_app/features/assistant/widgets/proposal_blocks.dart';

import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/editor/data/tag_translation_service.dart';
import 'package:plana_app/features/editor/editor_models.dart';
import 'package:plana_app/features/editor/editor_settings.dart';
import 'package:plana_app/features/editor/widgets/chip_flow_view.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_presets.dart';
import 'package:plana_app/features/generate/prompt_sections.dart';
import 'package:plana_app/features/generate/state_codec.dart';
import 'package:plana_app/features/generate/widgets/desktop_prompt_card.dart';
import 'package:plana_app/features/generate/widgets/prompt_card.dart';
import 'package:plana_app/features/generate/widgets/character_card.dart';
import 'package:plana_app/l10n/l10n.dart';
import 'package:plana_app/features/inspiration/inspiration_page.dart';
import 'package:plana_app/features/inspiration/codex/codex_models.dart';
import 'package:plana_app/features/inspiration/codex/codex_sheets.dart';
import 'package:plana_app/features/inspiration/external/oc_catalog.dart';
import 'package:plana_app/features/inspiration/external/oc_sources.dart';
import 'package:plana_app/features/inspiration/widgets/inspiration_entry_card.dart';
import 'package:plana_app/features/inspiration/public_tags.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'package:plana_app/features/inspiration/widgets/char_pick_sheet.dart';
import 'package:plana_app/features/inspiration/widgets/tag_filter_chips.dart';
import 'package:plana_app/features/shell/shell_state.dart';
import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

class _MemoryPresets extends PromptPresetsNotifier {
  @override
  Future<PromptPresetsState> build() async =>
      const PromptPresetsState(presets: kDefaultPromptPresets);

  @override
  Future<void> setActive(String id) async {
    ref.read(generateProvider.notifier).setPromptPreset(id);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopCaptureFonts);
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const entries = [
    TagEntry(
      id: 'traveler',
      category: TagCategory.character,
      name: '林间旅人',
      positive: 'forest, new light',
      negative: 'rain, unwanted blur',
      createdAt: 2,
    ),
    TagEntry(
      id: 'cat',
      category: TagCategory.character,
      name: '夜色猫娘',
      positive: 'cat ears, moonlight',
      negative: 'bad paws, bad tail',
      createdAt: 1,
    ),
    TagEntry(
      id: 'a12',
      category: TagCategory.artist,
      name: 'A12',
      positive: 'artist:wlop, shared artist',
      negative: 'lowres, blurry',
    ),
    TagEntry(
      id: 'a13',
      category: TagCategory.artist,
      name: 'A13',
      positive: 'shared artist, artist:ask',
      negative: 'blurry, artifacts',
    ),
  ];
  late Directory temp;
  late AppStores stores;
  late ProviderContainer container;
  late GenerateNotifier gen;
  late GlobalKey capture;
  late List<OcSource> sources;
  late List<TagEntry> publicCharacters;
  late List<TagEntry> publicStyles;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    capture = GlobalKey();
    sources = [];
    publicCharacters = [];
    publicStyles = [];
    temp = Directory.systemTemp.createTempSync('plana_fold_import_ui_');
    File('${temp.path}/tag_library.json').writeAsStringSync(
      jsonEncode({'entries': entries.map((e) => e.toJson()).toList()}),
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (_) async => temp.path,
    );
    stores = AppStores.ephemeral();
    await stores.prefs.write(
      key: 'editor_settings',
      value: jsonEncode(
        const EditorSettings(
          chipMode: true,
          enableCompletion: false,
          showTranslation: false,
        ).toJson(),
      ),
    );
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        ocSourcesProvider.overrideWith((ref) async => sources),
        promptPresetsProvider.overrideWith(_MemoryPresets.new),
        botSessionProvider.overrideWithBuild(
          (ref, _) async => publicStyles.isEmpty
              ? null
              : const BotSession(sessionId: 'test', botUserId: 'owner'),
        ),
        publicTagsProvider.overrideWith(
          (ref, category) async => switch (category) {
            TagCategory.character => publicCharacters,
            TagCategory.artist => publicStyles,
            _ => [],
          },
        ),
        tagAuthorNamesProvider.overrideWith((ref) async => {}),
        tagTranslationServiceProvider.overrideWith((ref) {
          final service = TagTranslationService(enabled: false, baseUrl: '');
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    gen = container.read(generateProvider.notifier);
    gen.setModel('NAI 4.5 Full');
    container.read(shellIndexProvider.notifier).select(kTabInspiration);
  });

  tearDown(() {
    container.dispose();
    stores.flushNow();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    expect(temp.parent.absolute.path, Directory.systemTemp.absolute.path);
    temp.deleteSync(recursive: true);
  });

  Finder key(String name) => find.byKey(ValueKey(name));

  void expectCharacterToolbar(WidgetTester tester) {
    final source = tester.getRect(key('quick-picker-character-scope'));
    final search = tester.getRect(key('quick-picker-search'));
    expect(source.center.dy, closeTo(search.center.dy, 1));
    expect(source.right, lessThan(search.left));
    expect(source.width, lessThanOrEqualTo(180));
    expect(search.width, greaterThan(source.width));
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TagFilterChips),
      ),
      findsNothing,
    );
  }

  Finder flowIn(String prefix) => find.descendant(
    of: key('$prefix-tags'),
    matching: find.byType(ChipFlowView),
  );
  CharacterPrompt character(String id) =>
      gen.state.characters.singleWhere((c) => c.id == id);

  Future<void> mount(
    WidgetTester tester, {
    Widget? proposal,
    bool withCharacterCard = false,
    bool sidebar = false,
  }) async {
    tester.view.physicalSize = const Size(1300, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() => container.read(tagLibraryProvider.future));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light().copyWith(
              platform: TargetPlatform.windows,
              textTheme: AppTheme.light().textTheme.apply(
                fontFamily: 'Microsoft YaHei',
              ),
            ),
            home: Consumer(
              builder: (context, ref, _) => IndexedStack(
                index: ref.watch(shellIndexProvider) == kTabCreate ? 0 : 1,
                children: [
                  Scaffold(
                    body: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: 380,
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              ?proposal,
                              const PromptCard(),
                              if (withCharacterCard)
                                const CharacterCard()
                              else
                                for (final c
                                    in ref.watch(generateProvider).characters)
                                  Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: DesktopPromptCard(
                                      key: ValueKey(c.id),
                                      charId: c.id,
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  InspirationPage(embedded: sidebar),
                ],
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

  Future<void> openPicker(WidgetTester tester, String section) async {
    final item = key('$section-quick-inspiration');
    expect(item, findsNothing);
    await tap(tester, key('$section-more'));
    await tap(tester, item);
  }

  Future<void> importEntries(
    WidgetTester tester,
    List<String> ids, {
    bool asCharacters = false,
  }) async {
    for (final id in ids) {
      await tap(tester, key('inspiration-select-$id'));
    }
    await tap(
      tester,
      asCharacters
          ? find.widgetWithText(FilledButton, '加入角色')
          : key('inspiration-selection-prompt'),
    );
    // Import records usage on disk before navigating back to creation.
    for (
      var i = 0;
      i < 100 && container.read(shellIndexProvider) != kTabCreate;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(container.read(shellIndexProvider), kTabCreate);
    expect(key('desktop-prompt-tags'), findsOneWidget);
  }

  Future<void> deleteFold(
    WidgetTester tester,
    String prefix,
    String name,
  ) async {
    final finder = flowIn(prefix);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    final view = tester.widget<ChipFlowView>(finder);
    final units = topLevelUnits(view.controller.text, view.foldBodies);
    final index = units.indexWhere((unit) => unit.fold?.name == name);
    expect(
      index,
      isNonNegative,
      reason: 'The imported side must be a fold chip',
    );
    await tester.tapAt(
      tester.state<ChipFlowViewState>(finder).chipAnchor(index)!.center,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('大屏编辑提示词').hitTestable().last);
    await tap(tester, find.text('移除此块'));
    await tap(tester, key('studio-back'));
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  }

  Future<void> loadLegacyFolds(WidgetTester tester, List<TagEntry> used) async {
    final draft = appendTagPromptsFolded(
      positiveDraft: gen.state.prompt,
      negativeDraft: gen.state.negativePrompt,
      entries: used,
    );
    gen.setPrompts(
      positive: outputOf(draft.positiveDraft),
      negative: outputOf(draft.negativeDraft),
      positiveRaw: draft.positiveDraft,
      negativeRaw: draft.negativeDraft,
      promptFoldLinks: draft.links,
    );
    container.read(shellIndexProvider.notifier).select(kTabCreate);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'quick pickers add to the main or character prompts and follow both preferences',
    (tester) async {
      await mount(tester, withCharacterCard: true);
      container.read(shellIndexProvider.notifier).select(kTabCreate);
      await tester.pumpAndSettle();
      final settings = container.read(themeSettingsProvider.notifier);
      settings.patch((s) => s.copyWith(foldLibraryImports: false));
      await openPicker(tester, 'prompt');
      final dialog = find.byType(Dialog);
      final l = tester.element(dialog).l10n;
      await tap(
        tester,
        find.descendant(of: dialog, matching: find.text(l.catStyle)),
      );
      await tap(tester, key('inspiration-select-a12'));
      await captureDesktop(tester, capture, 'quick-inspiration-picker');
      await tap(tester, find.text(l.addLibN(1)));
      expect(gen.state.sections.last.name, 'A12');
      expect(gen.state.sections.last.positive, contains('artist:wlop'));
      expect(gen.state.sections.last.foldLinks, isEmpty);
      settings.patch((s) => s.copyWith(foldLibraryImports: true));
      await openPicker(tester, 'character');
      expect(find.text(l.catStyle), findsNothing);
      await tap(tester, key('inspiration-select-traveler'));
      await tap(tester, find.text(l.addCharsN(1)));
      final added = gen.state.characters.single;
      expect(added.source, 'traveler');
      expect(added.positive, contains('forest'));
      expect(added.negative, contains('rain'));
      expect(added.foldLinks, isNotEmpty);
      settings.patch((s) => s.copyWith(showQuickInspiration: false));
      await tester.pumpAndSettle();
      for (final section in ['prompt', 'character']) {
        await tap(tester, key('$section-more'));
        expect(key('$section-quick-inspiration'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
      expect(
        ThemeSettings.fromJson(
          container.read(themeSettingsProvider).toJson(),
        ).showQuickInspiration,
        isFalse,
      );
      expect(ThemeSettings.fromJson({}).showQuickInspiration, isTrue);
      await finish(tester);
    },
  );

  testWidgets(
    'character picker follows the sidebar and writes the selected form and cover',
    (tester) async {
      final cover = File(
        'examples/inspiration-previews/coastal-station.png',
      ).absolute;
      expect(cover.existsSync(), isTrue);
      final source = OcSource(
        File('${temp.path}/settings.hive').uri,
        'Linked OC library',
        OcCatalog.parse({
          'characters': [
            {
              'id': 'oc',
              'name': 'Moon',
              'owner': 'Artist',
              'aliases': ['Luna'],
              'forms': [
                {
                  'id': 'base',
                  'name': 'Base',
                  'prompt': 'silver hair',
                  'negative': 'bangs',
                },
                {
                  'id': 'winter',
                  'name': 'Winter',
                  'prompt': 'red coat',
                  'negative': 'sandals',
                  'image': cover.path,
                },
              ],
            },
          ],
        }),
        false,
      );
      sources.add(source);
      await mount(tester, withCharacterCard: true, sidebar: true);
      expect(container.read(characterLibraryScopeProvider), source.id);
      await tap(tester, key('sidebar-scope-0'));
      container.read(shellIndexProvider.notifier).select(kTabCreate);
      await tester.pumpAndSettle();
      await openPicker(tester, 'character');
      final dropdown = key('quick-picker-character-scope');
      expect(tester.widget<DropdownButton<String>>(dropdown).value, 'mine');
      expectCharacterToolbar(tester);
      await tap(tester, key('inspiration-select-traveler'));
      await tap(tester, dropdown);
      await tap(tester, find.text(source.label).hitTestable().last);
      final dialog = find.byType(Dialog);
      expectCharacterToolbar(tester);
      await tester.enterText(key('quick-picker-search'), 'artist winter');
      await tester.pumpAndSettle();
      final winter = find.descendant(
        of: dialog,
        matching: find.byType(InspirationEntryCard),
      );
      expect(winter, findsOneWidget);
      final card = tester.widget<InspirationEntryCard>(winter);
      expect(card.entry.name, 'Moon · Winter');
      expect(File(card.preview!).uri, cover.uri);
      await tap(tester, key('inspiration-select-${card.entry.id}'));
      await tap(tester, key('quick-picker-confirm'));
      expect(gen.state.characters.map((c) => c.source), [
        'traveler',
        card.entry.id,
      ]);
      final added = gen.state.characters.last;
      expect(added.name, card.entry.name);
      expect(added.positive, 'red coat');
      expect(added.negative, 'sandals');
      expect(added.avatar, card.preview);
      expect(added.source, card.entry.id);
      container.read(shellIndexProvider.notifier).select(kTabInspiration);
      await tester.pumpAndSettle();
      expect(key('external-library-list'), findsOneWidget);
      expect(key('inspiration-select-${card.entry.id}'), findsOneWidget);
      container.read(shellIndexProvider.notifier).select(kTabCreate);
      await tester.pumpAndSettle();
      await tester.tap(
        key('character-avatar-${added.id}'),
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<DropdownButton<String>>(dropdown).value, source.id);
      await tester.enterText(key('quick-picker-search'), 'Base');
      await tester.pumpAndSettle();
      final base = tester.widget<InspirationEntryCard>(
        find.descendant(
          of: dialog,
          matching: find.byType(InspirationEntryCard),
        ),
      );
      await tap(tester, key('inspiration-select-${base.entry.id}'));
      await tap(
        tester,
        find.text(tester.element(find.byType(AlertDialog)).l10n.replace).last,
      );
      final replaced = gen.state.characters.last;
      expect(gen.state.characters.first.source, 'traveler');
      expect(replaced.id, added.id);
      expect(replaced.source, base.entry.id);
      expect(replaced.positive, 'silver hair');
      expect(replaced.negative, 'bangs');
      expect(replaced.avatar, isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'the character chooser switches between a connected catalogue and public characters',
    (tester) async {
      final website = OcSource(
        Uri.parse('https://example.invalid/'),
        'Connected library',
        OcCatalog.parse({
          'characters': [
            {'id': 'web', 'name': 'Atlas OC', 'prompt': 'green scarf'},
          ],
        }),
        false,
      );
      sources.add(website);
      publicCharacters.add(
        const TagEntry(
          id: 'pub_guest',
          category: TagCategory.character,
          name: 'Public OC',
          positive: 'gold scarf',
        ),
      );
      await mount(tester, withCharacterCard: true);
      await tap(tester, key('inspiration-source-${website.id}'));
      container.read(shellIndexProvider.notifier).select(kTabCreate);
      await tester.pumpAndSettle();
      await openPicker(tester, 'character');
      final chooser = key('quick-picker-character-scope');
      expect(tester.widget<DropdownButton<String>>(chooser).value, website.id);
      final dialog = find.byType(Dialog);
      final remote = tester.widget<InspirationEntryCard>(
        find.descendant(
          of: dialog,
          matching: find.byType(InspirationEntryCard),
        ),
      );
      expect(remote.entry.name, 'Atlas OC');
      await tap(tester, key('inspiration-select-${remote.entry.id}'));
      await tap(tester, chooser);
      await tap(
        tester,
        find.text(tester.element(dialog).l10n.publicLibrary).hitTestable().last,
      );
      await tap(tester, key('inspiration-select-pub_guest'));
      await tap(tester, key('quick-picker-confirm'));
      expect(gen.state.characters.map((c) => c.positive), [
        'green scarf',
        'gold scarf',
      ]);
      container.read(shellIndexProvider.notifier).select(kTabInspiration);
      await tester.pumpAndSettle();
      expect(key('inspiration-select-pub_guest'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'desktop picker uses compact local style groups, recent order and published styles',
    (tester) async {
      const mixed = TagEntry(
        id: 'mixed',
        category: TagCategory.artist,
        name: '秋日水彩画师串2（暖色调 · 柔光变体）',
        positive: 'artist:sample',
        tags: ['混合风格串', '暖色'],
        favorite: true,
        extra: {
          'aaaliceStyleSettings': {'qualityPreset': 'standard', 'ucPreset': 1},
        },
      );
      const legacy = TagEntry(
        id: 'legacy',
        category: TagCategory.artist,
        name: 'B5',
        models: ['v4.5-full'],
      );
      final series = [
        for (var i = 1; i <= 10; i++)
          TagEntry(id: 'c$i', category: TagCategory.artist, name: 'C$i'),
      ];
      publicStyles = [
        const TagEntry(
          id: 'pub_online',
          publicId: 'online',
          category: TagCategory.artist,
          name: 'Online',
          createdBy: 'owner',
        ),
      ];
      File('${temp.path}/tag_library.json').writeAsStringSync(
        jsonEncode({
          'entries': [
            for (final entry in [...entries, mixed, legacy, ...series])
              entry.toJson(),
          ],
          'usage': {
            'artist-style': ['legacy', 'missing', 'a12'],
          },
        }),
      );
      await mount(tester);
      container.read(shellIndexProvider.notifier).select(kTabCreate);
      await tester.pumpAndSettle();
      await openPicker(tester, 'prompt');
      final grid = key('quick-picker-grid');
      final cards = find.descendant(
        of: grid,
        matching: find.byType(InspirationEntryCard),
      );
      Iterable<String> ids() => tester
          .widgetList<InspirationEntryCard>(cards)
          .map((card) => card.entry.id);
      expect(ids(), [
        'a12',
        'a13',
        'legacy',
        ...series.map((e) => e.id),
        'mixed',
      ]);
      for (final (width, columns) in [(760.0, 4), (980.0, 5), (1250.0, 7)]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        final layout =
            tester.widget<GridView>(grid).gridDelegate
                as SliverGridDelegateWithFixedCrossAxisCount;
        expect(layout.crossAxisCount, columns, reason: 'width $width');
        final top = tester.getTopLeft(cards.first).dy;
        expect(tester.getTopLeft(cards.at(columns - 1)).dy, top);
        expect(tester.getTopLeft(cards.at(columns)).dy, greaterThan(top));
        await captureDesktop(tester, capture, 'quick-picker-styles-$columns');
        final card = tester.widget<InspirationEntryCard>(cards.first);
        expect(card.compactStyle, isTrue);
        expect(
          layout.mainAxisExtent,
          InspirationEntryCard.extent(
            tagCategoryDef(TagCategory.artist),
            card.width,
            TextScaler.noScaling,
            compactStyle: true,
          ),
        );
      }
      expect(find.byTooltip('${mixed.name}\n暖色'), findsOneWidget);
      await tap(tester, key('quick-picker-style-tags'));
      final tags = key('inspiration-tag-picker');
      expect(
        find.descendant(of: tags, matching: find.text('混合风格串')),
        findsNothing,
      );
      await tap(tester, find.descendant(of: tags, matching: find.text('暖色')));
      await tap(
        tester,
        find.descendant(of: tags, matching: find.byType(CloseButton)),
      );
      expect(ids(), ['mixed']);
      await tap(tester, key('style-section-artist'));
      expect(ids(), ['a12', 'a13', ...series.map((e) => e.id)]);
      await tap(tester, key('style-section-legacy'));
      expect(ids(), ['legacy']);
      await tap(tester, key('style-section-local'));
      await tap(tester, key('quick-picker-style-favorites'));
      expect(ids(), ['mixed']);
      await tap(tester, key('style-section-mixed'));
      await tap(tester, key('inspiration-select-mixed'));
      await tap(tester, key('style-section-recent'));
      expect(ids(), ['legacy', 'a12']);
      await tap(tester, key('style-section-published'));
      expect(ids(), ['pub_online']);
      expect(gen.fixedStyleSubject, isFalse);
      expect(gen.state.promptPresetId, isNot('official/standard/light'));
      await tap(tester, key('quick-picker-confirm'));
      expect(gen.state.promptPresetId, 'official/standard/light');
      await finish(tester);
    },
  );

  testWidgets(
    'desktop quick picker matches whole style numbers and ranks abbreviated names',
    (tester) async {
      TagEntry style(
        String name, {
        String prompt = '',
        TagOrigin origin = TagOrigin.local,
      }) => TagEntry(
        id: name,
        category: TagCategory.artist,
        name: name,
        positive: prompt,
        origin: origin,
      );
      final styles = [
        style('X.Y.Z 10'),
        style('X.Y.Z 2'),
        style('XYZ', origin: TagOrigin.favorited),
        style('蓝画师串5（变体）'),
        style('A50'),
        style('A1', prompt: '1.5::artist:xyz::'),
      ];
      File('${temp.path}/tag_library.json').writeAsStringSync(
        jsonEncode({'entries': styles.map((e) => e.toJson()).toList()}),
      );
      await mount(tester);
      container.read(shellIndexProvider.notifier).select(kTabCreate);
      await tester.pumpAndSettle();
      await openPicker(tester, 'prompt');

      Future<void> search(String query, List<String> expected) async {
        await tester.enterText(key('quick-picker-search'), query);
        await tester.pumpAndSettle();
        final cards = tester.widgetList<InspirationEntryCard>(
          find.descendant(
            of: key('quick-picker-grid'),
            matching: find.byType(InspirationEntryCard),
          ),
        );
        expect(cards.map((card) => card.entry.name), expected, reason: query);
      }

      await search('5', ['蓝画师串5（变体）']);
      await search('蓝串5', ['蓝画师串5（变体）']);
      await search('  XyZ  ', ['XYZ', 'X.Y.Z 2', 'X.Y.Z 10', 'A1']);
      await search('', [
        'A1',
        'A50',
        'X.Y.Z 2',
        'X.Y.Z 10',
        'XYZ',
        '蓝画师串5（变体）',
      ]);
      await finish(tester);
    },
  );

  testWidgets(
    'quick picker orders a mouse sweep across categories and separates vertical and Shift scrolling',
    (tester) async {
      // Seed the on-disk library before mounting the Create entry point.
      File('${temp.path}/tag_library.json').writeAsStringSync(
        jsonEncode({
          'entries': [
            for (final entry in entries) entry.toJson(),
            for (var i = 0; i < 22; i++)
              TagEntry(
                id: 'sweep-$i',
                category: TagCategory.character,
                name: '灵感角色横向滚动测试长名称 $i',
                positive: 'test $i',
                createdAt: 100 - i,
              ).toJson(),
          ],
        }),
      );
      await mount(tester, withCharacterCard: true);
      container.read(shellIndexProvider.notifier).select(kTabCreate);
      await tester.pumpAndSettle();
      await openPicker(tester, 'prompt');
      final dialog = find.byType(Dialog);
      final l = tester.element(dialog).l10n;
      final confirm = key('quick-picker-confirm');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tap(tester, key('inspiration-select-a12'));
      await tap(
        tester,
        find.descendant(
          of: key('quick-picker-categories'),
          matching: find.text(l.catCharacter),
        ),
      );
      final grid = tester.widget<GridView>(key('quick-picker-grid'));
      expect(
        (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        5,
      );
      Future<void> sweep(int from, int to) async {
        final start = tester.getCenter(key('inspiration-card-sweep-$from'));
        final end = tester.getCenter(key('inspiration-card-sweep-$to'));
        final drag = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(Offset(end.dx < start.dx ? -24 : 24, 0));
        await tester.pump();
        await drag.moveTo(end);
        await tester.pump();
        await drag.up();
        await tester.pumpAndSettle();
      }

      await sweep(4, 0);
      expect(find.text(l.addLibN(6)), findsOneWidget);
      expect(find.text('1. A12'), findsOneWidget);
      expect(find.text('2. 灵感角色横向滚动测试长名称 4'), findsOneWidget);
      expect(find.text('6. 灵感角色横向滚动测试长名称 0'), findsOneWidget);
      await captureDesktop(tester, capture, 'quick-picker-desktop-sweep');
      final strip = tester.widget<HorizontalScrollStrip>(
        key('quick-picker-tray'),
      );
      expect(strip.controller.position.maxScrollExtent, greaterThan(0));
      Future<void> wheel(Offset point) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: point,
            kind: PointerDeviceKind.mouse,
            scrollDelta: const Offset(0, 120),
          ),
        );
        await tester.pumpAndSettle();
      }

      final overTray = tester.getCenter(key('quick-picker-tray'));
      await wheel(overTray);
      expect(grid.controller!.offset, greaterThan(0));
      expect(strip.controller.offset, 0);
      final vertical = grid.controller!.offset;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await wheel(tester.getCenter(key('quick-picker-grid')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(strip.controller.offset, greaterThan(0));
      expect(grid.controller!.offset, vertical);
      strip.controller.jumpTo(0);
      grid.controller!.jumpTo(0);
      await tester.pumpAndSettle();
      final track = tester.getRect(key('quick-picker-tray'));
      final thumb = await tester.startGesture(
        Offset(track.left + 16, track.bottom - 4),
        kind: PointerDeviceKind.mouse,
      );
      await thumb.moveBy(const Offset(100, 0));
      await thumb.up();
      await tester.pumpAndSettle();
      expect(strip.controller.offset, greaterThan(0));
      expect(grid.controller!.offset, 0);
      strip.controller.jumpTo(0);
      await tester.pumpAndSettle();
      await tap(tester, key('quick-unpick-tag:artist/a12'));
      expect(find.text('1. 灵感角色横向滚动测试长名称 4'), findsOneWidget);
      await sweep(1, 3);
      expect(find.text(l.addLibN(2)), findsOneWidget);
      await tap(tester, key('quick-picker-clear'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.byTooltip(l.close).last);
      await tester.pumpAndSettle();
      await finish(tester);
    },
  );

  testWidgets(
    'a narrow desktop picker keeps search, selection and confirmation reachable',
    (tester) async {
      tester.view.physicalSize = const Size(430, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() => container.read(tagLibraryProvider.future));
      LibraryPicks? result;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await showLibraryPickSheet(context);
                  },
                  child: const Text('Pick'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Pick'));
      await tester.pumpAndSettle();
      final search = key('quick-picker-search');
      await tester.enterText(search, 'A13');
      await tester.pumpAndSettle();
      expect(key('inspiration-select-a12'), findsNothing);
      await tap(tester, key('inspiration-select-a13'));
      await tester.enterText(search, 'no matching card');
      await tester.pumpAndSettle();
      expect(find.text('1. A13'), findsOneWidget);
      await tap(
        tester,
        find.descendant(
          of: key('quick-picker-categories'),
          matching: find.text(
            tester.element(find.byType(Dialog)).l10n.catCharacter,
          ),
        ),
      );
      expectCharacterToolbar(tester);
      expect(key('quick-picker-confirm').hitTestable(), findsOneWidget);
      await tap(tester, key('quick-picker-confirm'));
      expect(result!.single.tag!.entry.id, 'a13');
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  for (final (inCanvas, paired, unlabelled) in [
    (false, false, false),
    (true, false, false),
    (false, true, false),
    (true, true, false),
    (false, false, true),
    (true, false, true),
  ]) {
    testWidgets(
      'AI temporary block opens and saves with the library editor, canvas=$inCanvas paired=$paired unlabelled=$unlabelled',
      (tester) async {
        const body = 'moonlight, pale clouds';
        const exclusion = 'fog, 0.7::sunlight::';
        final name = unlabelled ? '环境与构图' : '月下庭院';
        final positive = unlabelled ? 'high complexity,\n$body' : body;
        final wire = {
          'positive': positive,
          'negative': paired ? exclusion : '',
          if (!unlabelled)
            'blocks': {
              'positive': [paired ? '场景·月下庭院' : '场景·月下庭院:moon'],
              if (paired) 'negative': ['场景·月下庭院・mOoN'],
            },
        };
        final draw = DrawProposal(
          positive: positive,
          negative: paired ? exclusion : '',
          blocks: PromptBlock.fromDraw(
            wire,
            wire,
            (s) => s,
            recoverWith: const {},
          ),
        );
        if (inCanvas) {
          var i = 0;
          final s = proposalSendState(
            gen.state,
            draw,
            SectionImport.clear,
            allowEditNegative: true,
            newId: () => 'id${i++}',
          );
          gen.setPrompts(
            positive: s.prompt,
            positiveRaw: s.promptRaw,
            negative: s.negativePrompt,
            negativeRaw: s.negativePromptRaw,
            promptFoldLinks: s.promptFoldLinks,
          );
        }
        container.read(shellIndexProvider.notifier).select(kTabCreate);
        await mount(
          tester,
          proposal: inCanvas ? null : ProposalBlocks(draw: draw),
        );
        if (inCanvas) {
          final flow = tester.widget<ChipFlowView>(flowIn('desktop-prompt'));
          expect(
            flow.controller.foldIcons.values,
            contains(Icons.dark_mode_outlined),
          );
          final moon = String.fromCharCode(Icons.dark_mode_outlined.codePoint);
          expect(
            tester
                .widgetList<Text>(
                  find.descendant(
                    of: flowIn('desktop-prompt'),
                    matching: find.byType(Text),
                  ),
                )
                .any(
                  (w) =>
                      w.textSpan
                          ?.toPlainText(includeSemanticsLabels: false)
                          .contains(moon) ==
                      true,
                ),
            isTrue,
          );
          final anchor = tester
              .state<ChipFlowViewState>(flowIn('desktop-prompt'))
              .chipAnchor(unlabelled ? 1 : 0)!;
          await tester.tapAt(anchor.center);
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: key('fold-inspector'),
              matching: find.byIcon(Icons.dark_mode_outlined),
            ),
            findsOneWidget,
          );
          if (paired) await tap(tester, key('fold-inspector-负面'));
          await tap(tester, find.byTooltip('存为灵感块'));
        } else {
          expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);
          await tap(tester, find.widgetWithText(ChoiceChip, '$name · 场景'));
          expect(find.text(body), findsOneWidget);
          if (paired) {
            await tap(tester, find.widgetWithText(ChoiceChip, '负面'));
            expect(find.text(exclusion), findsOneWidget);
          }
          await tap(tester, find.text('存为灵感块'));
        }
        await pumpUntil(
          tester,
          () => key('tag-editor-dialog').evaluate().isNotEmpty,
        );
        expect(find.text('新建场景'), findsOneWidget);
        expect(find.widgetWithText(TextField, body), findsOneWidget);
        expect(
          container.read(tagLibraryProvider).requireValue.entries,
          hasLength(entries.length),
        );
        await tester.tap(
          find.descendant(
            of: key('tag-editor-save-actions'),
            matching: find.text('保存'),
          ),
        );
        await pumpUntil(
          tester,
          () => key('tag-editor-dialog').evaluate().isEmpty,
        );
        final saved = container
            .read(tagLibraryProvider)
            .requireValue
            .entries
            .singleWhere((e) => e.category == TagCategory.scene);
        expect(saved.positive, body);
        expect(saved.negative, paired ? exclusion : '');
        expect(saved.name, name);
        if (inCanvas) {
          expect(gen.state.prompt, positive);
          expect(gen.state.promptFoldLinks.single.sourceEntryId, saved.id);
          expect(gen.state.promptFoldLinks.single.temporaryCategory, isNull);
        } else {
          expect(gen.state.prompt, isNot(body));
        }
        await finish(tester);
      },
    );
  }

  for (final merge in [true, false]) {
    testWidgets(
      'selection opens the library editor and respects auto-merge=$merge',
      (tester) async {
        gen.setPrompts(
          positive: 'sun, 0.8::mist::, snow, tree',
          negative: 'blur',
        );
        container.read(shellIndexProvider.notifier).select(kTabCreate);
        expect(
          container.read(themeSettingsProvider).foldAfterInspirationSave,
          isTrue,
        );
        if (!merge) {
          container
              .read(themeSettingsProvider.notifier)
              .patch((s) => s.copyWith(foldAfterInspirationSave: false));
        }
        await mount(tester);
        final flow = flowIn('desktop-prompt');
        final notifier = tester.state<ChipFlowViewState>(flow);
        await tester.tapAt(notifier.chipAnchor(1)!.center);
        await tester.pumpAndSettle();
        await tester.tapAt(notifier.chipAnchor(2)!.center);
        await tester.pumpAndSettle();
        await tap(tester, find.byTooltip('存为灵感块'));
        await pumpUntil(
          tester,
          () => key('tag-editor-dialog').evaluate().isNotEmpty,
          reason: 'The shortcut opens the existing desktop editor',
        );
        expect(key('tag-editor-dialog'), findsOneWidget);
        expect(
          find.widgetWithText(TextField, '0.8::mist::, snow'),
          findsOneWidget,
        );
        await tap(tester, find.byTooltip('关闭编辑器'));
        expect(
          container.read(tagLibraryProvider).value!.entries,
          hasLength(entries.length),
        );
        expect(gen.state.promptRaw, isEmpty);

        if (find.byTooltip('存为灵感块').evaluate().isEmpty) {
          await tester.tapAt(notifier.chipAnchor(1)!.center);
          await tester.pumpAndSettle();
          await tester.tapAt(notifier.chipAnchor(2)!.center);
          await tester.pumpAndSettle();
        }
        await tap(tester, find.byTooltip('存为灵感块'));
        final nameField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == '给角色起个名字',
        );
        await tester.enterText(nameField, '冬日');
        await tester.tap(find.text('保存到本地'));
        await pumpUntil(
          tester,
          () => key('tag-editor-dialog').evaluate().isEmpty,
        );
        await tester.pumpAndSettle();
        final library = container.read(tagLibraryProvider).requireValue;
        final saved = library.entries.singleWhere((e) => e.name == '冬日');
        expect(saved.positive, '0.8::mist::, snow');
        expect(gen.state.prompt, 'sun, 0.8::mist::, snow, tree');
        expect(gen.state.negativePrompt, 'blur');
        expect(
          gen.state.promptRaw,
          merge ? 'sun, <#冬日: 0.8::mist::, snow#>, tree' : '',
        );
        if (merge) {
          expect(gen.state.promptFoldLinks.single.sourceEntryId, saved.id);
          final anchor = tester.state<ChipFlowViewState>(flow).chipAnchor(1)!;
          await tester.tapAt(anchor.center);
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
          await tap(tester, find.byTooltip('编辑灵感'));
          expect(find.text('编辑角色'), findsOneWidget);
          await tester.enterText(find.widgetWithText(TextField, '冬日'), '雪景');
          await tester.enterText(
            find.widgetWithText(TextField, saved.positive),
            'ice, snow',
          );
          await tester.tap(find.text('保存修改'));
          await pumpUntil(
            tester,
            () => key('tag-editor-dialog').evaluate().isEmpty,
          );
          await tester.pumpAndSettle();
          final edited = container
              .read(tagLibraryProvider)
              .requireValue
              .entries
              .singleWhere((e) => e.id == saved.id);
          expect(edited.name, '雪景');
          expect(edited.positive, 'ice, snow');
          expect(gen.state.promptRaw, 'sun, <#雪景: ice, snow#>, tree');
          expect(gen.state.negativePrompt, 'blur');
        }
        final disk =
            jsonDecode(File('${temp.path}/tag_library.json').readAsStringSync())
                as Map;
        final onDisk = (disk['entries'] as List).cast<Map>().singleWhere(
          (entry) => entry['id'] == saved.id,
        );
        expect(onDisk['name'], merge ? '雪景' : '冬日');
        await finish(tester);
      },
    );
  }

  testWidgets(
    'highlighted text from the expanded editor saves at the original position',
    (tester) async {
      gen.setPrompts(positive: 'before, red hair, blue eyes, after');
      container.read(shellIndexProvider.notifier).select(kTabCreate);
      await mount(tester);
      await tap(tester, key('desktop-prompt-mode'));
      final field = find.descendant(
        of: key('desktop-prompt-text'),
        matching: find.byType(TextField),
      );
      await tester.tapAt(tester.getTopLeft(field) + const Offset(15, 15));
      final controller = tester.widget<TextField>(field).controller!;
      controller.selection = TextSelection(
        baseOffset: controller.text.indexOf('red'),
        extentOffset: controller.text.indexOf(', after'),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('存为灵感块'));
      expect(
        find.widgetWithText(TextField, 'red hair, blue eyes'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == '给角色起个名字',
        ),
        '人像',
      );
      await tester.tap(find.text('保存到本地'));
      await pumpUntil(
        tester,
        () => key('tag-editor-dialog').evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      expect(gen.state.promptRaw, 'before, <#人像: red hair, blue eyes#>, after');
      expect(gen.state.prompt, 'before, red hair, blue eyes, after');
      await finish(tester);
    },
  );

  for (final artist in [false, true]) {
    testWidgets(
      'real library imports create complete named sections even on repeat; artist=$artist',
      (tester) async {
        gen.setPrompts(positive: 'shared artist, forest', negative: 'lowres');
        final used = artist
            ? entries.skip(2).toList()
            : entries.take(2).toList();
        await mount(tester);
        if (artist) await tap(tester, key('inspiration-category-artist'));
        await importEntries(tester, [used.first.id]);
        final original = gen.state.sections.last;
        expect(original.name, used.first.name);
        expect(original.positive, used.first.positive);
        expect(original.negative, used.first.negative);
        await tap(
          tester,
          find.descendant(
            of: key('sec${original.id}'),
            matching: find.byTooltip('停用分区'),
          ),
        );
        container.read(shellIndexProvider.notifier).select(kTabInspiration);
        await tester.pumpAndSettle();
        await importEntries(tester, used.map((e) => e.id).toList());
        final state = gen.state;
        expect(state.sections, hasLength(4));
        expect(state.sections[1].enabled, isFalse);
        expect(state.sections.map((s) => s.id).toSet(), hasLength(4));
        expect(state.prompt, 'shared artist, forest');
        expect(state.negativePrompt, 'lowres');
        for (var i = 0; i < used.length; i++) {
          final section = state.sections[i + 2];
          expect(section.name, used[i].name);
          expect(section.positive, used[i].positive);
          expect(section.negative, used[i].negative);
          expect(
            find.descendant(
              of: key('sec${section.id}'),
              matching: find.text(used[i].name),
            ),
            findsNWidgets(
              2,
            ), // Section heading and the editable fold in the body.
          );
        }
        expect(
          composeSections(state).prompt,
          'shared artist, forest, ${used[0].positive}, ${used[1].positive}',
        );
        final saved = await encodeGenerateState(state, stores.blobs);
        final restored = await decodeGenerateState(saved.json, stores.blobs);
        expect(
          restored.sections.map((s) => s.positive),
          state.sections.map((s) => s.positive),
        );
        expect(
          restored.sections.map((s) => s.name),
          state.sections.map((s) => s.name),
        );
        await captureDesktop(
          tester,
          capture,
          'entry-sections-${artist ? 'artist' : 'character'}',
        );
        await finish(tester);
      },
    );
  }

  testWidgets(
    'turning off library blocks keeps each new entry editable by name',
    (tester) async {
      await mount(tester);
      await importEntries(tester, ['traveler']);
      final original = gen.state.sections.last;
      expect(original.foldLinks, isNotEmpty);
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(foldLibraryImports: false));
      container.read(shellIndexProvider.notifier).select(kTabInspiration);
      await tester.pumpAndSettle();
      await importEntries(tester, ['traveler', 'cat']);
      final rows = gen.state.sections.skip(2).toList();
      expect(rows.map((s) => s.name), ['林间旅人', '夜色猫娘']);
      for (final (i, row) in rows.indexed) {
        expect(
          (row.positive, row.negative),
          (entries[i].positive, entries[i].negative),
        );
        expect((row.positiveRaw, row.negativeRaw), ('', ''));
        expect(row.foldLinks, isEmpty);
        expect(row.sources, [entries[i].id]);
      }
      expect(gen.state.sections[1].positiveRaw, original.positiveRaw);
      container.read(shellIndexProvider.notifier).select(kTabInspiration);
      await tester.pumpAndSettle();
      await importEntries(tester, ['cat'], asCharacters: true);
      final cat = gen.state.characters.last;
      expect(
        (cat.name, cat.source, cat.positive, cat.negative),
        ('夜色猫娘', 'cat', entries[1].positive, entries[1].negative),
      );
      expect((cat.positiveRaw, cat.negativeRaw), ('', ''));
      expect(cat.foldLinks, isEmpty);
      await finish(tester);
    },
  );

  testWidgets(
    'plain Codex sections split NAI roles and explicit append preserves the main draft',
    (tester) async {
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(foldLibraryImports: false));
      const oldDraft = '<#原块: stars, sky#>, ~muted~';
      gen.setPrompts(positive: outputOf(oldDraft), positiveRaw: oldDraft);
      const inline = CodexEntry(
        id: 'night',
        title: '夜景',
        tags:
            'night, 1.4::moon, stars::, [char1+] red hair, [char1-] hat, [char2+] blue hair',
      );
      const fromField = CodexEntry(
        id: 'single',
        title: '凉夏',
        tags: 'summer',
        characters: [CodexCharacter('char1', '1.3::cat ears, blue eyes::')],
      );
      late WidgetRef view;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (_, ref, _) {
              view = ref;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(codexAddToPrompt(view, inline), (added: 2, dropped: 0));
      final section = gen.state.sections.last;
      expect(
        (section.name, section.positive, section.positiveRaw),
        ('夜景', 'night, 1.4::moon, stars::', ''),
      );
      expect(section.foldLinks, isEmpty);
      expect(gen.state.characters.map((c) => c.name), [
        '夜景 · 角色 1',
        '夜景 · 角色 2',
      ]);
      expect(gen.state.characters.first.negative, 'hat');
      expect(gen.state.characters.last.positive, 'blue hair');
      expect(gen.state.characters.every((c) => c.foldLinks.isEmpty), isTrue);
      codexAddToPrompt(view, fromField);
      expect(gen.state.characters.last.name, '凉夏');
      final beforeAppend = gen.state;
      codexAddToPrompt(view, fromField, asSection: false);
      codexAddToPrompt(view, fromField, asSection: false);
      expect(gen.state.sections, beforeAppend.sections);
      expect(gen.state.characters, beforeAppend.characters);
      expect(
        gen.state.promptRaw,
        '$oldDraft, summer, 1.3::cat ears, blue eyes::',
      );
      expect(
        gen.state.prompt,
        'stars, sky, summer, 1.3::cat ears, blue eyes::',
      );
      final settings = container.read(themeSettingsProvider.notifier);
      settings.patch((s) => s.copyWith(foldLibraryImports: true));
      expect(codexAddToPrompt(view, inline), (added: 2, dropped: 0));
      final foldedRole = gen.state.characters[3];
      expect(foldedRole.foldLinks.single.positiveName, foldedRole.name);
      expect(
        parseFolds(foldedRole.negativeRaw).single.name,
        '${foldedRole.name}·排除',
      );
      expect((foldedRole.positive, foldedRole.negative), ('red hair', 'hat'));
      expect(gen.state.characters.first.foldLinks, isEmpty);
      expect(codexAddToPrompt(view, inline), (added: 1, dropped: 1));
      settings.patch((s) => s.copyWith(foldLibraryImports: false));
      gen.setModel('Anima');
      final oldCount = gen.state.characters.length;
      codexAddToPrompt(view, fromField);
      expect(gen.state.characters.length, oldCount);
      expect(gen.state.sections.last.positive, fromField.fullText);
      expect(gen.state.sections.last.positiveRaw, isEmpty);
      await finish(tester);
    },
  );

  testWidgets(
    'codex import defaults to a complete named section, including repeated content',
    (tester) async {
      gen.setPrompts(positive: 'forest, night');
      final entry = CodexEntry.fromJson(const {
        'id': 'fixture',
        'title': 'A24 夜景',
        'tags': 'forest, night',
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => codexAddToPrompt(ref, entry),
                  child: const Text('导入法典'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('导入法典'));
      await tester.pump();
      await tester.tap(find.text('导入法典'));
      await tester.pump();
      expect(gen.state.sections.map((s) => s.name), ['主体', 'A24 夜景', 'A24 夜景']);
      expect(gen.state.sections.last.positive, 'forest, night');
      expect(
        composeSections(gen.state).prompt,
        'forest, night, forest, night, forest, night',
      );
      await finish(tester);
    },
  );

  testWidgets(
    'legacy main folds keep paired delete and undo behavior after the import migration',
    (tester) async {
      gen.setPrompts(
        positive: 'sunrise, forest',
        negative: 'rain, manual exclusion',
      );
      await mount(tester);
      await loadLegacyFolds(tester, entries.take(2).toList());
      final imported = gen.state;
      expect(parseFolds(imported.promptRaw), hasLength(2));
      expect(parseFolds(imported.negativePromptRaw), hasLength(2));
      expect(imported.promptFoldLinks, hasLength(2));
      final traveler = imported.promptFoldLinks.singleWhere(
        (link) => link.positiveName == '林间旅人',
      );
      final cat = imported.promptFoldLinks.singleWhere(
        (link) => link.positiveName == '夜色猫娘',
      );
      expect(traveler.positiveBody, 'new light');
      expect(traveler.negativeBody, 'unwanted blur');

      await tap(tester, key('desktop-prompt-preset'));
      await tap(tester, key('preset-reset'));
      await tap(tester, key('prompt-preset-manager-close'));
      expect(container.read(activePromptPresetIdProvider), 'none');
      expect(gen.state.promptFoldLinks, imported.promptFoldLinks);

      for (final positive in [true, false]) {
        await tap(
          tester,
          key('desktop-prompt-${positive ? 'positive' : 'negative'}-tab'),
        );
        await deleteFold(
          tester,
          'desktop-prompt',
          positive ? traveler.positiveName : traveler.negativeName,
        );
        expect(gen.state.prompt, 'sunrise, forest, cat ears, moonlight');
        expect(
          gen.state.negativePrompt,
          'rain, manual exclusion, bad paws, bad tail',
        );
        expect(gen.state.promptFoldLinks.map((link) => link.id), [cat.id]);
        await tap(tester, key('desktop-prompt-undo'));
        expect(gen.state.prompt, imported.prompt);
        expect(gen.state.negativePrompt, imported.negativePrompt);
        expect(gen.state.promptRaw, imported.promptRaw);
        expect(gen.state.negativePromptRaw, imported.negativePromptRaw);
        expect(gen.state.promptFoldLinks, imported.promptFoldLinks);
      }
      await finish(tester);
    },
  );

  testWidgets(
    'real character import retains paired raw drafts and deletes only the target character pair',
    (tester) async {
      gen.setPrompts(positive: 'main untouched', negative: 'main exclusion');
      gen.addNamedCharactersFrom([
        (
          avatar: null,
          source: null,
          name: '已有角色',
          positive: 'original words',
          negative: 'original negative',
        ),
      ]);
      final existing = gen.state.characters.single;
      await mount(tester);
      await importEntries(tester, ['traveler', 'cat'], asCharacters: true);
      expect(gen.state.characters, hasLength(3));
      final imported = gen.state.characters.singleWhere(
        (c) => c.name == '林间旅人',
      );
      final other = gen.state.characters.singleWhere((c) => c.name == '夜色猫娘');
      for (final c in [imported, other]) {
        expect(parseFolds(c.positiveRaw), hasLength(1));
        expect(parseFolds(c.negativeRaw), hasLength(1));
        expect(c.foldLinks, hasLength(1));
      }
      final prefix = 'desktop-character-${imported.id}';
      final pair = imported.foldLinks.single;
      await tap(tester, key('$prefix-negative-tab'));
      await deleteFold(tester, prefix, pair.negativeName);
      expect(character(imported.id).positive, isEmpty);
      expect(character(imported.id).negative, isEmpty);
      expect(character(imported.id).foldLinks, isEmpty);
      expect(character(existing.id), same(existing));
      expect(character(other.id), same(other));
      expect(gen.state.prompt, 'main untouched');
      expect(gen.state.negativePrompt, 'main exclusion');

      await tap(tester, key('$prefix-undo'));
      final restored = character(imported.id);
      expect(restored.positive, imported.positive);
      expect(restored.negative, imported.negative);
      expect(restored.positiveRaw, imported.positiveRaw);
      expect(restored.negativeRaw, imported.negativeRaw);
      expect(restored.foldLinks, imported.foldLinks);
      await finish(tester);
    },
  );

  testWidgets(
    'mounted editor reloads sidecar-only unlink before deleting an imported fold',
    (tester) async {
      gen.setPrompts(positive: 'forest', negative: 'rain');
      await mount(tester);
      await loadLegacyFolds(tester, [entries.first]);
      final imported = gen.state;
      final pair = imported.promptFoldLinks.single;
      final mountedEditor = tester.state<ChipFlowViewState>(
        flowIn('desktop-prompt'),
      );
      gen.setPrompts(promptFoldLinks: []);
      await tester.pumpAndSettle();
      expect(gen.state.promptRaw, imported.promptRaw);
      expect(gen.state.negativePromptRaw, imported.negativePromptRaw);
      expect(
        tester.state<ChipFlowViewState>(flowIn('desktop-prompt')),
        same(mountedEditor),
      );
      await deleteFold(tester, 'desktop-prompt', pair.positiveName);
      expect(gen.state.prompt, 'forest');
      expect(gen.state.negativePrompt, imported.negativePrompt);
      expect(gen.state.promptFoldLinks, isEmpty);

      await tap(tester, key('desktop-prompt-undo'));
      expect(gen.state.prompt, imported.prompt);
      expect(gen.state.negativePrompt, imported.negativePrompt);
      expect(gen.state.promptFoldLinks, isEmpty);
      await finish(tester);
    },
  );
}
