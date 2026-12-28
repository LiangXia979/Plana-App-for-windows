import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/l10n/l10n.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/gen_settings.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/core/util/png_meta.dart';
import 'package:plana_app/features/editor/editor_models.dart';
import 'package:plana_app/features/editor/editor_state.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/gallery/albums/album_models.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_presets.dart';
import 'package:plana_app/features/generate/section_layout.dart';
import 'package:plana_app/features/generate/widgets/desktop_prompt_card.dart';
import 'package:plana_app/features/import/import_panel.dart';
import 'package:plana_app/features/import/import_prefs.dart';
import 'package:plana_app/features/import/image_prompt_import.dart';
import 'package:plana_app/features/import/metadata_detail_page.dart';

import 'support/desktop_capture.dart';

class _Presets extends PromptPresetsNotifier {
  @override
  Future<PromptPresetsState> build() async =>
      const PromptPresetsState(presets: kDefaultPromptPresets);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopCaptureFonts);
  final capture = GlobalKey();
  late AppStores stores;
  late ProviderContainer container;
  late Uint8List plain, metadata;
  setUp(() async {
    stores = AppStores.ephemeral();
    plain = Uint8List.fromList(
      img.encodePng(img.Image(width: 320, height: 480)),
    );
    metadata = await writeImageMetadataPng(
      plain,
      source: 'NovelAI Diffusion V4.5 4BDE2A90',
      comment: {
        'prompt': 'cat girl, cherry blossoms',
        'uc': 'new negative',
        'seed': 4321,
        'steps': 28,
        'scale': 6.5,
        'sampler': 'k_euler',
        'noise_schedule': 'native',
      },
    );
  });
  tearDown(() async {
    container.dispose();
    stores.flushNow();
    await stores.gallery.idle;
  });
  Finder key(String name) => find.byKey(ValueKey(name));
  Future<void> drain(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 150 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue);
    await tester.pumpAndSettle();
  }

  Future<void> mount(
    WidgetTester tester, {
    bool desktop = true,
    bool hasMetadata = true,
    Locale locale = const Locale('zh'),
    GalleryImportOrigin? origin,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = desktop
        ? const Size(1440, 900)
        : const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(desktop),
        promptPresetsProvider.overrideWith(_Presets.new),
      ],
    );
    container.read(generateProvider.notifier).setPromptPreset('v5-light');
    container
        .read(generateProvider.notifier)
        .setPrompts(positive: 'original', negative: 'keep negative');
    final theme = AppTheme.light();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: kSupportedLocales,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RepaintBoundary(
                      key: capture,
                      child: ImportImagePanel(
                        bytes: hasMetadata ? metadata : plain,
                        fileName: 'preview.png',
                        displayName: 'preview',
                        origin: origin,
                      ),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await drain(
      tester,
      () =>
          find.byType(ImportImagePanel).evaluate().isNotEmpty &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty,
    );
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'a legacy precise-reference image uses its own saved model when Source omits the tier',
    (tester) async {
      metadata = (await tester.runAsync(
        () => writeImageMetadataPng(
          plain,
          source: 'NovelAI Diffusion V5',
          comment: {'prompt': 'sample', 'seed': 42},
        ),
      ))!;
      const id = 'sample-model-origin';
      await tester.runAsync(
        () => stores.gallery.persistResult(
          ResultImage(
            id: id,
            width: 320,
            height: 480,
            seed: 42,
            bytes: metadata,
            input: GenerateState.initial().copyWith(
              params: const GenParams(model: 'NAI 5.0 Full'),
              charRefs: [CharRefItem(id: 'ref', image: plain)],
            ),
          ),
        ),
      );
      await mount(
        tester,
        locale: const Locale('en'),
        origin: const GalleryImportOrigin(imageId: id),
      );
      expect(find.textContaining('NovelAI V5 Full'), findsWidgets);
      expect(find.textContaining('NovelAI V5 Curated'), findsNothing);
      await finish(tester);
    },
  );

  for (final locale in [const Locale('en'), const Locale('ja')]) {
    testWidgets('image import choices and summaries follow $locale', (
      tester,
    ) async {
      final l = lookupAppLocalizations(locale);
      const raw = '猫猫的提示词, cherry blossoms';
      metadata = (await tester.runAsync(
        () => writeImageMetadataPng(
          plain,
          source: 'NovelAI Diffusion V4.5 4BDE2A90',
          comment: {'prompt': raw, 'uc': 'original negative', 'steps': 28},
        ),
      ))!;
      await mount(
        tester,
        locale: locale,
        origin: const GalleryImportOrigin(imageId: 'missing'),
      );
      for (final text in [
        l.importImage,
        l.imageImportUseAsReference,
        l.imageImportAlbumUnavailable,
        l.imageImportWithCharacters,
        l.imageImportFullSetup,
        l.imageImportReplaceAll,
        l.importReplaceMain,
        l.importAppend,
      ]) {
        expect(find.text(text), findsWidgets);
      }
      await tester.tap(find.text(l.imageImportPromptsOnly));
      await tester.pumpAndSettle();
      expect(find.text(l.imageImportPositiveSections(1)), findsOneWidget);
      expect(find.text(l.imageImportSelectedCount(2)), findsOneWidget);
      expect(find.text(raw), findsWidgets);
      expect(find.text('仅提示词'), findsNothing);
      await tester.tap(key('desktop-import-confirm'));
      await tester.pumpAndSettle();
      expect(container.read(generateProvider).prompt, raw);
      await finish(tester);
    });
  }

  testWidgets(
    'the full-window import owns its corners and cancels without changing the draft',
    (tester) async {
      await mount(tester);
      final before = container.read(generateProvider);
      expect(
        tester.getRect(key('desktop-import-window')),
        const Offset(0, 0) & const Size(1440, 900),
      );
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(ImportImagePanel), findsOneWidget);
      await tester.tap(key('desktop-import-close'));
      await tester.pumpAndSettle();
      expect(find.byType(ImportImagePanel), findsNothing);
      expect(container.read(generateProvider), same(before));
      await finish(tester);
    },
  );

  testWidgets(
    'preset aligns with prompt cards and full metadata uses their reading sizes',
    (tester) async {
      final preset = kDefaultPromptPresets.firstWhere(
        (p) => p.id == 'v5-standard',
      );
      final tags = applyPromptPreset(preset, 'garden sky', 'blur');
      metadata = (await tester.runAsync(
        () => writeImageMetadataPng(
          plain,
          source: 'NovelAI Diffusion V5 93F4BD30',
          comment: {
            'prompt': tags.positive,
            'uc': tags.negative,
            'seed': 4321,
            'tag_hint_qt': promptPresetTagHints(preset.id).qt,
            'v4_prompt': {
              'caption': {
                'char_captions': [
                  {'char_caption': 'cat ears'},
                ],
              },
            },
          },
        ),
      ))!;
      await mount(tester);
      final positive = find.text('正向提示词');
      final presetTitle = find.text('提示词预设 · ${preset.name}');
      final titleStyle = tester.widget<Text>(positive).style!;
      final left = tester.getTopLeft(positive).dx;
      final check = key('import-select-正向提示词');
      final shape = find.byWidgetPredicate(
        (w) => w is Material && w.shape is RoundedRectangleBorder,
      );
      final card = find.ancestor(of: check, matching: shape).first;
      final bounds = tester.getRect(card);
      for (final (title, checkbox) in [
        (find.text('负向提示词'), key('import-select-负向提示词')),
        (presetTitle, key('import-select-提示词预设')),
      ]) {
        final style = tester.widget<Text>(title).style!;
        expect(style.fontSize, titleStyle.fontSize);
        expect(style.fontWeight, titleStyle.fontWeight);
        expect(tester.getTopLeft(title).dx, left);
        expect(tester.getTopLeft(checkbox).dx, tester.getTopLeft(check).dx);
        final peer = find.ancestor(of: checkbox, matching: shape).first;
        expect(tester.getRect(peer).left, bounds.left);
        expect(tester.getRect(peer).right, bounds.right);
        expect(
          (tester.widget<Material>(peer).shape as RoundedRectangleBorder)
              .borderRadius,
          (tester.widget<Material>(card).shape as RoundedRectangleBorder)
              .borderRadius,
        );
      }
      await tester.tap(positive);
      await tester.pumpAndSettle();
      final expandedStyle = tester
          .widget<SelectableText>(
            find.descendant(of: card, matching: find.byType(SelectableText)),
          )
          .style!;
      await tester.tap(key('desktop-import-metadata'));
      await tester.pumpAndSettle();
      final list = find
          .descendant(
            of: find.byType(MetadataDetailPage),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final label in ['正向提示词', '负向提示词', '角色提示词', '生成参数', '原始数据']) {
        final title = find.text(label);
        await tester.scrollUntilVisible(title, 180, scrollable: list);
        final style = tester.widget<Text>(title).style!;
        expect(style.fontSize, titleStyle.fontSize);
        expect(style.fontWeight, titleStyle.fontWeight);
        if (label == '生成参数') {
          for (final value in ['SEED', '4321']) {
            expect(
              tester.widget<Text>(find.text(value)).style!.fontSize,
              expandedStyle.fontSize,
            );
          }
        } else {
          final value = switch (label) {
            '正向提示词' => tags.positive,
            '负向提示词' => tags.negative,
            '角色提示词' => 'cat ears',
            _ => '{',
          };
          final body = find.byWidgetPredicate(
            (w) => w is SelectableText && (w.data?.startsWith(value) ?? false),
          );
          final style = tester.widget<SelectableText>(body.first).style!;
          expect(style.fontSize, expandedStyle.fontSize);
          expect(style.height, expandedStyle.height);
        }
      }
      await finish(tester);
    },
  );

  testWidgets(
    'quick picks select only available fields and metadata returns to the same selection',
    (tester) async {
      metadata = (await tester.runAsync(
        () => writeImageMetadataPng(
          plain,
          source: 'NovelAI Diffusion V4.5 4BDE2A90',
          comment: {
            'prompt': 'garden',
            'uc': 'lowres',
            'seed': 4321,
            'steps': 28,
            'scale': 6.5,
            'sampler': 'k_euler',
            'noise_schedule': 'karras',
            'v4_prompt': {
              'caption': {
                'char_captions': [
                  {'char_caption': 'cat ears'},
                ],
              },
            },
          },
        ),
      ))!;
      await mount(tester);
      await tester.tap(find.text('清空').first);
      await tester.pumpAndSettle();
      FilledButton confirm() =>
          tester.widget<FilledButton>(key('desktop-import-confirm'));
      expect(confirm().onPressed, isNull);
      await tester.tap(find.text('仅提示词'));
      await tester.pumpAndSettle();
      expect(confirm().onPressed, isNotNull);
      expect(find.textContaining('（2 项）'), findsOneWidget);
      await tester.tap(key('desktop-import-metadata'));
      await tester.pumpAndSettle();
      expect(find.byType(ImportImagePanel), findsOneWidget);
      expect(key('import-select-负向提示词'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('import-select-负向提示词'), findsOneWidget);
      expect(find.textContaining('（2 项）'), findsOneWidget);
      await tester.tap(find.text('词 + 角色'));
      await tester.pumpAndSettle();
      expect(find.textContaining('（7 项）'), findsOneWidget);
      expect(find.text('1 个角色'), findsOneWidget);
      await tester.tap(find.text('完整复现'));
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      expect(container.read(generateProvider).params.seed, '4321');
      await finish(tester);
    },
  );

  testWidgets(
    'Stable Diffusion previews and imports the chosen weight syntax on a NovelAI canvas',
    (tester) async {
      metadata = withPngITxt(
        plain,
        'parameters',
        '(sunlight:1.2), flowers\nNegative prompt: (fog:1.3)\nSteps: 24, Sampler: Euler, CFG scale: 7, Seed: 33, Size: 320x480, Model: example-xl',
      );
      await mount(tester);
      expect(find.text('Stable Diffusion'), findsOneWidget);
      expect(find.text('1.2::sunlight::, flowers'), findsOneWidget);
      final convert = find.text('自动转换提示词格式');
      await tester.tap(convert);
      await tester.pumpAndSettle();
      expect(find.text('(sunlight:1.2), flowers'), findsOneWidget);
      await tester.tap(convert);
      await tester.tap(find.text('完整复现'));
      await tester.pumpAndSettle();
      expect(find.text('导入所选（2 项）'), findsOneWidget);
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      expect(
        container.read(generateProvider).prompt,
        '1.2::sunlight::, flowers',
      );
      expect(container.read(generateProvider).negativePrompt, '1.3::fog::');
      expect(container.read(generateProvider).params.seed, isNot('33'));
      await finish(tester);
    },
  );

  testWidgets('positive and negative cards share one prompt import control', (
    tester,
  ) async {
    await mount(tester);
    expect(key('image-prompt-import-mode'), findsOneWidget);
    await tester.tap(find.text('正向提示词').first);
    await tester.pumpAndSettle();
    expect(find.text('完全覆盖'), findsOneWidget);
    await tester.tap(find.text('负向提示词').first);
    await tester.pumpAndSettle();
    expect(find.text('完全覆盖'), findsOneWidget);
    await finish(tester);
  });

  for (final legacy in [true, false]) {
    testWidgets('negative-only main in ${legacy ? 'legacy' : 'current'} PNG', (
      tester,
    ) async {
      const style = 'blur, 2::lines, dots, text::, blur, 1::light::';
      const remnant = '2::lines, text::';
      const repeated = '$style, $remnant, $remnant, $style';
      const rows = [
        PromptSection(id: kMainSectionId, name: '主体', negative: repeated),
        PromptSection(
          id: 'a',
          name: 'D33',
          positive: '1.2::light::, field',
          negative: style,
          artist: true,
        ),
        PromptSection(
          id: 'b',
          name: '仰脸接雨',
          positive: 'field, rain',
          negative: 'blur, snow',
        ),
      ];
      final png = (await tester.runAsync(
        () => writeImageMetadataPng(
          plain,
          source: 'NovelAI Diffusion V4.5 4BDE2A90',
          comment: {
            'prompt': '1.2::light::, field, field, rain',
            'uc': '$repeated, $style, blur, snow',
          },
        ),
      ))!;
      final data =
          jsonDecode(encodeSectionLayout(rows)) as Map<String, dynamic>;
      if (legacy) data['v'] = 1;
      metadata = withPngITxt(png, kSectionLayoutKey, jsonEncode(data));
      await mount(tester);
      expect(find.text(legacy ? '4 / 4' : '5 / 5'), findsOneWidget);
      expect(
        key('import-select-负面 · 主体'),
        legacy ? findsNothing : findsOneWidget,
      );
      for (final title in ['正面 · D33', '负面 · D33', '正面 · 仰脸接雨', '负面 · 仰脸接雨']) {
        expect(key('import-select-$title'), findsOneWidget);
      }
      await tester.tap(find.text('替换主体'));
      await tester.pumpAndSettle();
      if (legacy) {
        await captureDesktop(tester, capture, 'negative-section-fixed');
      }
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      final after = container.read(generateProvider);
      expect(
        after.negativePrompt,
        legacy ? '$style, blur, snow' : '$repeated, $style, blur, snow',
      );
      expect(after.promptFoldLinks.where((link) => link.paired), hasLength(2));
      await finish(tester);
    });
  }

  Future<void> mountSections(WidgetTester tester, {bool desktop = true}) async {
    metadata = withSectionLayout(
      (await tester.runAsync(
        () => writeImageMetadataPng(
          plain,
          source: 'NovelAI Diffusion V4.5 4BDE2A90',
          comment: {
            'prompt': '1.2::light::, field, field, rain',
            'uc': 'blur, fog, fog, text',
            'v4_prompt': {
              'caption': {
                'char_captions': [
                  {
                    'char_caption': 'green hair, smile',
                    'char_uc': 'hat, glasses',
                  },
                ],
              },
            },
          },
        ),
      ))!,
      const [
        PromptSection(
          id: 'a',
          name: 'D33',
          positive: '1.2::light::, field',
          negative: 'blur, fog',
          artist: true,
        ),
        PromptSection(
          id: 'b',
          name: '仰脸接雨',
          positive: 'field, rain',
          negative: 'fog, text',
        ),
      ],
    );
    await mount(tester, desktop: desktop);
  }

  for (final append in [false, true]) {
    testWidgets(
      'single-card PNG import preserves named sides and duplicates, append=$append',
      (tester) async {
        await mountSections(tester);
        unawaited(
          container
              .read(genSettingsProvider.notifier)
              .patch((s) => s.copyWith(promptSections: false)),
        );
        await tester.pumpAndSettle();
        final modes = key('image-prompt-import-mode');
        expect(
          find.descendant(of: modes, matching: find.text('替换主体')),
          findsNothing,
        );
        expect(
          find.descendant(of: modes, matching: find.text('完全覆盖')),
          findsOneWidget,
        );
        if (append) {
          await tester.tap(
            find.descendant(of: modes, matching: find.text('追加到末尾')),
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(key('desktop-import-confirm'));
        await drain(
          tester,
          () => find.byType(ImportImagePanel).evaluate().isEmpty,
        );
        final state = container.read(generateProvider);
        expect(state.sections, isEmpty);
        expect(
          state.prompt,
          '${append ? "original, " : ""}1.2::light::, field, field, rain',
        );
        expect(
          state.negativePrompt,
          '${append ? "keep negative, " : ""}blur, fog, fog, text',
        );
        expect(parseFolds(state.promptRaw).map((f) => f.name), [
          '正面 · D33',
          '正面 · 仰脸接雨',
        ]);
        expect(state.promptFoldLinks.where((x) => x.paired), hasLength(2));
        expect(state.characters.single.positive, 'green hair, smile');
        await finish(tester);
      },
    );
  }

  for (final mode in ImagePromptImportMode.values) {
    testWidgets('PNG section cards and character blocks in ${mode.name}', (
      tester,
    ) async {
      await mountSections(tester);
      for (final title in ['正面 · D33', '负面 · D33', '正面 · 仰脸接雨', '负面 · 仰脸接雨']) {
        expect(key('import-select-$title'), findsOneWidget);
      }
      expect(find.text('4 / 4'), findsOneWidget);
      await tester.tap(find.text('仅提示词'));
      await tester.pumpAndSettle();
      expect(find.text('导入所选（4 项）'), findsOneWidget);
      await tester.tap(find.text('词 + 角色'));
      await tester.pumpAndSettle();
      final option = find.descendant(
        of: key('image-prompt-import-mode'),
        matching: find.text(
          mode.label(tester.element(key('image-prompt-import-mode')).l10n),
        ),
      );
      await tester.tap(option);
      await tester.pumpAndSettle();
      if (mode == ImagePromptImportMode.replaceMain) {
        await captureDesktop(tester, capture, 'image-import-sections');
      }
      await tester.tap(key('import-select-负面 · D33'));
      await tester.pumpAndSettle();
      expect(find.text('3 / 4'), findsOneWidget);
      expect(find.text('负向 1 分区'), findsOneWidget);
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      final after = container.read(generateProvider);
      final character = after.characters.single;
      expect(character.positive, 'green hair, smile');
      expect(character.negative, 'hat, glasses');
      expect(parseFolds(character.positiveRaw).single.name, '角色 1');
      expect(parseFolds(character.negativeRaw).single.name, '角色 1 · 负面');
      expect(character.foldLinks.single.paired, isTrue);
      if (mode == ImagePromptImportMode.replaceMain) {
        expect(after.prompt, '1.2::light::, field, field, rain');
        expect(after.negativePrompt, 'fog, text');
        expect(parseFolds(after.promptRaw), hasLength(2));
        expect(after.promptFoldLinks.single.negativeName, '负面 · 仰脸接雨');
        container
            .read(editorProvider.notifier)
            .load(
              positive: after.promptRaw,
              negative: after.negativePromptRaw,
              startPositive: true,
            );
        final editor = container.read(editorProvider);
        expect(editor.activeOutput, after.prompt);
        expect(editor.placementOf('正面 · D33')!.negative, isNull);
        expect(editor.placementOf('正面 · 仰脸接雨')!.negative!.name, '负面 · 仰脸接雨');
      } else {
        final sections = after.sections.where((s) => !s.isMain).toList();
        expect(sections.map((s) => s.name), ['D33', '仰脸接雨']);
        expect(sections.first.negative, isEmpty);
        expect(sections.first.negativeRaw, isEmpty);
        expect(sections.last.negative, 'fog, text');
        expect(sections.last.foldLinks.single.negativeName, '负面 · 仰脸接雨');
        expect(
          after.prompt,
          mode == ImagePromptImportMode.addSection ? 'original' : '',
        );
      }
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      final undone = container.read(generateProvider);
      expect(undone.prompt, 'original');
      expect(undone.negativePrompt, 'keep negative');
      expect(undone.promptRaw, isEmpty);
      expect(undone.promptFoldLinks, isEmpty);
      expect(undone.sections, isEmpty);
      expect(undone.characters, isEmpty);
      await finish(tester);
    });
  }

  testWidgets('image blocks survive switching sides in the creation editor', (
    tester,
  ) async {
    await mountSections(tester);
    await tester.tap(key('desktop-import-confirm'));
    await drain(tester, () => find.byType(ImportImagePanel).evaluate().isEmpty);
    final after = container.read(generateProvider);
    final role = after.characters.single;
    final theme = AppTheme.light();
    final cards = GlobalKey();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: kSupportedLocales,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
          ),
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: cards,
                child: Material(
                  color: theme.colorScheme.surfaceContainerLow,
                  child: SizedBox(
                    width: 460,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const DesktopPromptCard(),
                          const SizedBox(height: 14),
                          DesktopPromptCard(charId: role.id),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final prefix = 'desktop-character-${role.id}';
    String text(String id) => tester
        .widget<TextField>(
          find.descendant(
            of: key('$id-text'),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;
    expect(text('desktop-prompt'), contains(foldRefLiteral('正面 · D33')));
    expect(text('desktop-prompt'), contains(foldRefLiteral('正面 · 仰脸接雨')));
    expect(text(prefix), contains(foldRefLiteral('角色 1')));
    await captureDesktop(tester, cards, 'image-import-positive');
    await tester.tap(key('desktop-prompt-negative-tab'));
    await tester.pumpAndSettle();
    await tester.tap(key('$prefix-negative-tab'));
    await tester.pumpAndSettle();
    expect(text('desktop-prompt'), contains(foldRefLiteral('负面 · D33')));
    expect(text('desktop-prompt'), contains(foldRefLiteral('负面 · 仰脸接雨')));
    expect(text(prefix), contains(foldRefLiteral('角色 1 · 负面')));
    await captureDesktop(tester, cards, 'image-import-negative');
    await finish(tester);
    expect(container.read(generateProvider).prompt, after.prompt);
    expect(
      container.read(generateProvider).negativePrompt,
      after.negativePrompt,
    );
  });

  testWidgets(
    'plain image import leaves two blank lines and no character folds',
    (tester) async {
      await mountSections(tester);
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(foldImageImports: false));
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      final after = container.read(generateProvider);
      expect(after.prompt, '1.2::light::, field,\n\n\nfield, rain');
      expect(after.negativePrompt, 'blur, fog,\n\n\nfog, text');
      expect(after.promptRaw, isEmpty);
      expect(after.negativePromptRaw, isEmpty);
      expect(after.characters.single.positiveRaw, isEmpty);
      expect(after.characters.single.negativeRaw, isEmpty);
      await finish(tester);
    },
  );

  testWidgets('phone section lists can import only one negative', (
    tester,
  ) async {
    await mountSections(tester, desktop: false);
    expect(find.text('D33'), findsNWidgets(2));
    for (final item in [
      find.text('D33').first,
      find.text('仰脸接雨').first,
      find.text('D33').last,
    ]) {
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('导入所选内容'));
    await drain(tester, () => find.byType(ImportImagePanel).evaluate().isEmpty);
    final after = container.read(generateProvider);
    expect(after.prompt, 'original');
    expect(after.negativePrompt, 'fog, text');
    expect(parseFolds(after.negativePromptRaw).single.name, '负面 · 仰脸接雨');
    await finish(tester);
  });

  for (final mode in ImagePromptImportMode.values) {
    testWidgets(
      'image prompt import ${mode.name} keeps its promised section behavior and can undo',
      (tester) async {
        await mount(tester);
        const section = PromptSection(
          id: 'kept',
          name: '原有分区',
          positive: 'cat girl',
          positiveRaw: 'cat girl, ~hidden~',
          negative: 'section negative',
          enabled: false,
        );
        container.read(generateProvider.notifier).replaceSections([
          const PromptSection.main(),
          section,
        ]);
        final before = container.read(generateProvider);
        await tester.tap(key('import-select-负向提示词'));
        final option = find.descendant(
          of: key('image-prompt-import-mode'),
          matching: find.text(
            mode.label(tester.element(key('image-prompt-import-mode')).l10n),
          ),
        );
        await tester.ensureVisible(option);
        await tester.tap(option);
        await tester.pumpAndSettle();
        await tester.tap(key('desktop-import-confirm'));
        await drain(
          tester,
          () => find.byType(ImportImagePanel).evaluate().isEmpty,
        );
        final after = container.read(generateProvider);
        expect(after.negativePrompt, 'keep negative');
        if (mode == ImagePromptImportMode.addSection) {
          expect(after.prompt, 'original');
          expect(after.sections[1], same(section));
          expect(after.sections.last.name, '图片导入1');
          expect(after.sections.last.positive, 'cat girl, cherry blossoms');
          expect(after.sections.last.negative, isEmpty);
        } else {
          expect(after.prompt, 'cat girl, cherry blossoms');
          if (mode == ImagePromptImportMode.replaceAll) {
            expect(after.sections, isEmpty);
          } else {
            expect(after.sections, before.sections);
          }
        }
        expect(
          container.read(importPrefsProvider).requireValue.promptMode,
          mode,
        );
        await tester.tap(find.text('撤销'));
        await tester.pumpAndSettle();
        expect(container.read(generateProvider).prompt, before.prompt);
        expect(container.read(generateProvider).sections, before.sections);
        await finish(tester);
      },
    );
  }

  testWidgets(
    'repeat image imports remember additional mode and allocate the next named section',
    (tester) async {
      await mount(tester);
      final option = find.descendant(
        of: key('image-prompt-import-mode'),
        matching: find.text('额外添加'),
      );
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await drain(
        tester,
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      );
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      final after = container.read(generateProvider);
      expect(after.prompt, 'original');
      expect(after.sections.map((s) => s.name), ['主体', '图片导入1', '图片导入2']);
      expect(after.sections[1].positive, after.sections[2].positive);
      expect(after.sections[1].negative, after.sections[2].negative);
      await finish(tester);
    },
  );

  testWidgets('cancelling mode selection does not persist it or edit prompts', (
    tester,
  ) async {
    await mount(tester);
    final before = container.read(generateProvider);
    final option = find.descendant(
      of: key('image-prompt-import-mode'),
      matching: find.text('完全覆盖'),
    );
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(generateProvider), same(before));
    expect(
      container.read(importPrefsProvider).requireValue.promptMode,
      ImagePromptImportMode.replaceMain,
    );
    await finish(tester);
  });

  testWidgets(
    'reverse result uses the selected mode on its original canvas after switching',
    (tester) async {
      await mount(tester, hasMetadata: false);
      final canvases = container.read(canvasWorkspaceProvider.notifier);
      final originalId = container.read(canvasWorkspaceProvider).activeId;
      await tester.tap(find.text('AI 反推提示词'));
      await tester.pumpAndSettle();
      final secondId = canvases.create();
      container
          .read(generateProvider.notifier)
          .setPrompts(positive: 'second canvas');
      // Supply the completed tagger result without calling the live Bot service.
      Navigator.of(
        tester.element(find.byType(AlertDialog)),
      ).pop('original, new tags');
      await tester.pumpAndSettle();
      final option = find.descendant(
        of: key('image-prompt-import-mode'),
        matching: find.text('额外添加'),
      );
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      var workspace = container.read(canvasWorkspaceProvider);
      expect(workspace.activeId, secondId);
      expect(container.read(generateProvider).prompt, 'second canvas');
      final original = workspace.find(originalId)!.prompts;
      expect(original.prompt, 'original');
      expect(original.negativePrompt, 'keep negative');
      expect(original.sections.last.name, '图片导入1');
      expect(original.sections.last.positive, 'original, new tags');
      expect(
        parseFolds(original.sections.last.positiveRaw).single.name,
        '正向提示词',
      );
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      workspace = container.read(canvasWorkspaceProvider);
      expect(workspace.find(originalId)!.prompts.sections, isEmpty);
      expect(container.read(generateProvider).prompt, 'second canvas');
      await finish(tester);
    },
  );

  testWidgets(
    'Curated PNG imports its negative-only preset onto the canvas and undo preserves its saved pair',
    (tester) async {
      const model = 'NAI 4.5 Curated';
      final selection = const OfficialPromptChoice(
        model,
        'standard',
        'light',
      ).id;
      final incoming = const OfficialPromptChoice(model, 'none', 'humanFocus');
      final baked = applyPromptPreset(
        incoming.preset,
        'garden, text: Hello',
        'rain',
      );
      final hints = promptPresetTagHints(incoming.id);
      metadata = (await tester.runAsync(
        () => writeImageMetadataPng(
          plain,
          source: 'NovelAI Diffusion V4.5 C02D4F98',
          comment: {
            'prompt': baked.positive,
            'uc': baked.negative,
            'tag_hint_qt': hints.qt,
            'tag_hint_uc_preset': hints.ucPreset,
          },
        ),
      ))!;
      await mount(tester);
      await drain(tester, () => container.read(promptPresetsProvider).hasValue);
      final gen = container.read(generateProvider.notifier);
      gen.setModel(model);
      await tester.runAsync(
        () =>
            container.read(promptPresetsProvider.notifier).setActive(selection),
      );
      await tester.pumpAndSettle();
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      expect(container.read(generateProvider).prompt, 'garden, text: Hello');
      expect(container.read(generateProvider).negativePrompt, 'rain');
      expect(container.read(activePromptPresetIdProvider), incoming.id);
      expect(
        container.read(modelPresetMemoryProvider)[model]?.activeId,
        selection,
      );
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(container.read(activePromptPresetIdProvider), selection);
      gen.setModel('NAI 5.0 Full');
      gen.setModel(model);
      expect(container.read(activePromptPresetIdProvider), selection);
      await finish(tester);
    },
  );

  for (final presetId in ['v5-light', 'v5-standard']) {
    testWidgets(
      'Medium PNG import selects effort without replacing High sampling: $presetId',
      (tester) async {
        final preset = kDefaultPromptPresets.firstWhere(
          (p) => p.id == presetId,
        );
        final heavy = kDefaultPromptPresets.firstWhere(
          (p) => p.id == 'v5-standard',
        );
        metadata = (await tester.runAsync(
          () => writeImageMetadataPng(
            plain,
            source: 'NovelAI Diffusion V5 93F4BD30',
            comment: {
              'prompt': applyPromptPreset(preset, 'blue sky', '').positive,
              'uc': heavy.negative,
              'tag_hint_qt': promptPresetTagHints(presetId).qt,
              'tag_hint_uc_preset': 0,
              'seed': 123,
              'steps': 14,
              'scale': 5.5,
              'sampler': 'k_euler_ancestral',
              'cfg_rescale': 0,
            },
          ),
        ))!;
        await mount(tester);
        await drain(
          tester,
          () => container.read(promptPresetsProvider).hasValue,
        );
        container
            .read(generateProvider.notifier)
            .applyParams(
              const GenParams(
                model: 'NAI 5.0 Full',
                steps: 35,
                sampler: 'Euler',
                cfgRescale: .6,
              ),
            );
        await tester.tap(key('desktop-import-confirm'));
        await drain(
          tester,
          () => find.byType(ImportImagePanel).evaluate().isEmpty,
        );
        final p = container.read(generateProvider).params;
        expect(p.model, 'NAI 5.0 Full');
        expect(p.activeSteps, 14);
        expect(p.steps, 35);
        expect(p.sampler, 'Euler');
        expect(p.cfgRescale, .6);
        expect(container.read(generateProvider).prompt, 'blue sky');
        expect(
          container.read(generateProvider).negativePrompt,
          'keep negative',
        );
        expect(container.read(activePromptPresetIdProvider), presetId);
        expect(
          container.read(modelPresetMemoryProvider)['NAI 5.0 Full']?.activeId ??
              'none',
          'none',
        );
        final gen = container.read(generateProvider.notifier);
        gen.setModel('NAI 4.5 Full');
        gen.setModel('NAI 5.0 Full');
        expect(container.read(activePromptPresetIdProvider), 'none');
        await finish(tester);
      },
    );
  }

  testWidgets(
    'desktop preview and options sit side by side; resize preserves selection and import semantics',
    (tester) async {
      await mount(tester);
      expect(
        tester.getRect(key('desktop-import-preview')).right,
        lessThan(tester.getRect(key('desktop-import-details')).left),
      );
      expect(tester.getSize(key('desktop-import-window')).width, 1440);
      expect(
        tester.getSize(key('desktop-import-confirm')).width,
        lessThan(220),
      );
      expect(
        tester.widget<Image>(key('desktop-import-preview')).fit,
        BoxFit.contain,
      );
      final footer = tester.getRect(key('desktop-import-footer'));
      await tester.tap(key('import-select-负向提示词'));
      await tester.tap(find.text('正向提示词'));
      await tester.pumpAndSettle();
      expect(tester.getRect(key('desktop-import-footer')), footer);
      tester.view.physicalSize = const Size(700, 650);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(key('desktop-import-confirm').hitTestable(), findsOneWidget);
      await tester.tap(key('desktop-import-confirm'));
      await drain(
        tester,
        () => find.byType(ImportImagePanel).evaluate().isEmpty,
      );
      expect(
        container.read(generateProvider).prompt,
        'cat girl, cherry blossoms',
      );
      expect(container.read(generateProvider).negativePrompt, 'keep negative');
      await finish(tester);
    },
  );

  testWidgets(
    'no metadata keeps reference actions and Escape cancels without changing creation',
    (tester) async {
      await mount(tester, hasMetadata: false);
      expect(key('desktop-import-confirm'), findsNothing);
      expect(find.text('320 × 480'), findsOneWidget);
      expect(find.text('图生图'), findsOneWidget);
      expect(find.text('AI 反推提示词'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ImportImagePanel), findsNothing);
      expect(container.read(generateProvider).prompt, 'original');
      await finish(tester);
    },
  );

  testWidgets('phone import retains its original layout', (tester) async {
    await mount(tester, desktop: false);
    expect(key('desktop-import-window'), findsNothing);
    expect(find.text('导入所选内容'), findsOneWidget);
    expect(find.text('图生图'), findsOneWidget);
    await finish(tester);
  });
}
