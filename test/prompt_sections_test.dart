// 主提示词分区:界面层的分类,出图前按行序拼进主提示词。
//
// 容易坏的几处:生成快照里分区没拼进去(发出去少了画风)或拼了两遍;
// 停用的格子照样进了载荷;删到只剩主体时卡片回不到原样;编辑器把分区的词
// 写进了主提示词;读图导入后分区和导进来的整串重复;存档往返丢了分区。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/editor/editor_models.dart';
import 'package:plana_app/features/editor/editor_state.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/gen_modules.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_presets.dart';
import 'package:plana_app/features/generate/prompt_sections.dart';
import 'package:plana_app/features/generate/state_codec.dart';
import 'package:plana_app/features/generate/widgets/prompt_card.dart'
    show previewPieces;
import 'package:plana_app/features/inspiration/tag_models.dart';

class _Presets extends PromptPresetsNotifier {
  @override
  Future<PromptPresetsState> build() async =>
      const PromptPresetsState(presets: kDefaultPromptPresets);
}

const _a12 = TagEntry(
  id: 't1',
  category: TagCategory.artist,
  name: 'A12',
  positive: 'artist:wlop, artist:ask',
  negative: 'lowres, blurry',
);
const _watercolor = TagEntry(
  id: 't2',
  category: TagCategory.artist,
  name: '水彩厚涂',
  positive: 'watercolor (medium), impasto',
);

var _ids = 0;
String _nextId() => 'x${_ids++}';

List<String> _names(List<PromptSection> list) => [for (final s in list) s.name];

