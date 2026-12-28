import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/ui/desktop_text_selection.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/core/theme/editor_theme.dart';
import 'package:plana_app/features/editor/editor_page.dart';
import 'package:plana_app/features/editor/data/tag_translation_service.dart';
import 'package:plana_app/features/editor/data/suggestions.dart'
    show cacheTagMeta;
import 'package:plana_app/features/editor/editor_models.dart';
import 'package:plana_app/features/editor/editor_settings.dart';
import 'package:plana_app/features/editor/widgets/annotated_field.dart';
import 'package:plana_app/features/editor/widgets/chip_flow_view.dart';
import 'package:plana_app/features/editor/widgets/editor_settings_sheet.dart';
import 'package:plana_app/features/editor/widgets/tag_panel.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/widgets/desktop_prompt_card.dart';
import 'package:plana_app/features/generate/widgets/prompt_card.dart';

import 'support/desktop_capture.dart';

void main() {
  final capture = GlobalKey();
  setUpAll(loadDesktopCaptureFonts);
  late ProviderContainer container;
  late AppStores stores;
  late GenerateNotifier gen;
  setUp(() async {
    stores = AppStores.ephemeral();
    await stores.prefs.write(
      key: 'editor_settings',
      value: jsonEncode(
        const EditorSettings(
          enableCompletion: false,
          showTranslation: false,
        ).toJson(),
      ),
    );
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        tagTranslationServiceProvider.overrideWith((ref) {
          final service = TagTranslationService(enabled: false, baseUrl: '');
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    gen = container.read(generateProvider.notifier);
  });
  tearDown(() {
    container.dispose();
    stores.flushNow();
  });

  Finder key(String value) => find.byKey(ValueKey(value));
  Finder input(String prefix) => find.descendant(
    of: key('$prefix-text'),
    matching: find.byType(TextField),
  );
  Future<void> mount(
    WidgetTester tester, {
    bool promptHeader = false,
    Color? seed,
  }) async {
    final theme = AppTheme.light(seed);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (_, child) => DesktopTextSelection(child: child!),
            theme: theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: 'Microsoft YaHei'),
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 310,
                  child: SingleChildScrollView(
                    child: Consumer(
                      builder: (context, ref, _) => Column(
                        children: [
                          if (promptHeader)
                            const PromptCard()
                          else
                            const DesktopPromptCard(),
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
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> edit(WidgetTester tester, String prefix, String text) async {
    await tester.ensureVisible(input(prefix));
    await tester.enterText(input(prefix), text);
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.pumpAndSettle();
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  test('weight backgrounds deepen to 2 and -1 and saturate there', () {
    for (final palette in [EditorPalette.light, EditorPalette.dark]) {
      expect(palette.weightWash(1), isNull);
      expect(palette.weightWash(1.2)!.a, lessThan(palette.weightWash(1.7)!.a));
      expect(palette.weightWash(1.7)!.a, lessThan(palette.weightWash(2)!.a));
      expect(palette.weightWash(2), palette.weightWash(5));
      expect(palette.weightWash(.7)!.a, lessThan(palette.weightWash(.3)!.a));
      expect(palette.weightWash(.3)!.a, lessThan(palette.weightWash(0)!.a));
      expect(palette.weightWash(0)!.a, lessThan(palette.weightWash(-1)!.a));
      expect(palette.weightWash(-1), palette.weightWash(-2));
      expect(
        palette.weightWash(1.2)!.r,
        greaterThan(palette.weightWash(1.2)!.b),
      );
      expect(palette.weightWash(.7)!.b, greaterThan(palette.weightWash(.7)!.r));
    }
  });

  testWidgets(
    'main and character sessions save immediately and isolate tabs, undo and imports',
    (tester) async {
      gen.setPrompts(positive: 'sunrise', negative: 'rain');
      gen.addCharacter();
      gen.addCharacter();
      final a = gen.state.characters[0].id;
      final b = gen.state.characters[1].id;
      gen.updateCharacter(a, positive: 'white hair', negative: 'hat');
      gen.updateCharacter(b, positive: 'blue hair', negative: 'glasses');
      await mount(tester);
      await edit(tester, 'desktop-prompt', '1.2::sunrise::, 0.7::mist:: ');
      expect(gen.state.prompt, '1.2::sunrise::, 0.7::mist::');
      expect(
        tester
            .widget<TextField>(input('desktop-prompt'))
            .controller!
            .text
            .endsWith(' '),
        isTrue,
        reason: 'Wire normalization must not reset the active draft or caret',
      );
      await tap(tester, 'desktop-character-$a-negative-tab');
      await edit(tester, 'desktop-character-$a', 'blurry');
      await edit(tester, 'desktop-character-$b', '1.5::silver hair::');
      expect(gen.state.characters[0].positive, 'white hair');
      expect(gen.state.characters[0].negative, 'blurry');
      expect(gen.state.characters[1].positive, '1.5::silver hair::');
      expect(gen.state.negativePrompt, 'rain');
      await tap(tester, 'desktop-character-$a-undo');
      expect(gen.state.characters[0].negative, 'hat');
      expect(gen.state.characters[1].positive, '1.5::silver hair::');
      gen.setPrompts(positive: 'external import');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input('desktop-prompt')).controller!.text,
        'external import',
      );
      gen.removeCharacter(a);
      await tester.pumpAndSettle();
      expect(gen.state.prompt, 'external import');
      expect(gen.state.characters.single.id, b);
      await finish(tester);
      expect(gen.state.characters.single.positive, '1.5::silver hair::');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'long main and role prompts grow without a nested scroll viewport in both modes',
    (tester) async {
      final long = List.generate(
        80,
        (i) => '1.2::mountain $i::, 0.7::mist $i::',
      ).join(', ');
      gen.setPrompts(positive: long);
      gen.addCharacter();
      final id = gen.state.characters.single.id;
      gen.updateCharacter(id, positive: long);
      await mount(tester);
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        0,
        reason:
            'Loading an unfocused long prompt must not jump to its last line',
      );
      for (final prefix in ['desktop-prompt', 'desktop-character-$id']) {
        expect(tester.getSize(key('$prefix-text')).height, greaterThan(600));
        final field = tester.widget<TextField>(input(prefix));
        expect(field.maxLines, isNull);
        expect(field.controller!.text, long);
        for (final scroll in tester.stateList<ScrollableState>(
          find.descendant(
            of: key('$prefix-text'),
            matching: find.byType(Scrollable),
          ),
        )) {
          expect(scroll.position.maxScrollExtent, 0);
        }
      }
      await tap(tester, 'desktop-prompt-mode');
      expect(
        tester.getSize(key('desktop-prompt-tags')).height,
        greaterThan(600),
      );
      expect(
        find.descendant(
          of: key('desktop-prompt-tags'),
          matching: find.byType(SingleChildScrollView),
        ),
        findsNothing,
      );
      expect(gen.state.prompt, long);
      await finish(tester);
    },
  );

  testWidgets(
    'single-tag strip follows its token through caret movement and scrolling',
    (tester) async {
      gen.setPrompts(
        positive: List.generate(70, (i) => 'mountain $i').join(', '),
      );
      await mount(tester);
      final field = tester.state<AnnotatedFieldState>(
        find.byType(AnnotatedField),
      );
      final text = tester.widget<TextField>(input('desktop-prompt'));
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final extent = scroll.maxScrollExtent;
      final height = tester.getSize(key('desktop-prompt-text')).height;
      await tester.tapAt(
        tester.getTopLeft(input('desktop-prompt')) + const Offset(15, 15),
      );
      text.controller!.selection = const TextSelection.collapsed(offset: 5);
      await tester.pumpAndSettle();
      Rect panel() => tester.getRect(key('desktop-tag-popover'));
      final token = parseToks(text.controller!.text).first;
      expect(panel().bottom, closeTo(field.tokenAnchor(token)!.top - 6, .1));
      final first = panel();
      expect(first.height, lessThanOrEqualTo(40));
      text.controller!.selection = const TextSelection.collapsed(offset: 8);
      await tester.pumpAndSettle();
      expect(
        panel(),
        first,
        reason: 'The strip belongs to the word, not to each letter',
      );
      expect(scroll.maxScrollExtent, closeTo(extent, .01));
      expect(tester.getSize(key('desktop-prompt-text')).height, height);

      scroll.jumpTo(8);
      await tester.pumpAndSettle();
      expect(panel().top, closeTo(first.top - 8, .1));
      scroll.jumpTo(500);
      await tester.pumpAndSettle();
      expect(key('desktop-tag-popover'), findsNothing);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(key('desktop-tag-popover'), findsOneWidget);

      text.controller!.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 20,
      );
      await tester.pumpAndSettle();
      expect(find.byType(BatchPanel), findsOneWidget);
      expect(panel().height, lessThanOrEqualTo(40));
      expect(key('tag-save-inspiration'), findsOneWidget);
      await captureDesktop(tester, capture, 'creation-multiselect-strip');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('desktop-tag-popover'), findsNothing);
      text.controller!.selection = const TextSelection.collapsed(offset: 8);
      await tester.pumpAndSettle();
      expect(key('desktop-tag-popover'), findsOneWidget);

      await tester.tapAt(const Offset(700, 550));
      await tester.pumpAndSettle();
      expect(key('desktop-tag-popover'), findsNothing);
      await finish(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'right-clicking a compact selection keeps the extra actions scoped to the selected tags',
    (tester) async {
      gen.setPrompts(positive: 'alpha, beta, gamma');
      await mount(tester);
      final field = tester.widget<TextField>(input('desktop-prompt'));
      await tester.tap(input('desktop-prompt'));
      field.controller!.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 11,
      );
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getCenter(key('tag-reset-weight')),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('提取为新分区'), findsOneWidget);
      await tester.tap(find.text('{ }'));
      await tester.pumpAndSettle();
      expect(gen.state.prompt, '{alpha, beta}, gamma');
      await finish(tester);
    },
  );

  testWidgets(
    'a long sentence has direct copy and reset actions in its micro toolbar',
    (tester) async {
      const sentence = 'a cat is sitting in the warm sun by the sea';
      gen.setPrompts(positive: '1.3::$sentence::, blue sky');
      await mount(tester);
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: input('desktop-prompt'),
          matching: find.byType(EditableText),
        ),
      );
      final render = editable.renderEditable;
      final point = render.localToGlobal(
        render.getLocalRectForCaret(const TextPosition(offset: 11)).center,
      );
      await tester.tapAt(point, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final panel = key('desktop-tag-popover');
      expect(tester.getSize(panel).height, lessThanOrEqualTo(40));
      await captureDesktop(tester, capture, 'sidebar-tag-strip');
      expect(
        find.descendant(of: panel, matching: find.byIcon(Icons.language)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: panel, matching: find.byIcon(Icons.more_horiz)),
        findsNothing,
      );
      expect(key('tag-copy'), findsOneWidget);
      expect(key('desktop-prompt-favorites'), findsNothing);
      await tester.tap(key('tag-reset-weight'));
      await tester.pumpAndSettle();
      expect(gen.state.prompt, '$sentence, blue sky');
      await finish(tester);
    },
  );

  testWidgets(
    'chip multi-selection actions anchor to the last click and keep the selection',
    (tester) async {
      gen.setPrompts(positive: 'sunrise, mist, rain');
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      final before = tester.getSize(key('desktop-prompt-tags')).height;
      await tester.tapAt(flow.chipAnchor(0)!.center);
      await tester.pumpAndSettle();
      expect(find.byType(TagPanel), findsOneWidget);
      await tester.tapAt(flow.chipAnchor(1)!.center);
      await tester.pumpAndSettle();
      expect(find.byType(BatchPanel), findsOneWidget);
      final rect = tester.getRect(key('desktop-tag-popover'));
      final chip = flow.chipAnchor(1)!;
      final host = tester.getRect(key('desktop-prompt-tags'));
      expect(
        rect.center.dx,
        closeTo(
          chip.center.dx.clamp(
            host.left + 4 + rect.width / 2,
            host.right - 4 - rect.width / 2,
          ),
          1,
        ),
      );
      expect(rect.height, lessThanOrEqualTo(40));
      expect(rect.overlaps(chip), isFalse);
      expect(key('tag-save-inspiration'), findsOneWidget);
      expect(tester.getSize(key('desktop-prompt-tags')).height, before);
      await tester.tap(
        find.descendant(
          of: key('desktop-tag-popover'),
          matching: find.byIcon(Icons.add),
        ),
      );
      await tester.pumpAndSettle();
      expect(gen.state.prompt, contains('1.1::'));
      expect(find.byType(BatchPanel), findsOneWidget);
      expect(tester.widget<ChipFlowView>(find.byType(ChipFlowView)).selection, {
        0,
        1,
      });
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('desktop-tag-popover'), findsNothing);
      expect(
        tester.widget<ChipFlowView>(find.byType(ChipFlowView)).selection,
        isEmpty,
      );
      await finish(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Ctrl+A selects all tags only in the active prompt session', (
    tester,
  ) async {
    gen.setPrompts(positive: 'sunrise, mist, rain', negative: 'cloud, snow');
    gen.addCharacter();
    final id = gen.state.characters.single.id;
    gen.updateCharacter(id, positive: 'blue hair, green eyes');
    await mount(tester);
    await tap(tester, 'desktop-prompt-mode');
    Finder flowIn(String prefix) => find.descendant(
      of: key('$prefix-tags'),
      matching: find.byType(ChipFlowView),
    );
    Future<void> selectAll() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    final mainFlow = flowIn('desktop-prompt');
    final charFlow = flowIn('desktop-character-$id');
    await tester.tapAt(
      tester.state<ChipFlowViewState>(mainFlow).chipAnchor(0)!.center,
    );
    await tester.pumpAndSettle();
    await selectAll();
    expect(tester.widget<ChipFlowView>(mainFlow).selection, {0, 1, 2});
    expect(tester.widget<ChipFlowView>(charFlow).selection, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.ensureVisible(charFlow);
    await tester.tapAt(
      tester.state<ChipFlowViewState>(charFlow).chipAnchor(0)!.center,
    );
    await tester.pumpAndSettle();
    await selectAll();
    expect(tester.widget<ChipFlowView>(charFlow).selection, {0, 1});
    expect(tester.widget<ChipFlowView>(mainFlow).selection, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: charFlow,
      matching: find.byType(TextField),
    );
    await tester.enterText(input, 'draft words');
    await selectAll();
    expect(tester.widget<ChipFlowView>(charFlow).selection, isEmpty);
    final editing = tester.widget<TextField>(input).controller!;
    expect(editing.selection.textInside(editing.text), contains('draft words'));
    expect(gen.state.prompt, 'sunrise, mist, rain');
    await tester.enterText(input, '');
    await selectAll();
    expect(tester.widget<ChipFlowView>(charFlow).selection, {0, 1});
    await finish(tester);
  });

  for (final target in ['main', 'negative', 'character']) {
    testWidgets('pasting a tag batch commits all $target tags with one undo', (
      tester,
    ) async {
      const batch =
          'lowres, bad quality, -2::chibi, doll::, 1.5::blue sky::, last tag';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') return {'text': batch};
          if (call.method == 'Clipboard.hasStrings') return {'value': true};
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      gen.setPrompts(positive: 'sunrise', negative: 'rain');
      gen.addCharacter();
      final id = gen.state.characters.single.id;
      gen.updateCharacter(id, positive: 'green eyes');
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      if (target == 'negative') {
        await tap(tester, 'desktop-prompt-negative-tab');
      }
      final prefix = target == 'character'
          ? 'desktop-character-$id'
          : 'desktop-prompt';
      final flow = find.descendant(
        of: key('$prefix-tags'),
        matching: find.byType(ChipFlowView),
      );
      final tail = find.descendant(of: flow, matching: find.byType(TextField));
      await tester.ensureVisible(tail);
      await tester.tap(tail);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      String prompt() => target == 'character'
          ? gen.state.characters.single.positive
          : target == 'negative'
          ? gen.state.negativePrompt
          : gen.state.prompt;
      final original = target == 'character'
          ? 'green eyes'
          : target == 'negative'
          ? 'rain'
          : 'sunrise';
      expect(prompt(), '$original, $batch');
      expect(
        chipInputBody(tester.widget<TextField>(tail).controller!.text),
        isEmpty,
      );
      if (target != 'main') expect(gen.state.prompt, 'sunrise');
      await tap(tester, '$prefix-undo');
      expect(prompt(), original);
      await finish(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'context menu paste replaces the tail selection and submits, while typing stays a draft',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            return {'text': 'blue sky, mist'};
          }
          if (call.method == 'Clipboard.hasStrings') return {'value': true};
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      gen.setPrompts(positive: 'sunrise');
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final tail = find.descendant(
        of: find.byType(ChipFlowView),
        matching: find.byType(TextField),
      );
      await tester.enterText(tail, 'draft');
      expect(gen.state.prompt, 'sunrise');
      final input = tester.widget<TextField>(tail).controller!;
      input.selection = TextSelection(
        baseOffset: kChipInputPad.length,
        extentOffset: input.text.length,
      );
      final editable = tester.state<EditableTextState>(
        find.descendant(of: tail, matching: find.byType(EditableText)),
      );
      editable.showToolbar();
      await tester.pumpAndSettle();
      final toolbar = tester.widget<AdaptiveTextSelectionToolbar>(
        find.byType(AdaptiveTextSelectionToolbar),
      );
      toolbar.buttonItems!
          .firstWhere((item) => item.type == ContextMenuButtonType.paste)
          .onPressed!();
      await tester.pumpAndSettle();
      expect(gen.state.prompt, 'sunrise, blue sky, mist');
      expect(chipInputBody(input.text), isEmpty);
      await finish(tester);
    },
  );

  testWidgets(
    'group chips and single tags share saturated effective weight colours',
    (tester) async {
      gen.setPrompts(
        positive:
            '2::single::, 5::group a, group b::, -1::low::, -2::blue a, blue b::, 0::zero::',
      );
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      Color? background(String name) => tester
          .element(find.text(name))
          .findAncestorWidgetOfExactType<Material>()!
          .color;
      expect(background('group a'), background('single'));
      expect(background('group b'), background('single'));
      expect(background('blue a'), background('low'));
      expect(background('blue b'), background('low'));
      expect(background('zero'), isNot(background('low')));
      await finish(tester);
    },
  );

  testWidgets(
    'category headers fold paired markers without changing text or weights',
    (tester) async {
      const original =
          '<artist>\n'
          'artist:monyami, 0.8::artist:nada namie::, 2::artist:jyt::, '
          '0.7::artist:aliceyawnin::, 0.75::artist:waka (wk4444)::, artist:op na yarou\n'
          '<artist>\n\n<style>\n'
          'year 2024, year 2025, year 2026, -2::chibi, doll::, best quality, '
          'amazing quality, very aesthetic, amazing, high detail, ultra-detailed, '
          'extremely detailed, 8k, wallpaper, absurdres\n<style>';
      gen.setPrompts(positive: original);
      for (final (tag, translation) in [
        ('year 2024', '2024年'),
        ('year 2025', '2025年'),
        ('year 2026', '2026年'),
        ('chibi', 'Q版'),
        ('doll', '人偶'),
        ('best quality', '最佳画质'),
        ('amazing quality', '惊人的质量'),
        ('very aesthetic', '极具美感'),
        ('amazing', '惊人'),
        ('high detail', '高细节'),
        ('ultra-detailed', '超细致'),
        ('extremely detailed', '极致细节'),
        ('absurdres', '超高分辨率'),
      ]) {
        cacheTagMeta(tag, trans: translation);
      }
      await tester.binding.setSurfaceSize(const Size(310, 638));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await mount(tester, seed: const Color(0xFFF5A4BB));
      await tester.runAsync(
        () => container
            .read(editorSettingsProvider.notifier)
            .patch((v) => v.copyWith(showTranslation: true)),
      );
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      expect(find.text('<artist>'), findsOneWidget);
      expect(find.text('艺术家'), findsOneWidget);
      expect(
        tester.getCenter(find.text('<artist>')).dx,
        lessThan(tester.getCenter(find.text('艺术家')).dx),
      );
      expect(find.text('6 项'), findsOneWidget);
      expect(find.text('15 项'), findsOneWidget);
      expect(find.text('nada namie'), findsOneWidget);
      expect(find.text('0.8×'), findsOneWidget);
      expect(find.text('-2×'), findsOneWidget);
      expect(find.text('Q版'), findsOneWidget);
      expect(flow.chipAnchor(1)!.height, lessThan(flow.chipAnchor(9)!.height));
      expect(key('chip-category-divider-8'), findsOneWidget);
      expect(flow.chipRows(), isNotNull);
      await captureDesktop(tester, capture, 'desktop-chip-categories');
      await tap(tester, 'chip-category-0');
      expect(find.text('nada namie'), findsNothing);
      expect(find.text('chibi'), findsOneWidget);
      expect(flow.chipAnchor(1), isNull);
      await tap(tester, 'chip-category-0');
      expect(find.text('nada namie'), findsOneWidget);
      await tap(tester, 'desktop-prompt-mode');
      expect(find.byType(ChipFlowView), findsNothing);
      expect(gen.state.prompt, original);
      await finish(tester);
    },
  );

  testWidgets(
    'category matching handles repeated, custom, and inline markers independently',
    (tester) async {
      const original =
          '<单词1>   星星   <单词1>, <单词1>, 月亮, <单词1>, artist:outside, <风景> sky, sea <风景>';
      gen.setPrompts(positive: original);
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      expect(find.text('<单词1>'), findsNWidgets(2));
      expect(find.text('星星'), findsOneWidget);
      expect(find.text('sky'), findsOneWidget);
      expect(find.text('sea'), findsOneWidget);
      expect(find.text('artist:outside'), findsOneWidget);
      expect(key('chip-category-divider-1'), findsOneWidget);
      expect(key('chip-category-divider-5'), findsNothing);
      await tap(tester, 'chip-category-0');
      expect(find.text('星星'), findsNothing);
      expect(find.text('月亮'), findsOneWidget);
      expect(gen.state.prompt, original);
      await finish(tester);
    },
  );

  testWidgets('category leaves loose, mismatched and weighted markers alone', (
    tester,
  ) async {
    const original =
        '<artist>, artist:raw, <style>, <空>, <a>, x, </a>, 2::<tag>, y, <tag>::, <lora:name:1>';
    gen.setPrompts(positive: original);
    await mount(tester);
    await tap(tester, 'desktop-prompt-mode');
    expect(
      find.byWidgetPredicate(
        (w) => w.key.toString().contains('chip-category-'),
      ),
      findsNothing,
    );
    expect(find.text('artist:raw'), findsOneWidget);
    expect(find.text('<空>'), findsOneWidget);
    expect(find.text('<tag>'), findsNWidgets(2));
    expect(gen.state.prompt, original);
    await finish(tester);
  });

  testWidgets('text categories are opt-in and stored choices take precedence', (
    t,
  ) async {
    expect(const ThemeSettings().textCategories, isFalse);
    expect(ThemeSettings.fromJson({}).textCategories, isFalse);
    for (final enabled in [true, false]) {
      expect(
        ThemeSettings.fromJson(
          ThemeSettings(textCategories: enabled).toJson(),
        ).textCategories,
        enabled,
      );
    }
    const raw = '<style>, sky, <style>';
    gen.setPrompts(positive: raw);
    await mount(t);
    expect(key('text-category-menu'), findsNothing);
    expect(t.widget<TextField>(input('desktop-prompt')).controller!.text, raw);
    await tap(t, 'desktop-prompt-mode');
    expect(key('chip-category-0'), findsOneWidget);
    await finish(t);
  });

  Finder body(int index) => find.descendant(
    of: key('text-category-body-$index'),
    matching: find.byType(TextField),
  );

  testWidgets(
    'text category header collapses and edits one pair without changing generation',
    (t) async {
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(textCategories: true));
      const original =
          '<artist>\nartist:monyami, 0.8::artist:nada namie::\n<artist>\n\n<style>, sky, <3>, <style>, <x>, <x>, tail';
      gen.setPrompts(positive: original);
      await mount(t);
      expect(body(0), findsOneWidget);
      expect(key('text-category-divider-4'), findsOneWidget);
      expect(key('text-category-delete-8'), findsOneWidget);
      await tap(t, 'text-category-0');
      expect(body(0), findsNothing);
      expect(gen.state.prompt, original);
      await captureDesktop(t, capture, 'creation-text-categories');
      Future<void> rename(String name, {bool cancel = false}) async {
        await t.tapAt(
          t.getCenter(key('text-category-4')),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await t.pumpAndSettle();
        await t.enterText(key('text-category-rename-4'), name);
        if (cancel) {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await t.testTextInput.receiveAction(TextInputAction.done);
        }
        await t.pumpAndSettle();
      }

      await rename('3');
      expect(gen.state.prompt, original);
      await rename('color', cancel: true);
      expect(gen.state.prompt, original);
      await rename('光线');
      expect(gen.state.prompt, original.replaceAll('<style>', '<光线>'));
      expect(body(0), findsNothing);
      await tap(t, 'desktop-prompt-undo');
      expect(gen.state.prompt, original);
      await tap(t, 'text-category-delete-8');
      expect(gen.state.prompt, original.replaceFirst('<x>, <x>, ', ''));
      await tap(t, 'desktop-prompt-undo');
      expect(gen.state.prompt, original);
      await finish(t);
    },
  );
  testWidgets(
    'text category in-place edits preserve spaces, commas, IME and next group',
    (t) async {
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(textCategories: true));
      gen.setPrompts(positive: '<x>,<x>, <x>, tail, <x>');
      await mount(t);
      await tap(t, 'text-category-add-0');
      expect(t.widget<TextField>(body(0)).focusNode!.hasFocus, true);
      await t.enterText(body(0), 'blue ');
      await t.pumpAndSettle();
      expect(t.widget<TextField>(body(0)).controller!.text, 'blue ');
      expect(key('text-category-delete-0'), findsNothing);
      t.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'blue sky, ri',
          selection: TextSelection.collapsed(offset: 12),
          composing: TextRange(start: 10, end: 12),
        ),
      );
      await t.pump();
      expect(
        t.widget<TextField>(body(0)).controller!.value.composing,
        const TextRange(start: 10, end: 12),
      );
      await t.enterText(body(0), 'blue sky, 日, ');
      await t.pumpAndSettle();
      expect(t.widget<TextField>(body(0)).controller!.text, 'blue sky, 日, ');
      expect(gen.state.prompt, contains('blue sky, 日, '));
      expect(gen.state.prompt, endsWith('<x>, <x>, tail, <x>'));
      await tap(t, 'text-category-0');
      await tap(t, 'text-category-add-0');
      expect(t.widget<TextField>(body(0)).focusNode!.hasFocus, true);
      final tail = find.descendant(
        of: key('text-category-tail'),
        matching: find.byType(TextField),
      );
      await t.enterText(tail, 'outside');
      await t.pumpAndSettle();
      expect(gen.state.prompt, endsWith('<x>\n\noutside'));
      await finish(t);
    },
  );
  testWidgets(
    'text category Tab creates an empty group and a shared switch reveals the original',
    (t) async {
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(textCategories: true));
      await mount(t);
      await edit(t, 'desktop-prompt', '<light>');
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(gen.state.prompt, '<light>\n\n<light>');
      expect(t.widget<TextField>(body(0)).focusNode!.hasFocus, isTrue);
      await t.enterText(body(0), 'sunset, <color>, red, <color>');
      await t.pumpAndSettle();
      final expected = gen.state.prompt;
      expect(expected, '<light>\nsunset, <color>, red, <color>\n<light>');
      expect(key('text-category-2'), findsNothing);
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(textCategories: false));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(input('desktop-prompt')).controller!.text,
        expected,
      );
      expect(key('text-category-0'), findsNothing);
      expect(
        ThemeSettings.fromJson(
          container.read(themeSettingsProvider).toJson(),
        ).textCategories,
        false,
      );
      await tap(t, 'desktop-prompt-mode');
      expect(key('chip-category-0'), findsOneWidget);
      await finish(t);
    },
  );
  testWidgets(
    'text category wraps a selection and appends with one separator',
    (t) async {
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(textCategories: true));
      gen.setPrompts(positive: 'sun, sky');
      await mount(t);
      final box = input('desktop-prompt');
      await t.tap(box);
      await t.pumpAndSettle();
      final c = t.widget<TextField>(box).controller!;
      c.selection = const TextSelection(baseOffset: 0, extentOffset: 8);
      await t.pumpAndSettle();
      final editable = t.state<EditableTextState>(
        find.descendant(of: box, matching: find.byType(EditableText)),
      );
      editable.showToolbar();
      await t.pumpAndSettle();
      final toolbar = t.widget<AdaptiveTextSelectionToolbar>(
        find.byType(AdaptiveTextSelectionToolbar),
      );
      toolbar.buttonItems!
          .singleWhere((item) => item.label == '包裹为分类')
          .onPressed!();
      await t.pumpAndSettle();
      await t.enterText(key('text-category-wrap-name'), 'scene');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(gen.state.prompt, '<scene>\nsun, sky\n<scene>');
      await tap(t, 'text-category-add-0');
      await t.enterText(body(0), 'sun, skyrain');
      await t.pumpAndSettle();
      expect(gen.state.prompt, '<scene>\nsun, sky, rain\n<scene>');
      expect(t.widget<TextField>(body(0)).controller!.text, 'sun, sky, rain');
      await finish(t);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
  testWidgets(
    'text category menu creates, folds, copies and restores the entire source',
    (t) async {
      container
          .read(themeSettingsProvider.notifier)
          .patch((s) => s.copyWith(textCategories: true));
      gen.setPrompts(positive: 'clouds');
      await mount(t);
      Future<void> pick(String label) async {
        await tap(t, 'text-category-menu');
        await t.tap(find.text(label).last);
        await t.pumpAndSettle();
      }

      await pick('新建分类');
      await t.enterText(key('text-category-wrap-name'), '<style>');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(gen.state.prompt, 'clouds\n\n<style>\n\n<style>');
      await t.enterText(body(1), 'pastel');
      await t.pumpAndSettle();
      const source = 'clouds\n\n<style>\npastel\n<style>';
      expect(gen.state.prompt, source);
      await pick('全部收起');
      expect(body(1), findsNothing);
      String? copied;
      final platform =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      platform.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => platform.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await pick('复制原文');
      expect(copied, source);
      await pick('全部展开');
      expect(t.widget<TextField>(body(1)).controller!.text, 'pastel');
      expect(gen.state.prompt, source);
      await finish(t);
    },
  );
  test('category formatting only changes paired marker gaps, once', () {
    const source =
        '<action>,\n11111\n<action>, <system>, system name, <system>, '
        '<1>, <1>, 22/7, 22/7, <1>, dhahwdh1, djja1, <1>, <2>, <2>';
    const formatted =
        '<action>,\n11111\n<action>,\n\n<system>,\nsystem name,\n<system>,'
        '\n\n<1>,\n\n<1>,\n22/7, 22/7,\n<1>,\ndhahwdh1, djja1,\n<1>,\n\n<2>,\n\n<2>';
    expect(formatChipCategoryText(source, {}), formatted);
    expect(formatChipCategoryText(formatted, {}), formatted);
    expect(
      formatChipCategoryText('<a> x <a>, <a> <a>', {}),
      '<a>\nx\n<a>,\n\n<a>\n\n<a>',
    );
    const unchanged =
        'before, <a>, <b>, ~<b>~, -2::<c>, y, <c>::, <#block>, after';
    expect(
      formatChipCategoryText(unchanged, {'block': '<x>, y, <x>'}),
      unchanged,
    );
    const custom = '<style>\n-2::chibi, doll::\n<style>\n\n\n<x>\n\n\n<x>';
    expect(formatChipCategoryText(custom, {}), custom);
  });

  testWidgets(
    'category empty pairs accept repeated input before the correct closing marker',
    (tester) async {
      gen.setPrompts(positive: '<1>, <1>, <1>, <1>, tail');
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      expect(find.text('0 项'), findsNWidgets(2));
      expect(key('chip-category-divider-2'), findsOneWidget);
      await tap(tester, 'chip-category-empty-2');
      final box = find.descendant(
        of: find.byType(ChipFlowView),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(box).focusNode!.hasFocus, isTrue);
      await tester.enterText(box, 'rain,');
      await tester.pumpAndSettle();
      expect(gen.state.prompt, '<1>, <1>, <1>, rain, <1>, tail');
      expect(tester.widget<TextField>(box).focusNode!.hasFocus, isTrue);
      await tester.enterText(box, '雪');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(gen.state.prompt, '<1>, <1>, <1>, rain, 雪, <1>, tail');
      await tap(tester, 'chip-category-0');
      await tap(tester, 'chip-category-add-0');
      await tester.enterText(box, 'clouds，');
      await tester.pumpAndSettle();
      expect(gen.state.prompt, '<1>, clouds, <1>, <1>, rain, 雪, <1>, tail');
      await tap(tester, 'chip-input-tail');
      await tester.enterText(box, 'outside,');
      await tester.pumpAndSettle();
      expect(
        gen.state.prompt,
        '<1>, clouds, <1>, <1>, rain, 雪, <1>, tail, outside',
      );
      await finish(tester);
    },
  );

  testWidgets(
    'category switch commits group drafts and can undo automatic layout',
    (tester) async {
      gen.setPrompts(
        positive: '<style>, -2::chibi, doll::, <style>, <prompt>, <prompt>',
      );
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      await tap(tester, 'chip-category-add-0');
      final box = find.descendant(
        of: find.byType(ChipFlowView),
        matching: find.byType(TextField),
      );
      await tester.enterText(box, 'blue');
      await tap(tester, 'desktop-prompt-mode');
      expect(
        gen.state.prompt,
        '<style>,\n-2::chibi, doll::, blue,\n<style>,\n\n<prompt>,\n\n<prompt>',
      );
      await tap(tester, 'desktop-prompt-undo');
      expect(
        gen.state.prompt,
        '<style>, -2::chibi, doll::, blue, <style>, <prompt>, <prompt>',
      );
      await finish(tester);
    },
  );

  testWidgets(
    'category right click edits only a visible name, escape cancels, undo restores it',
    (tester) async {
      const original =
          '<artist>, 0.8::artist:nada namie::, <artist>, -2::chibi, doll::, ~night~';
      gen.setPrompts(positive: original);
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      Future<void> edit(String name) async {
        await tester.tapAt(
          tester.getCenter(find.text(name)),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
      }

      String draft() => tester
          .widget<ChipFlowView>(find.byType(ChipFlowView))
          .controller
          .text;
      expect(draft(), original);
      await edit('nada namie');
      final field = key('chip-rename-1');
      expect(
        tester
            .widget<TextField>(field)
            .controller!
            .selection
            .textInside('nada namie'),
        'nada namie',
      );
      await tester.enterText(field, 'new artist');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(draft(), original.replaceFirst('nada namie', 'new artist'));
      await tap(tester, 'desktop-prompt-undo');
      expect(draft(), original);
      await edit('doll');
      await tester.enterText(key('chip-rename-4'), 'discard');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('chip-rename-4'), findsNothing);
      expect(draft(), original);
      await edit('chibi');
      await tester.enterText(key('chip-rename-3'), 'tiny');
      await tester.tapAt(const Offset(450, 500), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(draft(), original.replaceFirst('chibi', 'tiny'));
      await edit('night');
      await tester.enterText(key('chip-rename-5'), 'evening');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(draft(), contains('~evening~'));
      expect(gen.state.prompt, isNot(contains('evening')));
      await finish(tester);
    },
  );

  testWidgets(
    'category created from the tail accepts a batch and an inline rename before switching modes',
    (tester) async {
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final box = find.descendant(
        of: find.byType(ChipFlowView),
        matching: find.byType(TextField),
      );
      await tester.enterText(box, '<prompt>,');
      await tester.pumpAndSettle();
      await tester.enterText(box, '<prompt>');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('0 项'), findsOneWidget);
      await tap(tester, 'chip-category-empty-0');
      const batch = 'fog, 1.5::rain, wind::';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': batch} : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(gen.state.prompt, '<prompt>, $batch, <prompt>');
      await tester.tapAt(
        tester.getCenter(find.text('fog')),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.enterText(key('chip-rename-1'), 'mist');
      await tap(tester, 'desktop-prompt-mode');
      expect(gen.state.prompt, '<prompt>,\nmist, 1.5::rain, wind::,\n<prompt>');
      await finish(tester);
    },
  );

  testWidgets('category inline markers survive a rename or empty submission', (
    tester,
  ) async {
    gen.setPrompts(positive: '<artist> artist:monyami <artist>, tail');
    await mount(tester);
    await tap(tester, 'desktop-prompt-mode');
    for (final replacement in ['   ', 'artist:revised']) {
      await tester.tapAt(
        tester.getCenter(find.text('monyami')),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.enterText(key('chip-rename-0'), replacement);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }
    expect(gen.state.prompt, '<artist> artist:revised <artist>, tail');
    await finish(tester);
  });

  Future<void> renameCategory(
    WidgetTester tester,
    int index,
    String name, {
    bool cancel = false,
  }) async {
    final header = key('chip-category-$index');
    await tester.ensureVisible(header);
    await tester.tapAt(
      tester.getCenter(header),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    final field = key('chip-category-rename-$index');
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await tester.enterText(field, name);
    if (cancel) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    } else {
      await tester.testTextInput.receiveAction(TextInputAction.done);
    }
    await tester.pumpAndSettle();
  }

  testWidgets('category header renames only its two markers in one undo', (
    tester,
  ) async {
    const source = '<style>, 0.8::sky::, <3>, <style>, <style>, rain, <style>';
    gen.setPrompts(positive: source);
    await mount(tester);
    await tap(tester, 'desktop-prompt-mode');
    expect(key('chip-category-delete-0'), findsNothing);
    expect(find.text('<3>'), findsOneWidget);
    expect(find.text('<style>'), findsNWidgets(2));
    await tap(tester, 'chip-category-0');
    expect(find.text('<3>'), findsNothing);
    await renameCategory(tester, 0, '光影-2');
    expect(
      gen.state.prompt,
      '<光影-2>, 0.8::sky::, <3>, <光影-2>, <style>, rain, <style>',
    );
    expect(find.text('sky'), findsNothing);
    expect(find.text('rain'), findsOneWidget);
    await tap(tester, 'desktop-prompt-undo');
    expect(gen.state.prompt, source);
    await renameCategory(tester, 0, 'cancel', cancel: true);
    await renameCategory(tester, 0, '3');
    await renameCategory(tester, 0, '<bad name>');
    expect(gen.state.prompt, source);
    await finish(tester);
  });

  testWidgets(
    'category inline rename and empty-only removal keep neighboring words intact',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(310, 305));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      gen.setPrompts(positive: '<a> sky <a>, <b>, <b>, tail');
      await mount(tester, seed: const Color(0xFFF5A4BB));
      await tap(tester, 'desktop-prompt-mode');
      await captureDesktop(tester, capture, 'manual-chip-empty');
      await renameCategory(tester, 0, '<longer>');
      expect(gen.state.prompt, '<longer> sky <longer>, <b>, <b>, tail');
      await renameCategory(tester, 1, 'longer');
      await tap(tester, 'chip-category-delete-1');
      expect(gen.state.prompt, '<longer> sky <longer>, tail');
      await tap(tester, 'desktop-prompt-undo');
      expect(
        gen.state.prompt,
        '<longer> sky <longer>, <longer>, <longer>, tail',
      );
      await tap(tester, 'chip-category-empty-1');
      final box = find.descendant(
        of: find.byType(ChipFlowView),
        matching: find.byType(TextField),
      );
      await tester.enterText(box, 'cloud');
      await tap(tester, 'chip-category-delete-1');
      expect(
        chipInputBody(tester.widget<TextField>(box).controller!.text),
        'cloud',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(key('chip-category-delete-1'), findsNothing);
      expect(gen.state.prompt, contains('<longer>, cloud, <longer>'));
      await finish(tester);
    },
  );

  testWidgets('category input keeps inner markers as chips even when paired', (
    tester,
  ) async {
    gen.setPrompts(positive: '<loose>, free, <style>, sky, <style>');
    await mount(tester);
    await tap(tester, 'desktop-prompt-mode');
    await tap(tester, 'chip-category-add-2');
    final box = find.descendant(
      of: find.byType(ChipFlowView),
      matching: find.byType(TextField),
    );
    for (final word in ['<3>', '<prompt>', 'night', '<prompt>']) {
      await tester.enterText(box, '$word,');
      await tester.pumpAndSettle();
      expect(key('chip-category-2'), findsOneWidget);
    }
    expect(key('chip-category-5'), findsNothing);
    expect(find.text('<prompt>'), findsNWidgets(2));
    await tap(tester, 'chip-category-2');
    expect(find.text('<prompt>'), findsNothing);
    expect(find.text('free'), findsOneWidget);
    await tap(tester, 'desktop-prompt-mode');
    expect(
      gen.state.prompt,
      '<loose>, free,\n<style>,\nsky, <3>, <prompt>, night, <prompt>,\n<style>',
    );
    await finish(tester);
  });

  testWidgets('category range selection skips hidden words and delimiters', (
    tester,
  ) async {
    const original = 'before, <组>, one\ntwo\nthree\nhidden, <组>, after, tail';
    gen.setPrompts(positive: original);
    await mount(tester);
    await tap(tester, 'desktop-prompt-mode');
    final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
    await tester.tapAt(flow.chipAnchor(5)!.center);
    await tester.pumpAndSettle();
    expect(flow.widget.selection, {5});
    await tap(tester, 'chip-category-1');
    expect(find.text('hidden'), findsNothing);
    expect(flow.widget.selection, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    final mouse = await tester.startGesture(
      flow.chipAnchor(0)!.center,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(flow.chipAnchor(7)!.center);
    await tester.pump();
    await mouse.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(flow.widget.selection, {0, 7});
    expect(gen.state.prompt, original);
    await finish(tester);
  });

  testWidgets(
    'category reorder keeps markers, raw artist names and numeric weights',
    (tester) async {
      const original =
          '<artist>, 0.8::artist:alpha::, artist:beta, <artist>, end';
      gen.setPrompts(positive: original);
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      final drag = await tester.startGesture(
        flow.chipAnchor(1)!.center,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(5, 0));
      await tester.pump();
      final second = flow.chipAnchor(2)!;
      await drag.moveTo(Offset(second.right - 1, second.center.dy));
      await tester.pump();
      expect(find.text('<artist>'), findsOneWidget);
      expect(gen.state.prompt, original);
      await drag.up();
      await tester.pumpAndSettle();
      expect(
        gen.state.prompt,
        '<artist>, artist:beta, 0.8::artist:alpha::, <artist>, end',
      );
      await finish(tester);
    },
  );

  testWidgets('Ctrl-drag adds a chip range without moving tags', (
    tester,
  ) async {
    const original = 'alpha, beta, gamma, delta';
    gen.setPrompts(positive: original);
    await mount(tester);
    await tap(tester, 'desktop-prompt-mode');
    final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
    await tester.tapAt(flow.chipAnchor(0)!.center);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final mouse = await tester.startGesture(
      flow.chipAnchor(3)!.center,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(flow.chipAnchor(2)!.center);
    await tester.pump();
    await mouse.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(flow.widget.selection, {0, 2, 3});
    expect(key('desktop-chip-drag-feedback'), findsNothing);
    expect(gen.state.prompt, original);
    await finish(tester);
  });

  for (final target in ['main', 'character', 'fullscreen']) {
    testWidgets('disjoint prompt drags affect only touched tokens ($target)', (
      tester,
    ) async {
      const prompt = 'alpha, beta, gamma';
      gen.setPrompts(positive: prompt);
      var prefix = 'desktop-prompt';
      if (target == 'character') {
        gen.addCharacter();
        final id = gen.state.characters.single.id;
        gen.updateCharacter(id, positive: prompt);
        prefix = 'desktop-character-$id';
      }
      await mount(tester, promptHeader: target == 'fullscreen');
      Finder inputField = input(prefix);
      if (target == 'fullscreen') {
        await tap(tester, 'prompt-fullscreen-main');
        inputField = key('studio-text-true');
      }
      await tester.ensureVisible(inputField);
      await tester.pumpAndSettle();
      final field = tester.state<EditableTextState>(
        find.descendant(of: inputField, matching: find.byType(EditableText)),
      );
      Future<void> select(int from, int to) async {
        await tester.pump(const Duration(milliseconds: 600));
        final render = field.renderEditable;
        Offset point(int i) => render.localToGlobal(
          render.getLocalRectForCaret(TextPosition(offset: i)).center,
        );
        final mouse = await tester.startGesture(
          point(from),
          kind: PointerDeviceKind.mouse,
        );
        await mouse.moveTo(Offset.lerp(point(from), point(to), .6)!);
        await tester.pump();
        await mouse.moveTo(point(to));
        await tester.pump();
        await mouse.up();
        await tester.pumpAndSettle();
      }

      await select(0, 5);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await select(13, 18);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      final isStudio = target == 'fullscreen';
      if (isStudio && find.text('已选 2 项').evaluate().isEmpty) {
        await tester.tap(find.byTooltip('词条与块检视器'));
        await tester.pumpAndSettle();
      }
      final panel = isStudio
          ? find
                .ancestor(of: key('studio-reset'), matching: find.byType(Card))
                .first
          : find.byType(BatchPanel);
      if (isStudio) {
        expect(find.text('已选 2 项'), findsOneWidget);
      } else {
        expect(tester.widget<BatchPanel>(panel).count, 2);
      }
      await tester.tap(
        find.descendant(of: panel, matching: find.byIcon(Icons.add)),
      );
      await tester.pumpAndSettle();
      final tokens = parseToks(field.widget.controller.text);
      expect(tokens[0].effMult, greaterThan(1));
      expect(tokens[1].effMult, 1);
      expect(tokens[2].effMult, tokens[0].effMult);
      await tester.tap(
        find.descendant(of: panel, matching: find.byIcon(Icons.delete_outline)),
      );
      await tester.pumpAndSettle();
      expect(parseToks(field.widget.controller.text).map((t) => t.name), [
        'beta',
      ]);
      await finish(tester);
    });
  }

  testWidgets(
    'mouse movement previews and drops a tag without waiting, with one undo',
    (tester) async {
      gen.setPrompts(positive: 'alpha, beta, gamma, delta');
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      final drag = await tester.startGesture(
        flow.chipAnchor(0)!.center,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(3, 0));
      await tester.pump();
      expect(key('desktop-chip-drag-feedback'), findsNothing);
      await drag.moveBy(const Offset(2, 0));
      await tester.pump();
      expect(key('desktop-chip-drag-feedback'), findsOneWidget);
      expect(key('desktop-tag-popover'), findsNothing);
      final target = flow.chipAnchor(3)!;
      await drag.moveTo(Offset(target.right - 2, target.center.dy));
      await tester.pump();
      expect(key('desktop-chip-drop-preview-0'), findsOneWidget);
      expect(
        gen.state.prompt,
        'alpha, beta, gamma, delta',
        reason: 'Only mouse-up commits the preview',
      );
      await drag.up();
      await tester.pumpAndSettle();
      expect(parseToks(gen.state.prompt).map((t) => t.name), [
        'beta',
        'gamma',
        'delta',
        'alpha',
      ]);
      expect(key('desktop-chip-drag-feedback'), findsNothing);
      await tap(tester, 'desktop-prompt-undo');
      expect(gen.state.prompt, 'alpha, beta, gamma, delta');
      await finish(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'multi-tag dragging preserves prompt order instead of click order and can cancel',
    (tester) async {
      const original = 'alpha, beta, gamma, delta';
      gen.setPrompts(positive: original);
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      for (final index in [3, 1]) {
        await tester.tapAt(flow.chipAnchor(index)!.center);
        await tester.pumpAndSettle();
      }
      expect(find.text('移动'), findsNothing);
      final drag = await tester.startGesture(
        flow.chipAnchor(1)!.center,
        kind: PointerDeviceKind.mouse,
      );
      final first = flow.chipAnchor(0)!;
      await drag.moveTo(Offset(first.left + 1, first.center.dy));
      await tester.pump();
      expect(key('desktop-chip-drop-preview-1'), findsOneWidget);
      expect(key('desktop-chip-drop-preview-3'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(parseToks(gen.state.prompt).map((t) => t.name), [
        'beta',
        'delta',
        'alpha',
        'gamma',
      ]);
      final reordered = gen.state.prompt;
      final outside = await tester.startGesture(
        flow.chipAnchor(0)!.center,
        kind: PointerDeviceKind.mouse,
      );
      await outside.moveTo(const Offset(700, 400));
      await tester.pump();
      await outside.up();
      await tester.pumpAndSettle();
      expect(gen.state.prompt, reordered);
      final escape = await tester.startGesture(
        flow.chipAnchor(0)!.center,
        kind: PointerDeviceKind.mouse,
      );
      await escape.moveBy(const Offset(5, 0));
      await tester.pump();
      expect(key('desktop-chip-drag-feedback'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await escape.up();
      await tester.pumpAndSettle();
      expect(key('desktop-chip-drag-feedback'), findsNothing);
      expect(gen.state.prompt, reordered);
      await finish(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dragging a complete weight group keeps its encoding and group weight',
    (tester) async {
      gen.setPrompts(positive: '2::alpha, beta::, gamma, delta');
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      for (final i in [1, 0]) {
        await tester.tapAt(flow.chipAnchor(i)!.center);
        await tester.pumpAndSettle();
      }
      final drag = await tester.startGesture(
        flow.chipAnchor(0)!.center,
        kind: PointerDeviceKind.mouse,
      );
      final last = flow.chipAnchor(3)!;
      await drag.moveTo(Offset(last.right - 1, last.center.dy));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      final tokens = parseToks(gen.state.prompt);
      expect(tokens.map((t) => t.name), ['gamma', 'delta', 'alpha', 'beta']);
      expect(tokens.map((t) => t.effMult), [1, 1, 2, 2]);
      expect(gen.state.prompt, contains('2::alpha, beta::'));
      await finish(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dragging one group member out does not transfer its weight to other tags',
    (tester) async {
      const original = '2::alpha, beta::, gamma, delta';
      gen.setPrompts(positive: original);
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      final drag = await tester.startGesture(
        flow.chipAnchor(0)!.center,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(5, 0));
      await tester.pump();
      final last = flow.chipAnchor(3)!;
      await drag.moveTo(Offset(last.right - 1, last.center.dy));
      await tester.pump();
      expect(gen.state.prompt, original);
      await drag.up();
      await tester.pumpAndSettle();
      final tokens = parseToks(gen.state.prompt);
      expect(tokens.map((t) => t.name), ['beta', 'gamma', 'delta', 'alpha']);
      expect(tokens.map((t) => t.effMult), [2, 1, 1, 1]);
      await tap(tester, 'desktop-prompt-undo');
      expect(gen.state.prompt, original);
      await finish(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dragging at the viewport edge scrolls and cancellation leaves the prompt intact',
    (tester) async {
      final original = List.generate(60, (i) => 'mountain $i').join(', ');
      gen.setPrompts(positive: original);
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      final short = await tester.startGesture(
        flow.chipAnchor(0)!.center,
        kind: PointerDeviceKind.mouse,
      );
      await short.moveBy(const Offset(3, 0));
      await tester.pump(const Duration(milliseconds: 250));
      expect(key('desktop-chip-drag-feedback'), findsNothing);
      await short.cancel();
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(
        flow.chipAnchor(0)!.center,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(const Offset(150, 580));
      await tester.pump(const Duration(milliseconds: 240));
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      expect(scroll.pixels, greaterThan(0));
      expect(gen.state.prompt, original);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await drag.up();
      await tester.pumpAndSettle();
      expect(gen.state.prompt, original);
      await finish(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an external prompt replacement cancels a drag without restoring stale tags',
    (tester) async {
      gen.setPrompts(positive: 'alpha, beta, gamma');
      await mount(tester);
      await tap(tester, 'desktop-prompt-mode');
      final flow = tester.state<ChipFlowViewState>(find.byType(ChipFlowView));
      final drag = await tester.startGesture(
        flow.chipAnchor(0)!.center,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(5, 0));
      await tester.pump();
      expect(key('desktop-chip-drag-feedback'), findsOneWidget);
      gen.setPrompts(positive: 'external import');
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(gen.state.prompt, 'external import');
      expect(key('desktop-chip-drag-feedback'), findsNothing);
      await finish(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'settings open from the header, apply inline, and narrow tag tools fit',
    (tester) async {
      gen.setPrompts(positive: '1.2::sunrise::, 0.7::mist::');
      await mount(tester, promptHeader: true);
      expect(find.text('标签编辑器'), findsNothing);
      expect(
        tester.widget<EditorPage>(find.byType(EditorPage)).embedded,
        isTrue,
      );
      final controller = tester
          .widget<TextField>(input('desktop-prompt'))
          .controller!;
      await tester.tap(input('desktop-prompt'));
      controller.selection = const TextSelection.collapsed(offset: 7);
      await tester.pumpAndSettle();
      expect(find.byType(TagPanel), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tap(tester, 'desktop-editor-settings');
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(EditorSettingsSheet), findsOneWidget);
      unawaited(
        container
            .read(editorSettingsProvider.notifier)
            .patch(
              (s) => s.copyWith(showWeightWash: false, showTranslation: true),
            ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pumpAndSettle();
      final field = tester.widget<AnnotatedField>(
        find.descendant(
          of: key('desktop-prompt-text'),
          matching: find.byType(AnnotatedField),
        ),
      );
      expect(field.showWeightWash, isFalse);
      expect(field.showTrans, isTrue);
      expect(
        find.byType(EditorPage),
        findsOneWidget,
        reason: 'Settings must not push a second editor',
      );
      await finish(tester);
    },
  );
}
