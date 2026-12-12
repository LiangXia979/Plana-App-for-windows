import '../../l10n/l10n.dart';
import '../editor/editor_models.dart' show outputOf;
import '../generate/models.dart' show PromptSection;
import '../generate/prompt_sections.dart' show joinSections;
import 'tag_models.dart';

/// 从出图快照或画布自动取画风时，不靠名称猜测，也不带入停用分区。
List<PromptSection> activeStyleSections(List<PromptSection> rows) => [
  for (final row in rows)
    if (row.artist && row.enabled && outputOf(row.positive).isNotEmpty) row,
];

/// 用户明确勾选的分区按原顺序拼接。停用的整格仍可收藏，格内停用的词不存。
({String positive, String negative}) styleText(List<PromptSection> sections) {
  final rows = [
    for (final section in sections)
      PromptSection(
        id: section.id,
        name: section.name,
        positive: outputOf(section.positive),
        negative: outputOf(section.negative),
      ),
  ];
  final main = rows.where((row) => row.isMain).firstOrNull;
  return (
    positive: joinSections(rows, main?.positive ?? '', positive: true),
    negative: joinSections(rows, '', positive: false),
  );
}

/// 只有单格且来源唯一才允许关联原画风，重名或文本相似均不能代替来源 ID。
TagEntry? styleSource(List<TagEntry> entries, List<PromptSection> sections) {
  final row = sections.singleOrNull;
  if (row == null) return null;
  final ids = {
    ...row.sources,
    for (final link in row.foldLinks) ?link.sourceEntryId,
  }..remove('');
  final id = ids.singleOrNull;
  if (id == null) return null;
  return entries
      .where(
        (entry) =>
            entry.category == TagCategory.artist &&
            (entry.id == id ||
                (id.startsWith('pub_') && entry.publicId == id.substring(4))),
      )
      .singleOrNull;
}

TagEntry? matchingStyle(
  List<TagEntry> entries,
  String positive,
  String negative,
) => sameLibraryEntry(entries, TagCategory.artist, positive, negative);

String nextStyleVariant(String name, Iterable<String> occupied) {
  final label = l10nNow.styleVariant;
  final current = name.trim();
  final suffix = RegExp(
    '${RegExp.escape(label)}'
    r'\s*(\d+)$',
  ).firstMatch(current);
  final series = suffix == null
      ? current
      : current.substring(0, suffix.start).trimRight();
  final names = occupied.toSet();
  final prefix = '$series $label${l10nNow.localeName == 'en' ? ' ' : ''}';
  var n = (int.tryParse(suffix?[1] ?? '') ?? 0) + 1;
  while (names.contains('$prefix$n')) {
    n++;
  }
  return '$prefix$n';
}

/// 自己起的分区名,存进灵感库时直接当条目名。主体、「分区 N」、分类名、
/// 法典(含改过的名字)这类默认名不算。
String? customSectionName(PromptSection s, List<TagCategory> cats) {
  final name = s.name.trim();
  if (name.isEmpty ||
      name == '主体' ||
      name == '法典' ||
      name == codexTabLabel() ||
      RegExp(r'^分区 \d+$').hasMatch(name) ||
      kTagCategoryDefs.any((d) => d.label == name) ||
      cats.any((c) => tagCategoryDef(c).label == name)) {
    return null;
  }
  return name;
}

/// 库里同分类已有同样词的那条(逗号两边的空白不算)。
TagEntry? sameLibraryEntry(
  Iterable<TagEntry> entries,
  TagCategory category,
  String positive,
  String negative,
) {
  String norm(String s) => outputOf(s)
      .split(RegExp(r'[,，]'))
      .map((x) => x.trim())
      .where((x) => x.isNotEmpty)
      .join(',');
  final p = norm(positive), n = norm(negative);
  for (final e in entries) {
    if (e.category == category &&
        norm(e.positive) == p &&
        norm(e.negative) == n) {
      return e;
    }
  }
  return null;
}
