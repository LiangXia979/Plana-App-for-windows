import 'dart:convert';
import 'dart:typed_data';

import '../../core/util/png_meta.dart' show withPngITxt;
import '../../core/util/webp_to_png.dart' show isWebp, withWebpText;
import 'models.dart';
import 'prompt_sections.dart' show joinSections;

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
  'v': 1,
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

/// 读回的那几格(主体的词写在主体行里);格式不对返回 null。
List<PromptSection>? decodeSectionLayout(String? text) {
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
    return out.isEmpty ? null : out;
  } catch (_) {
    return null;
  }
}

/// 不同版本的正负向拼接方式各异,核对时同时认可保留原词和跨格去重两种结果。
bool sectionLayoutMatches(
  List<PromptSection> rows,
  String text, {
  required bool positive,
}) {
  final main = rows.where((x) => x.isMain).firstOrNull;
  final mainText = main == null
      ? ''
      : (positive ? main.positive : main.negative);
  final want = _norm(text);
  bool matches(bool deduplicate) {
    final joined = joinSections(
      rows,
      mainText,
      positive: positive,
      deduplicate: deduplicate,
    );
    return _norm(joined) == want;
  }

  return matches(false) || matches(true);
}

String _norm(String s) => s
    .split(RegExp(r'[,，]'))
    .map((p) => p.trim())
    .where((p) => p.isNotEmpty)
    .join(',');