void main() {
  late ProviderContainer c;
  late GenerateNotifier gen;
  late AppStores stores;

  setUp(() async {
    stores = AppStores.ephemeral();
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        promptPresetsProvider.overrideWith(_Presets.new),
      ],
    );
    gen = c.read(generateProvider.notifier);
    gen.setPromptPreset('none'); // 拼出来的串里不掺质量词
    await c.read(promptPresetsProvider.future);
  });
  tearDown(() async {
    stores.flushNow();
    await stores.workspace.idle;
    c.dispose();
  });

  GenerateState st() => c.read(generateProvider);

  test('按行序拼:停用和空格子跳过,头尾逗号不重复', () {
    const sections = [
      PromptSection(id: 'a', name: '画风', positive: 'artist:wlop,'),
      PromptSection.main(),
      PromptSection(
        id: 'b',
        name: '场景',
        positive: 'night, rain',
        negative: 'sunny',
      ),
      PromptSection(id: 'c', name: '光影', positive: 'rim light', enabled: false),
      PromptSection(id: 'd', name: '镜头'),
    ];
    expect(
      joinSections(sections, '1girl, solo', positive: true),
      'artist:wlop, 1girl, solo, night, rain',
    );
    expect(joinSections(sections, 'lowres', positive: false), 'lowres, sunny');
    expect(joinSections(const [], 'x', positive: true), 'x');
  });

  test('跨格重复的负面普通词、带记号的词和格内重复原样保留', () {
    const sections = [
      PromptSection.main(),
      PromptSection(
        id: 'a',
        name: '画风',
        negative: 'Lowres, blurry, {lowres}, jpeg artifacts',
      ),
    ];
    expect(
      joinSections(sections, 'lowres, bad anatomy, lowres', positive: false),
      'lowres, bad anatomy, lowres, Lowres, blurry, {lowres}, jpeg artifacts',
    );
  });

  test('生成快照:分区拼进主提示词、不再带分区,主体的折叠草稿一并保住', () {
    final s = GenerateState.initial().copyWith(
      prompt: '1girl, solo',
      promptRaw: '<#人物: 1girl, solo#>',
      negativePrompt: 'bad anatomy',
      sections: withEntrySections(const [], '1girl, solo', [
        _a12,
      ], newId: _nextId),
    );
    final snap = stripHiddenModules(s, const GenModuleSettings());
    expect(snap.sections, isEmpty);
    expect(snap.prompt, '1girl, solo, artist:wlop, artist:ask');
    expect(snap.negativePrompt, 'bad anatomy, lowres, blurry');
    // 主体里原有的折叠还在,导回创作页时还是一个整体
    expect(parseFolds(snap.promptRaw).map((fold) => fold.name), ['人物', 'A12']);
    expect(pickEditorText(snap.promptRaw, snap.prompt), snap.promptRaw);
    // 没分区的快照原样过
    final plain = GenerateState.initial().copyWith(prompt: 'x');
    expect(stripHiddenModules(plain, const GenModuleSettings()).prompt, 'x');
  });

  test(
    'loose and folded library entries send identical weights and preserve muted draft words',
    () async {
      const entry = TagEntry(
        id: 'ext:fixture:summer',
        category: TagCategory.character,
        name: '凉 · 夏装',
        positive: '<#来源: 1.3::cat ears, blue eyes::#>, ~gloves~, blue eyes',
        negative: '0.7::text, logo::, ~watermark~',
      );
      PromptSection imported(bool blocks) => withEntrySections(
        const [],
        '',
        [entry],
        newId: _nextId,
        asBlocks: blocks,
      ).last;
      final folded = imported(true), plain = imported(false);
      expect(
        (plain.positive, plain.negative),
        (folded.positive, folded.negative),
      );
      expect(
        plain.positiveRaw,
        '1.3::cat ears, blue eyes::, ~gloves~, blue eyes',
      );
      expect(plain.negativeRaw, entry.negative);
      expect(plain.foldLinks, isEmpty);
      final encoded = await encodeGenerateState(
        st().copyWith(sections: [const PromptSection.main(), plain]),
        stores.blobs,
      );
      final restored = (await decodeGenerateState(
        encoded.json,
        stores.blobs,
      )).sections.last;
      expect(restored.name, entry.name);
      expect(restored.sources, [entry.id]);
      expect(restored.positiveRaw, plain.positiveRaw);
      expect(restored.negativeRaw, plain.negativeRaw);
      expect(restored.foldLinks, isEmpty);
    },
  );

  test('灵感库条目按名称各自建新分区:重复导入不丢词、不重开旧分区', () {
    const rain = TagEntry(
      id: 's1',
      category: TagCategory.scene,
      name: '雨夜',
      positive: 'night, rain',
      negative: 'sunny',
    );
    var list = withEntrySections(const [], '1girl', [
      _a12,
      rain,
    ], newId: _nextId);
    // 主体留在原位,新格子按加进来的先后往下排
    expect(_names(list), ['主体', 'A12', '雨夜']);
    expect(
      [for (final s in list) s.sources],
      [
        const [],
        ['t1'],
        ['s1'],
      ],
    );
    expect(list[1].artist, isTrue);
    expect(list[1].positive, 'artist:wlop, artist:ask');
    expect(parseFolds(list[1].positiveRaw).single.name, 'A12');
    expect(list[1].foldLinks.single.negativeName, 'A12·排除');
    expect(list.last.negative, 'sunny');
    // 再来一个画风:不往上插,照样接在最后
    list = withEntrySections(list, '1girl', [_watercolor], newId: _nextId);
    expect(_names(list), ['主体', 'A12', '雨夜', '水彩厚涂']);
    // 同名同词也创建新分区;旧分区保持停用。
    list = [
      for (final s in list) s.name == 'A12' ? s.copyWith(enabled: false) : s,
    ];
    list = withEntrySections(list, '1girl', [
      _a12,
      const TagEntry(
        id: 'd',
        category: TagCategory.other,
        name: '重复',
        positive: 'night',
      ),
    ], newId: _nextId);
    expect(_names(list), ['主体', 'A12', '雨夜', '水彩厚涂', 'A12', '重复']);
    expect(list[1].enabled, isFalse);
    expect(list[4].enabled, isTrue);
    expect(list[4].positive, _a12.positive);
    expect(list[4].negative, _a12.negative);
    expect(list[4].id, isNot(list[1].id));
    // 角色也一样接在最后
    list = withEntrySections(list, '1girl', [
      const TagEntry(
        id: 'c1',
        category: TagCategory.character,
        name: '初音',
        positive: 'hatsune miku',
      ),
    ], newId: _nextId);
    expect(_names(list), ['主体', 'A12', '雨夜', '水彩厚涂', 'A12', '重复', '初音']);
    // 与主体完全相同的词也完整放入新分区。
    expect(
      withEntrySections(const [], 'night', [
        const TagEntry(
          id: 'e',
          category: TagCategory.other,
          name: '夜',
          positive: 'night',
        ),
      ], newId: _nextId).last.positive,
      'night',
    );
  });

  test('预览:折叠显示名字,禁用词剔掉,零散词照写', () {
    expect(previewPieces('1girl, ~smile~, <#A12: a, b#>, night'), [
      (text: '1girl', fold: false),
      (text: 'A12', fold: true),
      (text: 'night', fold: false),
    ]);
    expect(previewPieces(''), isEmpty);
  });

  test(
    'overlapping imports preserve weights, disabled drafts and repeats through generation and saving',
    () async {
      const raw = '<#A99: 1.3::shared artist, ask::#>, ~hidden artist~';
      const rawNegative = '<#排除: lowres, bad hands#>, ~extra exclusion~';
      final entry = TagEntry(
        id: 'a99',
        category: TagCategory.artist,
        name: 'A99',
        positive: raw,
        negative: rawNegative,
      );
      gen.setPrompts(positive: 'shared artist, ask', negative: 'lowres');
      gen.addEntrySections([entry, entry]);
      final original = st();
      expect(original.sections, hasLength(3));
      for (final section in original.sections.skip(1)) {
        expect(section.positive, outputOf(raw));
        final posFold = parseFolds(section.positiveRaw).single;
        expect(
          section.positiveRaw
              .substring(posFold.bodyStart, posFold.bodyEnd)
              .trim(),
          stripFolds(raw),
        );
        expect(section.negative, outputOf(rawNegative));
        final negFold = parseFolds(section.negativeRaw).single;
        expect(
          section.negativeRaw
              .substring(negFold.bodyStart, negFold.bodyEnd)
              .trim(),
          stripFolds(rawNegative),
        );
      }
      final sent = composeSections(original);
      expect(
        sent.prompt,
        'shared artist, ask, ${outputOf(raw)}, ${outputOf(raw)}',
      );
      expect(outputOf(sent.promptRaw), sent.prompt);
      expect(sent.promptRaw, contains('~hidden artist~'));
      final back = await decodeGenerateState(
        (await encodeGenerateState(original, stores.blobs)).json,
        stores.blobs,
      );
      expect(back.sections[1].positiveRaw, original.sections[1].positiveRaw);
      expect(back.sections[2].positiveRaw, original.sections[2].positiveRaw);
      expect(back.sections[1].negativeRaw, original.sections[1].negativeRaw);
      final firstId = back.sections[1].id;
      gen.updateSection(firstId, enabled: false);
      expect(
        composeSections(st()).prompt,
        'shared artist, ask, ${outputOf(raw)}',
      );
    },
  );

  test('加一格连主体一起建;删到只剩主体就回到没分区;撤销放回原位', () {
    gen.setPrompts(positive: '1girl');
    gen.addSection();
    expect([for (final s in st().sections) s.name], ['主体', '分区 1']);
    gen.addSection();
    expect(st().sections.last.name, '分区 2');
    final second = st().sections[1].id;
    final r1 = gen.removeSection(second)!;
    expect(r1.index, 1);
    final last = st().sections.last.id;
    final r2 = gen.removeSection(last)!;
    expect(st().sections, isEmpty);
    expect(st().prompt, '1girl');
    // 撤销:最后一格删掉时主体也没了,放回来连主体一起回来
    final restored = restoreSection(const [], r2.section, 1, main: r2.main);
    expect([for (final s in restored) s.id], [kMainSectionId, last]);
  });

  group('主体也能停用、删除', () {
    test('旧画布隐藏的负面不进载荷，重开时保留为停用主体供检查', () async {
      gen.setPrompts(positive: 'portrait', negative: 'lowres, blurry');
      gen.addEntrySections([_a12]);
      gen.removeSection(kMainSectionId);
      final state = st();
      final style = state.sections.single.copyWith(
        negativeRaw: '<#画风负面: lowres, blurry#>',
      );
      const scene = PromptSection(
        id: 'scene',
        name: '雨夜',
        negative: 'blurry, text',
      );
      final canvas = state.copyWith(
        negativePrompt: 'lowres, blurry',
        negativePromptRaw: '<#旧主体: lowres, blurry#>',
        sections: [style, scene],
      );
      final snap = composeSections(canvas);
      expect(snap.negativePrompt, 'lowres, blurry, blurry, text');
      expect(
        joinSections(canvas.sections, canvas.negativePrompt, positive: false),
        snap.negativePrompt,
      );
      expect(snap.negativePromptRaw, '<#画风负面: lowres, blurry#>, blurry, text');
      expect(_names(snap.composedSections), ['A12', '雨夜']);
      expect(canvas.negativePromptRaw, '<#旧主体: lowres, blurry#>');
      expect(st().negativePrompt, isEmpty);
      expect(
        composeSections(
          canvas.copyWith(sections: [style.copyWith(enabled: false), scene]),
        ).negativePrompt,
        'blurry, text',
      );
      final legacy = canvas.copyWith(
        negativePrompt: 'unique',
        negativePromptRaw: '<#old: unique#>',
      );
      final restored = await decodeGenerateState(
        (await encodeGenerateState(legacy, stores.blobs)).json,
        stores.blobs,
      );
      expect(restored.sections.first.isMain, isTrue);
      expect(restored.sections.first.enabled, isFalse);
      expect(restored.negativePromptRaw, '<#old: unique#>');
      expect(
        composeSections(restored).negativePrompt,
        'lowres, blurry, blurry, text',
      );
      expect(
        composeSections(restored).composedSections.any((s) => s.isMain),
        isFalse,
      );
      for (final visible in [
        canvas.copyWith(sections: [const PromptSection.main(), style, scene]),
        canvas.copyWith(prompt: 'portrait'),
      ]) {
        expect(
          composeSections(visible).negativePrompt,
          'lowres, blurry, lowres, blurry, blurry, text',
        );
      }
    });

    test('停用主体保留双侧正文，生成和图片记录都跳过，恢复后重新生效', () {
      gen.setPrompts(
        positive: '1girl',
        negative: 'unique',
        negativeRaw: '<#旧主体: unique#>',
      );
      gen.addEntrySections([_a12]);
      gen.updateSection(kMainSectionId, enabled: false);
      final snap = stripHiddenModules(st(), const GenModuleSettings());
      expect(snap.prompt, 'artist:wlop, artist:ask');
      expect(snap.negativePrompt, 'lowres, blurry');
      expect(snap.negativePromptRaw, isNot(contains('unique')));
      expect(snap.composedSections.any((s) => s.isMain), isFalse);
      expect(st().negativePromptRaw, '<#旧主体: unique#>');
      expect(mainEnabled(st().sections), isFalse);
      gen.updateSection(kMainSectionId, enabled: true);
      expect(composeSections(st()).negativePrompt, 'unique, lowres, blurry');
      gen.updateSection(kMainSectionId, enabled: false);
      // 外头写进了新的主体正向:主体自己打开
      gen.setPrompts(positive: '2girls');
      expect(mainEnabled(st().sections), isTrue);
    });

    test('删主体清空两侧，保留其他分区，重新输入可恢复主体', () {
      gen.setPrompts(
        positive: '1girl',
        negative: 'unique',
        negativeRaw: '<#旧主体: unique#>',
      );
      gen.addEntrySections([_a12]);
      final r = gen.removeSection(kMainSectionId)!;
      expect(r.section.isMain, isTrue);
      expect(st().prompt, isEmpty);
      expect(st().negativePrompt, isEmpty);
      expect(st().negativePromptRaw, isEmpty);
      expect(st().promptFoldLinks, isEmpty);
      expect(_names(st().sections), ['A12']);
      expect(
        stripHiddenModules(st(), const GenModuleSettings()).negativePrompt,
        'lowres, blurry',
      );
      // 读图导入写进了正向:主体那一行补回最上面,也照样进载荷
      gen.setPrompts(positive: '2girls');
      expect(_names(withMainRow(st().sections, st().prompt)), ['主体', 'A12']);
      expect(
        stripHiddenModules(st(), const GenModuleSettings()).prompt,
        '2girls, artist:wlop, artist:ask',
      );
      // 撤销删主体:放回原位
      final back = restoreSection(
        const [PromptSection(id: 'a', name: '画风')],
        r.section,
        r.index,
        main: r.main,
      );
      expect([for (final s in back) s.id], [kMainSectionId, 'a']);
    });

    test('只剩一行停用的主体时留着它,开了才回到没分区', () {
      gen.setPrompts(positive: '1girl');
      gen.addSection();
      gen.updateSection(kMainSectionId, enabled: false);
      gen.removeSection(st().sections.last.id);
      expect(_names(st().sections), ['主体']);
      gen.updateSection(kMainSectionId, enabled: true);
      expect(st().sections, isEmpty);
    });
  });

  test('停用的格子不进载荷,读数口径也不算它', () {
    gen.setPrompts(positive: '1girl');
    gen.addSection();
    final id = st().sections.last.id;
    c
        .read(canvasWorkspaceProvider.notifier)
        .updatePrompts(
          c.read(canvasWorkspaceProvider).activeId,
          (p) => p.copyWith(
            sections: [
              for (final s in p.sections)
                s.id == id ? s.copyWith(positive: 'night') : s,
            ],
          ),
        );
    expect(sectionTexts(st().sections, positive: true), ['night']);
    gen.updateSection(id, enabled: false);
    expect(sectionTexts(st().sections, positive: true), isEmpty);
    expect(stripHiddenModules(st(), const GenModuleSettings()).prompt, '1girl');
  });

  test('读图导入整串替换:导了正向连分区一起清掉;只导负面格子留着;清空连分区一起清掉', () {
    gen.setPrompts(positive: '1girl', negative: 'lowres');
    gen.addEntrySections([_a12]);
    gen.replacePrompts(negative: 'bad anatomy');
    final art = st().sections.firstWhere((s) => s.artist);
    expect(art.positive, isNotEmpty);
    expect(art.negative, isEmpty);
    gen.replacePrompts(positive: 'artist:wlop, 2girls');
    expect(st().sections, isEmpty);
    expect(st().prompt, 'artist:wlop, 2girls');
    expect(st().negativePrompt, 'bad anatomy');
    gen.addEntrySections([_watercolor]);
    gen.clearPositive();
    expect(st().prompt, isEmpty);
    expect(st().sections, isEmpty); // 卡片回到没分区的样子
    expect(st().negativePrompt, 'bad anatomy'); // 主体的负面留着
  });

  test('清空正向时不把已停用的主体负面重新带入生成', () {
    gen.setPrompts(positive: 'portrait', negative: 'unique');
    gen.addEntrySections([_a12]);
    gen.updateSection(kMainSectionId, enabled: false);
    gen.clearPositive();
    expect(st().prompt, isEmpty);
    expect(st().negativePrompt, 'unique');
    expect(st().sections.single.enabled, isFalse);
    expect(composeSections(st()).negativePrompt, isEmpty);
    gen.updateSection(kMainSectionId, enabled: true);
    expect(composeSections(st()).negativePrompt, 'unique');
  });

  test('读图导入新建分区:正负向成一格接在最后,原有的不动、保留重复词', () {
    gen.setPrompts(positive: '1girl', negative: 'lowres');
    gen.addEntrySections([_a12]);
    gen.addPromptSection(
      positive: 'artist:wlop, 2girls, smile',
      negative: 'lowres, bad hands',
    );
    expect(_names(st().sections), ['主体', 'A12', '分区 1']);
    final added = st().sections.last;
    expect(added.positive, 'artist:wlop, 2girls, smile');
    expect(added.negative, 'lowres, bad hands');
    expect(st().prompt, '1girl');
    expect(st().negativePrompt, 'lowres');
    // 没分区时连主体一起建出来
    gen.clearPositive();
    gen.setPrompts(positive: '1girl');
    gen.addPromptSection(positive: 'night');
    expect(_names(st().sections), ['主体', '分区 1']);
    expect(
      stripHiddenModules(st(), const GenModuleSettings()).prompt,
      '1girl, night',
    );
  });

  test('编辑器开着分区只写这一格,主提示词不动', () {
    gen.setPrompts(positive: '1girl');
    gen.addEntrySections([_a12]);
    final art = st().sections.firstWhere((s) => s.artist);
    final editor = c.read(editorProvider.notifier);
    editor.load(
      positive: pickEditorText(art.positiveRaw, art.positive),
      negative: art.negative,
      startPositive: true,
      sectionId: art.id,
    );
    editor.editActive('${c.read(editorProvider).positiveText}, sketch');
    editor.flushWriteBack();
    final after = st().sections.firstWhere((s) => s.artist);
    expect(after.positive, 'artist:wlop, artist:ask, sketch');
    expect(parseFolds(after.positiveRaw).single.name, 'A12');
    expect(st().prompt, '1girl');
  });

  test('灵感库落地:每条按编号／名称建分区;角色也进分区,不进角色卡', () {
    const rain = TagEntry(
      id: 's1',
      category: TagCategory.scene,
      name: '雨夜',
      positive: 'night, rain',
      negative: 'sunny',
    );
    const miku = TagEntry(
      id: 'c1',
      category: TagCategory.character,
      name: '初音',
      positive: 'hatsune miku',
    );
    gen.setPrompts(positive: '1girl');
    gen.addEntrySections([_a12, rain, miku, _watercolor]);
    expect(_names(st().sections), ['主体', 'A12', '雨夜', '初音', '水彩厚涂']);
    expect(
      [for (final s in st().sections) s.positive],
      [
        '',
        'artist:wlop, artist:ask',
        'night, rain',
        'hatsune miku',
        'watercolor (medium), impasto',
      ],
    );
    expect(st().characters, isEmpty);
    expect(st().prompt, '1girl');
    expect(st().sections[2].negative, 'sunny');
    // 法典词条由调用方给名字
    gen.addEntrySections([
      const TagEntry(
        id: 'codex_1',
        category: TagCategory.other,
        name: '雨中回眸',
        positive: 'looking back, umbrella',
      ),
    ], name: '法典');
    expect(st().sections.last.name, '法典');
  });

  test('正向已有、同名格子已有时仍完整导入,主体草稿与旧分区不变', () {
    gen.setPrompts(
      positive: '1girl, artist:wlop, artist:ask',
      negative: 'lowres',
      negativeRaw: 'lowres, ~bad hands~',
    );
    gen.addEntrySections([_a12]);
    expect(st().sections.last.positive, _a12.positive);
    expect(st().sections.last.negative, _a12.negative);
    expect(st().negativePrompt, 'lowres');
    expect(st().negativePromptRaw, 'lowres, ~bad hands~');
    final id = st().sections.firstWhere((s) => s.artist).id;
    gen.updateSection(id, enabled: false);
    gen.addEntrySections([_a12]);
    expect(st().sections.where((s) => s.artist), hasLength(2));
    expect(st().sections[1].enabled, isFalse);
    expect(st().sections[2].enabled, isTrue);
    expect(st().sections[2].negative, _a12.negative);
    expect(st().negativePrompt, 'lowres');
    expect(
      composeSections(st()).prompt,
      '1girl, artist:wlop, artist:ask, artist:wlop, artist:ask',
    );
  });

  group('多选合并', () {
    GenerateState base(List<PromptSection> secs) => GenerateState.initial()
        .copyWith(prompt: '1girl', negativePrompt: 'lowres', sections: secs);
    const a = PromptSection(
      id: 'a',
      name: '画风',
      positive: 'artist:wlop',
      negative: 'blurry',
      sources: ['t1'],
    );
    const b = PromptSection(
      id: 'b',
      name: '画风',
      positive: 'watercolor',
      sources: ['t2'],
    );
    const sc = PromptSection(id: 'c', name: '场景', positive: 'night');

    test('留下最上面那格，按行序合并普通文字并空两行，未选分区照常拼接', () {
      final s = base(const [PromptSection.main(), a, b, sc]);
      final m = mergeSectionsIn(s, {'c', 'b', 'a'})!;
      expect(_names(m.sections), ['主体', '画风']);
      expect(m.sections[1].id, 'a');
      expect(
        m.sections[1].positive,
        'artist:wlop,\n\n\nwatercolor,\n\n\nnight',
      );
      expect(m.sections[1].negative, 'blurry');
      expect(m.sections[1].sources, ['t1', 't2'], reason: '来源跟着词并过来');
      expect(
        composeSections(m).prompt,
        '1girl, artist:wlop,\n\n\nwatercolor,\n\n\nnight',
      );
      // 不挨着的两格:下面那格的词挪上来,接在上面那格后面
      final gap = mergeSectionsIn(s, {'a', 'c'})!;
      expect(_names(gap.sections), ['主体', '画风', '画风']);
      expect(gap.sections[1].positive, 'artist:wlop,\n\n\nnight');
      expect(gap.sections.last, b);
    });

    test('仅合并普通分区时，正面两个块紧凑排列，负面普通文字空两行', () {
      final s = base([
        const PromptSection.main(),
        a.copyWith(positiveRaw: '<#画师: artist:wlop#>'),
        b.copyWith(positiveRaw: '<#技法: watercolor#>', negative: 'fog'),
      ]);
      final merged = mergeSectionsIn(s, {'b', 'a'})!.sections.last;
      expect(merged.positiveRaw, '<#画师: artist:wlop#>, <#技法: watercolor#>');
      expect(merged.positive, 'artist:wlop, watercolor');
      expect(merged.negative, 'blurry,\n\n\nfog');
    });

    test('勾了主体就合进主体,主体上面那格的词排在前;只剩主体回到没分区', () {
      final m = mergeSectionsIn(base(const [a, PromptSection.main(), sc]), {
        'main',
        'a',
        'c',
      })!;
      expect(m.sections, isEmpty);
      expect(m.prompt, 'artist:wlop,\n\n\n1girl,\n\n\nnight');
      expect(m.negativePrompt, 'blurry,\n\n\nlowres');
    });

    test('停用那格的词带着禁用标记进来,原来不出图的合完也不出图', () {
      final off = a.copyWith(enabled: false);
      final s = base([const PromptSection.main(), off, b]);
      final before = composeSections(s).prompt;
      final m = mergeSectionsIn(s, {'a', 'b'})!;
      final merged = m.sections.last;
      expect(merged.id, 'a');
      expect(merged.enabled, isTrue);
      expect(merged.positive, 'watercolor');
      expect(merged.positiveRaw, '~artist:wlop~,\n\n\nwatercolor');
      expect(composeSections(m).prompt, before);
      // 都停用:合完还是停用,不用打禁用标记
      final both = mergeSectionsIn(
        base([const PromptSection.main(), off, b.copyWith(enabled: false)]),
        {'a', 'b'},
      )!;
      expect(both.sections.last.enabled, isFalse);
      expect(both.sections.last.positive, 'artist:wlop,\n\n\nwatercolor');
    });

    test('不到两格不合', () {
      final s = base(const [PromptSection.main(), a]);
      expect(mergeSectionsIn(s, {'a'}), isNull);
      expect(mergeSectionsIn(s, {'a', 'x'}), isNull);
    });
  });

  test('新画布不带分区;复制画布带上整组', () {
    gen.setPrompts(positive: '1girl');
    gen.addEntrySections([_a12]);
    final canvases = c.read(canvasWorkspaceProvider.notifier);
    canvases.create(duplicate: true);
    expect(st().sections.firstWhere((s) => s.artist).positive, isNotEmpty);
    canvases.create();
    expect(st().sections, isEmpty);
    expect(st().prompt, isEmpty);
  });

  test('存档往返保留分区:顺序、名字、开关、草稿、画风标记', () async {
    final blobs = stores.blobs;
    final s = GenerateState.initial().copyWith(
      prompt: '1girl',
      sections:
          [
                ...withEntrySections(const [], '', [_a12], newId: _nextId),
                const PromptSection(
                  id: 'b',
                  name: '场景',
                  positive: 'night',
                  enabled: false,
                ),
              ]
              .map((x) => x.isMain ? const PromptSection.main(name: '人物') : x)
              .toList(),
    );
    final back = await decodeGenerateState(
      (await encodeGenerateState(s, blobs)).json,
      blobs,
    );
    expect(_names(back.sections), ['人物', 'A12', '场景']);
    expect(back.sections[1].artist, isTrue);
    expect(back.sections[1].sources, ['t1']);
    expect(back.sections[1].positive, s.sections[1].positive);
    expect(back.sections.last.enabled, isFalse);
    expect(back.sections.first.isMain, isTrue);
    // 没分区的存档不写这个键
    final plain = await encodeGenerateState(GenerateState.initial(), blobs);
    expect(plain.json.containsKey('sections'), isFalse);
    expect(plain.json.containsKey('usedEntries'), isFalse);
  });

  test('生成快照往返保留来源:各格的条目 id、角色卡的条目 id', () async {
    final blobs = stores.blobs;
    final snap = GenerateState.initial().copyWith(
      prompt: '1girl',
      usedEntries: const ['t1', 't4'],
      characters: const [
        CharacterPrompt(id: 'a', name: '初音', positive: 'miku', source: 'c1'),
        CharacterPrompt(id: 'b', name: '角色 2', positive: 'rin'),
      ],
    );
    final back = await decodeGenerateState(
      (await encodeGenerateState(snap, blobs)).json,
      blobs,
    );
    expect(back.usedEntries, ['t1', 't4']);
    expect([for (final c in back.characters) c.source], ['c1', null]);
  });
}
