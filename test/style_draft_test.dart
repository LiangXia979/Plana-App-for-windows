import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/editor/editor_models.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/inspiration/style_draft.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';

void main() {
  const a = PromptSection(
    id: 'a',
    name: '蓝画师串11',
    artist: true,
    positive: '1.3::artist:sky::, bright',
    negative: 'noise, lowres',
    sources: ['entry'],
  );
  const b = PromptSection(
    id: 'b',
    name: 'B',
    artist: true,
    positive: '<#画风: {artist:sea}, ~hat~#>, bright,',
    negative: 'lowres, ~red~, 0.4::haze::',
  );
  const source = TagEntry(
    id: 'entry',
    name: '原名称',
    category: TagCategory.artist,
    positive: 'original',
  );

  test('自动取词只选启用且确有正向输出的画风格，保持画布顺序', () {
    final styles = activeStyleSections([
      const PromptSection.main(),
      b,
      const PromptSection(id: 'scene', name: '画风', positive: 'city'),
      a.copyWith(enabled: false),
      a.copyWith(positive: ''),
      a.copyWith(positive: '~artist:sky~'),
      a,
    ]);
    expect(styles, [b, a]);
  });

  test('手动勾选可收录整格停用的内容，保留权重和重复正向，负面按出图去重', () {
    final text = styleText([a.copyWith(enabled: false), b]);
    expect(text.positive, '1.3::artist:sky::, bright, {artist:sea}, bright');
    expect(text.negative, 'noise, lowres, 0.4::haze::');
    expect(styleText([]), (positive: '', negative: ''));
  });

  test('明确将主体存为画风时只取主体正向', () {
    final main = const PromptSection.main().copyWith(
      positive: 'artist:sky',
      negative: 'global',
    );
    expect(styleText([main]), (positive: 'artist:sky', negative: ''));
  });

  test('单格的来源与折叠链接指向同一 ID 时可找回改名后的画风', () {
    final linked = PromptSection(
      id: 'linked',
      name: 'edited',
      sources: const ['entry'],
      foldLinks: [PromptFoldLink.forEntry('entry')],
    );
    expect(styleSource([source], [a]), same(source));
    expect(styleSource([source], [linked]), same(source));
    final onlyLink = PromptSection(
      id: 'linked',
      name: 'edited',
      foldLinks: [PromptFoldLink.forEntry('entry')],
    );
    expect(styleSource([source], [onlyLink]), same(source));
    final public = source.copyWith(publicId: '42');
    expect(
      styleSource(
        [public],
        [
          a.copyWith(sources: ['pub_42']),
        ],
      ),
      same(public),
    );
  });

  test('多格、来源冲突、同名或跨类均不会选错原画风', () {
    final conflict = PromptSection(
      id: 'conflict',
      name: 'edited',
      sources: const ['entry'],
      foldLinks: [PromptFoldLink.forEntry('different')],
    );
    expect(styleSource([source], [a, b]), isNull);
    expect(styleSource([source], [conflict]), isNull);
    expect(
      styleSource(
        [source],
        [
          a.copyWith(sources: ['entry', 'other']),
        ],
      ),
      isNull,
    );
    expect(styleSource([source.copyWith(name: b.name)], [b]), isNull);
    const character = TagEntry(
      id: 'entry',
      category: TagCategory.character,
      name: '角色',
    );
    expect(styleSource([character], [a]), isNull);
  });

  test('同词识别忽略折叠符号、禁用词、空白和全角逗号，保留负面及权重差异', () {
    final entry = source.copyWith(
      positive: '<#条目: 1.3::artist:sky::, bright#>, ~hat~',
      negative: 'noise， lowres',
    );
    expect(
      matchingStyle([entry], ' 1.3::artist:sky::，bright, ', 'noise,lowres'),
      same(entry),
    );
    expect(matchingStyle([entry], a.positive, ''), isNull);
    expect(matchingStyle([entry], 'artist:sky, bright', a.negative), isNull);
    const scene = TagEntry(
      id: 'scene',
      name: '场景',
      category: TagCategory.scene,
      positive: 'artist:sky',
    );
    expect(matchingStyle([scene], 'artist:sky', ''), isNull);
  });

  test('变体保留系列编号，从当前变体续号并跳过重名', () {
    expect(nextStyleVariant('蓝画师串11', []), '蓝画师串11 变体1');
    expect(nextStyleVariant('蓝画师串11 变体1', []), '蓝画师串11 变体2');
    expect(nextStyleVariant('蓝画师串11 变体1', ['蓝画师串11 变体2']), '蓝画师串11 变体3');
    expect(nextStyleVariant('蓝画师串12', ['蓝画师串11 变体1']), '蓝画师串12 变体1');
  });
}
