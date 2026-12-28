import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/editor/editor_models.dart';
import 'package:plana_app/features/generate/canvas_models.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_sections.dart';
import 'package:plana_app/features/import/image_prompt_import.dart';
import 'package:plana_app/l10n/l10n.dart';

void main() {
  const section = PromptSection(
    id: 'artist1',
    name: '画师串',
    positive: 'artist:a, artist:b',
    positiveRaw: 'artist:a, artist:b, ~hidden~',
    negative: 'blurry',
    negativeRaw: 'blurry, ~old~',
    enabled: false,
  );
  const before = CanvasPrompts(
    prompt: 'old main',
    promptRaw: 'old main, ~hidden~',
    negativePrompt: 'old negative',
    negativePromptRaw: 'old negative, ~hidden~',
    sections: [PromptSection.main(), section],
  );
  var seq = 0;
  String newId() => 'import${seq++}';

  final l = lookupAppLocalizations(const Locale('zh'));
  const artist =
      '<artist>\n1::artist:one::, 0.8::artist:two::\n</artist>, light';
  const scene = 'light, 1.2::rain, sun::';
  const layout = [
    PromptSection(
      id: 'style',
      name: 'D33',
      artist: true,
      positive: artist,
      negative: 'blur, fog',
    ),
    PromptSection(
      id: 'scene',
      name: '仰脸接雨',
      positive: scene,
      negative: 'fog, text',
    ),
  ];
  final rows = imagePromptRows(
    l,
    layout: layout,
    positive: '$artist, $scene',
    negative: 'blur, fog, fog, text',
  );

  CanvasPrompts apply(
    ImagePromptImportMode mode,
    List<ImagePromptRow> selected, {
    bool fold = true,
  }) => importImageRowsInto(
    before.applyTo(GenerateState.initial()),
    mode,
    selected,
    asBlocks: fold,
    newId: newId,
  );

  test(
    'merge all four cards with paired blocks but keep literal weights, markup and repetitions',
    () {
      final next = apply(ImagePromptImportMode.replaceMain, rows);
      expect(next.sections, before.sections);
      expect(next.prompt, '$artist, $scene');
      expect(next.negativePrompt, 'blur, fog, fog, text');
      expect(outputOf(next.promptRaw), next.prompt);
      expect(outputOf(next.negativePromptRaw), next.negativePrompt);
      expect(parseFolds(next.promptRaw).map((f) => f.name), [
        '正面 · D33',
        '正面 · 仰脸接雨',
      ]);
      expect(parseFolds(next.negativePromptRaw).map((f) => f.name), [
        '负面 · D33',
        '负面 · 仰脸接雨',
      ]);
      expect(next.promptFoldLinks.map((l) => l.paired), [true, true]);
      expect(next.promptFoldLinks.first.positiveBody, artist);
      expect(next.promptFoldLinks.last.negativeBody, 'fog, text');
    },
  );

  test(
    'plain text leaves two empty lines only between selected sections, on both sides',
    () {
      final next = apply(ImagePromptImportMode.replaceMain, rows, fold: false);
      expect(next.prompt, '$artist,\n\n\n$scene');
      expect(next.negativePrompt, 'blur, fog,\n\n\nfog, text');
      expect(next.promptRaw, isEmpty);
      expect(next.negativePromptRaw, isEmpty);
      expect(next.promptFoldLinks, isEmpty);
      expect(
        apply(ImagePromptImportMode.replaceMain, [
          rows.last,
        ], fold: false).prompt,
        scene,
      );
    },
  );

  for (final fold in [false, true]) {
    test('D33 与仰脸接雨先分区再关闭，排版与直接替换主体一致 (fold=$fold)', () {
      final flat = apply(
        ImagePromptImportMode.replaceAll,
        rows,
        fold: fold,
      ).flattenSections();
      final direct = apply(ImagePromptImportMode.replaceMain, rows, fold: fold);
      expect(flat.prompt, direct.prompt);
      expect(flat.negativePrompt, direct.negativePrompt);
      expect(flat.promptRaw, direct.promptRaw);
      expect(flat.negativePromptRaw, direct.negativePromptRaw);
      expect(flat.promptFoldLinks.length, direct.promptFoldLinks.length);
    });
  }

  for (final mode in ImagePromptImportMode.values) {
    test(
      '${mode.name} preserves independently chosen opposite sides without phantom pairs',
      () {
        final next = apply(mode, [
          (source: layout.first, positive: rows.first.positive, negative: null),
          (source: layout.last, positive: null, negative: rows.last.negative),
        ]);
        if (mode == ImagePromptImportMode.replaceMain) {
          expect(next.prompt, artist);
          expect(next.negativePrompt, 'fog, text');
          expect(next.promptFoldLinks, isEmpty);
        } else {
          final sections = next.sections.sublist(next.sections.length - 2);
          expect(sections.first.artist, isTrue);
          expect(sections.first.negative, isEmpty);
          expect(sections.last.positive, isEmpty);
          expect(sections.last.negative, 'fog, text');
          expect(
            parseFolds(sections.first.positiveRaw).single.name,
            '正面 · D33',
          );
          expect(
            parseFolds(sections.last.negativeRaw).single.name,
            '负面 · 仰脸接雨',
          );
          expect(sections.every((s) => s.foldLinks.isEmpty), isTrue);
        }
      },
    );

    test(
      '${mode.name} negative-only layout retains unselected main positive draft',
      () {
        final negative = imagePromptRows(
          l,
          layout: layout,
          negative: 'blur, fog, fog, text',
        );
        final next = apply(mode, negative);
        expect(next.prompt, before.prompt);
        expect(next.promptRaw, before.promptRaw);
        if (mode == ImagePromptImportMode.replaceMain) {
          expect(next.negativePrompt, 'blur, fog, fog, text');
        } else {
          expect(next.sections.last.negative, 'fog, text');
          expect(next.sections.last.positive, isEmpty);
        }
      },
    );
  }

  test(
    'positive sections alone keep the previous main negative visible and respect its switch',
    () {
      for (final enabled in [true, false]) {
        final start = before.copyWith(
          sections: [
            PromptSection.main(enabled: enabled),
            section,
          ],
        );
        final next = importImageRowsInto(
          start.applyTo(GenerateState.initial()),
          ImagePromptImportMode.replaceAll,
          [
            (
              source: layout.first,
              positive: rows.first.positive,
              negative: null,
            ),
          ],
          asBlocks: true,
          newId: newId,
        );
        expect(next.sections.first.isMain, isTrue);
        expect(next.sections.first.enabled, enabled);
        expect(next.negativePromptRaw, before.negativePromptRaw);
        final sent = composeSections(next.applyTo(GenerateState.initial()));
        expect(sent.negativePrompt, enabled ? before.negativePrompt : '');
      }
    },
  );

  test('single tags with outer whitespace still form editable blocks', () {
    final single = imagePromptRows(l, positive: '  sky ', negative: ' fog\n');
    final result = apply(ImagePromptImportMode.replaceMain, single);
    expect(result.prompt, 'sky');
    expect(result.negativePrompt, 'fog');
    expect(parseFolds(result.promptRaw).single.name, '正向提示词');
    expect(parseFolds(result.negativePromptRaw).single.name, '负向提示词');
    expect(result.promptFoldLinks.single.paired, isTrue);
  });

  test('legacy deduplicated metadata can restore the full original rows', () {
    final legacy = imagePromptRows(
      l,
      layout: layout,
      negative: 'blur, fog, text',
    );
    final result = apply(ImagePromptImportMode.replaceMain, legacy);
    expect(result.negativePrompt, 'blur, fog, fog, text');
    expect(parseFolds(result.negativePromptRaw), hasLength(2));
  });

  group('legacy negative-only main row', () {
    const style = 'blur, 2::lines, dots, text::, blur, 1::light::';
    const residue = '2::lines, text::';
    const stale = '$style, $residue, $residue, $style';
    List<ImagePromptRow> read(
      String main, {
      String title = '主体',
      String prompt = '',
      bool artist = true,
      String? wire,
    }) => imagePromptRows(
      l,
      layout: [
        PromptSection(
          id: kMainSectionId,
          name: title,
          positive: prompt,
          negative: main,
        ),
        PromptSection(
          id: 'style',
          name: 'D33',
          artist: artist,
          positive: layout.first.positive,
          negative: style,
        ),
        layout.last,
      ],
      positive: [
        if (prompt.isNotEmpty) prompt,
        layout.first.positive,
        scene,
      ].join(', '),
      negative: wire ?? '$main, $style, fog, text',
    );

    test(
      'a full replay keeps the paired style and scene, including all weights',
      () {
        for (final main in [style, '$style， $style', stale]) {
          final cards = read(main);
          expect(cards.map((r) => r.negative?.title), [
            '负面 · D33',
            '负面 · 仰脸接雨',
          ]);
          expect(cards.map((r) => r.positive?.title), [
            '正面 · D33',
            '正面 · 仰脸接雨',
          ]);
          for (final mode in ImagePromptImportMode.values) {
            for (final folded in [true, false]) {
              final result = apply(mode, cards, fold: folded);
              if (mode == ImagePromptImportMode.replaceMain) {
                expect(
                  result.negativePrompt,
                  folded ? '$style, fog, text' : '$style,\n\n\nfog, text',
                );
                expect(result.promptFoldLinks, hasLength(folded ? 2 : 0));
              } else {
                final imported = result.sections.skip(
                  mode == ImagePromptImportMode.addSection
                      ? before.sections.length
                      : 0,
                );
                expect(imported.map((s) => s.negative), [style, 'fog, text']);
                expect(imported.first.foldLinks, hasLength(folded ? 1 : 0));
              }
            }
          }
        }
      },
    );

    test(
      'retain distinct, renamed, positive or non-artist rows and mismatched text',
      () {
        for (final main in [
          'blur',
          '$style, unique',
          '$style, $residue, extra, $style',
          '$style, 3::lines, text::, $style',
          'blur, blur, 2::lines, dots, text::, 1::light::',
        ]) {
          expect(read(main).first.negative?.text, main);
        }
        expect(read(style, title: '我的词').first.negative?.title, '负面 · 我的词');
        expect(
          read(style, prompt: 'portrait').first.negative?.title,
          '负面 · 主体',
        );
        expect(read(style, artist: false).first.negative?.title, '负面 · 主体');
        final changed = read(stale, wire: 'edited');
        expect(changed.first.negative, (
          title: l.negativePrompt,
          text: 'edited',
        ));
        expect(changed.where((r) => r.negative != null), hasLength(1));
      },
    );
  });

  test('mismatched layout falls back only on the affected side', () {
    final partial = imagePromptRows(
      l,
      layout: layout,
      positive: 'new, tags',
      negative: 'blur, fog, fog, text',
    );
    expect(partial.first.positive?.title, l.positivePrompt);
    expect(partial.first.negative, isNull);
    expect(partial.last.negative?.title, '负面 · 仰脸接雨');
    final next = apply(ImagePromptImportMode.replaceAll, partial);
    expect(next.prompt, 'new, tags');
    expect(parseFolds(next.promptRaw).single.name, l.positivePrompt);
    expect(next.negativePrompt, isEmpty);
    expect(
      joinSections(next.sections, next.negativePrompt, positive: false),
      'blur, fog, fog, text',
    );
  });

  test(
    'repeating a main replacement keeps each new pair linked exactly once',
    () {
      final first = apply(ImagePromptImportMode.replaceMain, rows);
      final second = importImageRowsInto(
        first.applyTo(GenerateState.initial()),
        ImagePromptImportMode.replaceMain,
        rows,
        asBlocks: true,
        newId: newId,
      );
      expect(second.promptFoldLinks, hasLength(2));
      expect(
        second.promptFoldLinks.first.id,
        isNot(first.promptFoldLinks.first.id),
      );
    },
  );

  test('repeated section names do not alias even with the same body', () {
    final next = apply(ImagePromptImportMode.replaceMain, [
      rows.last,
      rows.last,
    ]);
    expect(next.prompt, '$scene, $scene');
    expect(parseFolds(next.promptRaw).map((f) => f.name), [
      '正面 · 仰脸接雨',
      '正面 · 仰脸接雨 2',
    ]);
    expect(next.promptFoldLinks, hasLength(2));
  });

  test('section drafts and links survive creating a generation snapshot', () {
    for (final mode in [
      ImagePromptImportMode.replaceAll,
      ImagePromptImportMode.addSection,
    ]) {
      final next = apply(mode, rows);
      final snap = composeSections(next.applyTo(GenerateState.initial()));
      expect(snap.prompt, endsWith('$artist, $scene'));
      expect(snap.negativePrompt, endsWith('blur, fog, fog, text'));
      expect(outputOf(snap.promptRaw), snap.prompt);
      expect(outputOf(snap.negativePromptRaw), snap.negativePrompt);
      expect(snap.promptFoldLinks, hasLength(2));
      final plain = apply(mode, rows, fold: false);
      expect(plain.sections.last.negativeRaw, isEmpty);
      expect(plain.sections.last.positiveRaw, isEmpty);
    }
  });

  test(
    'replace main preserves every section including duplicate tags and drafts',
    () {
      final next = importImagePromptsInto(
        before,
        ImagePromptImportMode.replaceMain,
        positive: 'artist:a, artist:b, new main',
        newId: newId,
      );
      expect(next.prompt, 'artist:a, artist:b, new main');
      expect(next.promptRaw, isEmpty);
      expect(next.negativePrompt, before.negativePrompt);
      expect(next.negativePromptRaw, before.negativePromptRaw);
      expect(next.sections, before.sections);
      expect(next.sections.last, same(section));
    },
  );

  test(
    'replace all removes entire section list but only writes selected main sides',
    () {
      final next = importImagePromptsInto(
        before,
        ImagePromptImportMode.replaceAll,
        negative: 'new negative',
        newId: newId,
      );
      expect(next.sections, isEmpty);
      expect(next.prompt, before.prompt);
      expect(next.promptRaw, before.promptRaw);
      expect(next.negativePrompt, 'new negative');
      expect(next.negativePromptRaw, isEmpty);
    },
  );

  test(
    'add section retains repeated complete positive and negative strings with new numbers',
    () {
      var next = before;
      for (var n = 1; n <= 2; n++) {
        next = importImagePromptsInto(
          next,
          ImagePromptImportMode.addSection,
          positive: 'artist:a, artist:b',
          negative: 'blurry',
          newId: newId,
        );
        expect(next.sections.last.name, '图片导入$n');
        expect(next.sections.last.positive, 'artist:a, artist:b');
        expect(next.sections.last.negative, 'blurry');
      }
      expect(next.prompt, before.prompt);
      expect(next.promptRaw, before.promptRaw);
      expect(next.negativePromptRaw, before.negativePromptRaw);
      expect(next.sections[1], same(section));
      expect(next.sections.map((s) => s.id).toSet(), hasLength(4));
      expect(
        joinSections(next.sections, next.prompt, positive: true),
        'old main, artist:a, artist:b, artist:a, artist:b',
      );
    },
  );

  test(
    'numbering follows largest existing image import number, not section count',
    () {
      final current = before.copyWith(
        sections: [
          ...before.sections,
          const PromptSection(id: 'n4', name: '图片导入4'),
          const PromptSection(id: 'n1', name: '图片导入1'),
        ],
      );
      final next = importImagePromptsInto(
        current,
        ImagePromptImportMode.addSection,
        positive: 'new',
        newId: newId,
      );
      expect(next.sections.last.name, '图片导入5');
    },
  );

  test(
    'unselected prompts and empty additional content never clear or create sections',
    () {
      for (final mode in ImagePromptImportMode.values) {
        expect(
          importImagePromptsInto(before, mode, newId: newId),
          same(before),
        );
      }
      expect(
        importImagePromptsInto(
          before,
          ImagePromptImportMode.addSection,
          positive: '',
          negative: ' ',
          newId: newId,
        ),
        same(before),
      );
    },
  );

  test(
    'first additional import creates main row and preserves negative-only imports',
    () {
      const current = CanvasPrompts(prompt: 'keep main');
      final next = importImagePromptsInto(
        current,
        ImagePromptImportMode.addSection,
        negative: 'new negative',
        newId: newId,
      );
      expect(next.sections.first.isMain, isTrue);
      expect(next.sections.last.name, '图片导入1');
      expect(next.sections.last.positive, isEmpty);
      expect(next.sections.last.negative, 'new negative');
      expect(next.prompt, 'keep main');
    },
  );
}
