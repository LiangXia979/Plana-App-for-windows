import 'dart:convert';
import 'dart:typed_data';

import '../../core/util/png_meta.dart' show withPngITxt;
import '../../core/util/prompt_tokens.dart' show cleanPromptToken;
import '../../core/util/webp_to_png.dart' show isWebp, withWebpText;
import 'models.dart';
import 'prompt_sections.dart' show joinSections, repeatsArtistNegative;

/// 主提示词分区随图保存:PNG 里另加一个 iTXt 块(WebP 是本 app 的自定义块,
/// 还原成 PNG 时变回同名文字块),官方的 Comment 与 alpha 隐写都不动。
/// 只存进了载荷的那几格(见 [GenerateState.composedSections])。
const kSectionLayoutKey = 'plana:sections';

/// 把 [rows] 写进图片(PNG / WebP);没有分区、别的格式或写失败原样返回。
Uint8List withSectionLayout(Uint8List image, List<PromptSection> rows) {
  if (rows.isEmpty) return image;
  try {
    final text = encodeSectionLayout(rows);
    return isWebp(image)
        ? withWebpText(image, kSectionLayoutKey, text)
        : withPngITxt(image, kSectionLayoutKey, text);
  } catch (_) {
    return image;
  }
}

String encodeSectionLayout(List<PromptSection> rows) => jsonEncode({
  // v2 的快照已在生成时处理隐藏主体，导回时保留用户显式填写的相同负面。
  'v': 2,
  'rows': [
    for (final r in rows)
      {
        'name': r.name,
        if (r.isMain) 'main': true,
        if (r.artist) 'artist': true,
        'p': r.positive,
        'n': r.negative,
      },
  ],
});

typedef SectionLayout = ({List<PromptSection> rows, bool legacy});

List<PromptSection>? decodeSectionLayout(String? text) =>
    readSectionLayout(text)?.rows;

/// 读回的那几格(主体的词写在主体行里);格式不对返回 null。
SectionLayout? readSectionLayout(String? text) {
  if (text == null || text.isEmpty) return null;
  try {
    final j = jsonDecode(text);
    if (j is! Map || j['rows'] is! List) return null;
    final out = <PromptSection>[];
    var i = 0;
    for (final r in j['rows'] as List) {
      if (r is! Map) return null;
      final main = r['main'] == true;
      out.add(
        PromptSection(
          id: main ? kMainSectionId : 'img${i++}',
          name: (r['name'] ?? '').toString(),
          positive: (r['p'] ?? '').toString(),
          negative: (r['n'] ?? '').toString(),
          artist: r['artist'] == true,
        ),
      );
    }
    if (out.where((x) => x.isMain).length > 1) return null;
    return out.isEmpty ? null : (rows: out, legacy: (j['v'] ?? 1) == 1);
  } catch (_) {
    return null;
  }
}

/// v1 可能自动补入一个只有画风负面的默认主体。校验原串后再忽略这行，
/// v2 中相同的负面来自显式编辑，必须保留。
bool hasLegacyArtistDuplicate(List<PromptSection> rows) {
  final first = rows.firstOrNull;
  return first != null &&
      first.isMain &&
      first.name == const PromptSection.main().name &&
      first.positive.trim().isEmpty &&
      repeatsArtistNegative(rows, first.negative);
}

/// [rows] 拼出来是不是 [text](逗号两边的空白不计),兼容旧版去重拼出的图。
bool sectionLayoutMatches(
  List<PromptSection> rows,
  String text, {
  required bool positive,
}) {
  final main = rows.where((x) => x.isMain).firstOrNull;
  final sections = [
    for (final r in rows) r.isMain ? PromptSection.main(name: r.name) : r,
  ];
  final mainText = main == null
      ? ''
      : (positive ? main.positive : main.negative);
  final want = _norm(text);
  if (_norm(joinSections(sections, mainText, positive: positive)) == want) {
    return true;
  }
  return _norm(_joinLegacyDedup(rows, positive: positive)) == want;
}

final _legacySyntax = RegExp(r'[{}\[\]:~<>#|\n]');
final _edgeComma = RegExp(r'^[,，\s]+|[,，\s]+$');

String _trimEdges(String s) => s.trim().replaceAll(_edgeComma, '');

String _joinLegacyDedup(List<PromptSection> rows, {required bool positive}) {
  final seen = <String>{};
  final parts = <String>[];
  for (final r in rows) {
    if (!((r.isMain && !positive) || r.enabled)) continue;
    final text = _trimEdges(positive ? r.positive : r.negative);
    if (text.isEmpty) continue;
    final own = <String>{};
    final kept = <String>[];
    for (final piece in text.split(RegExp(r'[,，]'))) {
      final key = _legacySyntax.hasMatch(piece) ? '' : cleanPromptToken(piece);
      if (key.isNotEmpty) {
        if (seen.contains(key)) continue;
        own.add(key);
      }
      kept.add(piece);
    }
    seen.addAll(own);
    final cleaned = _trimEdges(kept.join(','));
    if (cleaned.isNotEmpty) parts.add(cleaned);
  }
  return parts.join(', ');
}

String _norm(String s) => s
    .split(RegExp(r'[,，]'))
    .map((p) => p.trim())
    .where((p) => p.isNotEmpty)
    .join(',');
