import '../../../l10n/l10n.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/store/ui_prefs.dart';
import '../../editor/editor_models.dart' show outputOf;
import '../../inspiration/public_tags.dart';
import '../../inspiration/tag_editor_page.dart';
import '../../inspiration/tag_library.dart';
import '../../inspiration/tag_models.dart';
import '../generate_state.dart';
import '../models.dart' show PromptSection;
import 'common.dart';

List<TagCategory> sectionSaveCategories(TagLibraryState library) =>
    library.visibleCategories.where((c) => c != TagCategory.other).toList();

/// 这一格存进灵感库的词:实际出图的那份(停用的不算、折叠展开)。主体只存正向,
/// 卡上负面那行是整张卡的。
({String positive, String negative}) sectionSaveText(
  PromptSection s,
  String mainPrompt,
) => s.isMain
    ? (positive: mainPrompt.trim(), negative: '')
    : (positive: s.positive.trim(), negative: s.negative.trim());

/// 存进灵感库时默认落的分类:画风格是画风;名字就叫「画风」「角色」「场景」
/// 或某个自定义类别名的落那一类;别的不猜。
TagCategory? sectionSaveCategory(PromptSection s, List<TagCategory> cats) {
  if (s.artist) return TagCategory.artist;
  final name = s.name.trim();
  for (final c in cats) {
    if (tagCategoryDef(c).label == name) return c;
  }
  return null;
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

/// 「存到灵感库」上次落的类别记在偏好里的这一格。
const _kLastPage = 'sectionSave';

/// 猜不出分类时落哪一类:上次存到的那类,没有就是第一类。
TagCategory _fallbackCategory(
  ProviderContainer container,
  List<TagCategory> cats,
) {
  final last = container.read(uiPrefsProvider).lastPages[_kLastPage];
  final c = last == null ? null : tagCategoryByWebId(last);
  return c != null && cats.contains(c) ? c : cats.first;
}

String _cleanPiece(String s) =>
    s.trim().replaceAll(RegExp(r'^[,，\s]+|[,，\s]+$'), '');

/// 勾中的一格或多格合并后要存进灵感库的词:按行序拼接,去掉每段头尾多余逗号。
({String positive, String negative}) sectionsSaveText(
  List<PromptSection> sections,
  String mainPrompt,
) {
  if (sections.isEmpty) return (positive: '', negative: '');
  if (sections.length == 1) return sectionSaveText(sections.single, mainPrompt);
  final parts = [for (final s in sections) sectionSaveText(s, mainPrompt)];
  return (
    positive: [
      for (final p in parts) _cleanPiece(p.positive),
    ].where((x) => x.isNotEmpty).join(', '),
    negative: [
      for (final p in parts) _cleanPiece(p.negative),
    ].where((x) => x.isNotEmpty).join(', '),
  );
}

/// 多选栏「存到灵感库」(勾一格或多格):这一格进灵感页的新建页,词、分类、画风编号
/// 都填好,封面、标签在那页补,存不存也由那页定。分类猜不出来时落上次存到的
/// 那类,新建页标题可点换类别。同分类里已有一样的词就不新建,提示是哪一条。
/// 进了新建页(或碰到已有的)返回 true,调用方据此退出多选。
Future<bool> saveSectionToLibrary(
  BuildContext anchor,
  WidgetRef ref,
  PromptSection section,
) async {
  return saveSectionsToLibrary(anchor, ref, [section]);
}

Future<bool> saveSectionsToLibrary(
  BuildContext anchor,
  WidgetRef ref,
  List<PromptSection> sections,
) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final text = sectionsSaveText(
    sections,
    container.read(generateProvider).prompt,
  );
  if (text.positive.isEmpty) return false;
  final lib = await container.read(tagLibraryProvider.future);
  if (!anchor.mounted) return false;
  final cats = sectionSaveCategories(lib);
  if (cats.isEmpty) return false;
  final effective = sections
      .where(
        (row) => row.isMain
            ? container.read(generateProvider).prompt.trim().isNotEmpty
            : row.positive.trim().isNotEmpty || row.negative.trim().isNotEmpty,
      )
      .toList();
  final matches = {for (final row in effective) sectionSaveCategory(row, cats)};
  final cat =
      (matches.length == 1 ? matches.single : null) ??
      _fallbackCategory(container, cats);
  final custom = effective.length == 1
      ? customSectionName(effective.single, cats)
      : null;
  // 调用方随后退出多选,这颗钮就没了:导航先拿在手里
  final nav = Navigator.of(anchor);
  final editorContext = nav.context;
  if (sameLibraryEntry(lib.of(cat), cat, text.positive, text.negative)
      case final e?) {
    hintSnack(
      anchor,
      anchor.l10n.createInspirationExists(e.name),
      actionLabel: anchor.l10n.edit,
      onAction: () => editorContext.mounted
          ? showTagEditor(editorContext, cat: e.category, edit: e)
          : null,
    );
    return true;
  }
  final code = cat == TagCategory.artist
      ? suggestArtistCode(_artistNames(container, lib))
      : null;
  unawaited(
    showTagEditor(
      editorContext,
      cat: cat,
      draft: (
        name: custom ?? code ?? '',
        positive: text.positive,
        negative: text.negative,
        tags: const [],
      ),
      categories: cats,
      lastPageKey: _kLastPage,
    ),
  );
  return true;
}

/// 画风编号要避开的名字:本地和公共库(公共库没拉到就只看本地,同新建页的「编号」)。
Set<String> _artistNames(ProviderContainer container, TagLibraryState lib) => {
  for (final e in lib.of(TagCategory.artist)) e.name,
  for (final e
      in container.read(publicTagsProvider(TagCategory.artist)).value ??
          const <TagEntry>[])
    e.name,
};
