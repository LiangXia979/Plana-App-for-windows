import '../../../l10n/l10n.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/desktop.dart';
import '../../../core/store/ui_prefs.dart';
import '../../editor/editor_models.dart' show outputOf;
import '../../inspiration/public_tags.dart';
import '../../inspiration/save_style.dart';
import '../../inspiration/style_draft.dart';
import '../../inspiration/tag_editor_page.dart';
import '../../inspiration/tag_library.dart';
import '../../inspiration/tag_models.dart';
import '../generate_state.dart';
import '../models.dart' show PromptSection;
import 'common.dart';

export '../../inspiration/style_draft.dart'
    show customSectionName, sameLibraryEntry;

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

/// 单格先进入编辑器。桌面画风即使已有同词条目，也能打开它补充样例。
Future<bool> saveSectionToLibrary(
  BuildContext anchor,
  WidgetRef ref,
  PromptSection section,
) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final current = container.read(generateProvider);
  final text = sectionSaveText(section, current.prompt);
  if (text.positive.isEmpty) return false;
  final lib = await container.read(tagLibraryProvider.future);
  if (!anchor.mounted) return false;
  final cats = sectionSaveCategories(lib);
  if (cats.isEmpty) return false;
  final cat =
      sectionSaveCategory(section, cats) ?? _fallbackCategory(container, cats);
  final editorContext = Navigator.of(anchor).context;
  if (cat == TagCategory.artist && container.read(desktopModeProvider)) {
    // 主体在列表里只保留位置。存为画风时也只带它自己的正向和关联来源。
    final style = section.isMain
        ? section.copyWith(
            positive: text.positive,
            positiveRaw: current.promptRaw,
            foldLinks: current.promptFoldLinks,
          )
        : section;
    unawaited(
      showSectionStyleEditor(
        anchor,
        sections: [style],
        categories: cats,
        lastPageKey: _kLastPage,
      ),
    );
    return true;
  }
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
        name: customSectionName(section, cats) ?? code ?? '',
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

/// 桌面端只在明确选中多个画风时提供合并。取消保留勾选，其他情况仍逐格保存。
Future<bool> saveSectionsToLibrary(
  WidgetRef ref,
  List<PromptSection> sections,
) async {
  final context = ref.context;
  if (sections.length == 1) {
    return saveSectionToLibrary(context, ref, sections.single);
  }
  // 保存属于应用中的库;切走提示词页后仍应完成其余分区。
  final container = ProviderScope.containerOf(context, listen: false);
  final prompt = container.read(generateProvider).prompt;
  final notifier = container.read(tagLibraryProvider.notifier);
  var lib = await container.read(tagLibraryProvider.future);
  final cats = sectionSaveCategories(lib);
  if (cats.isEmpty) return false;
  if (container.read(desktopModeProvider) &&
      sections.every(
        (s) => !s.isMain && sectionSaveCategory(s, cats) == TagCategory.artist,
      )) {
    if (!context.mounted) return false;
    final combine = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.saveToInspiration),
        content: Text(
          sections.map((s) => s.name).join(' + '),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.saveStylesSeparately),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.saveAsMixedStyle),
          ),
        ],
      ),
    );
    if (combine == null || !context.mounted) return false;
    if (combine) {
      unawaited(
        showSectionStyleEditor(
          context,
          sections: sections,
          categories: cats,
          lastPageKey: _kLastPage,
        ),
      );
      return true;
    }
  }
  final fallback = _fallbackCategory(container, cats);
  final occupied = _artistNames(container, lib);
  var saved = 0, skipped = 0;
  final now = DateTime.now().millisecondsSinceEpoch;
  for (final s in sections) {
    final text = sectionSaveText(s, prompt);
    if (text.positive.isEmpty) continue;
    final cat = sectionSaveCategory(s, cats) ?? fallback;
    if (sameLibraryEntry(lib.of(cat), cat, text.positive, text.negative) !=
        null) {
      skipped++;
      continue;
    }
    final source =
        cat == TagCategory.artist && container.read(desktopModeProvider)
        ? styleSource(lib.of(cat), [s])
        : null;
    String? name = source == null
        ? customSectionName(s, cats)
        : nextStyleVariant(source.name, occupied);
    if (name == null && cat == TagCategory.artist) {
      name = suggestArtistCode(occupied);
    }
    name ??= _firstTag(text.positive);
    occupied.add(name);
    await notifier.upsert(
      TagEntry(
        id: TagLibrary.newId(cat),
        category: cat,
        name: notifier.uniqueName(cat, name),
        positive: text.positive,
        negative: text.negative,
        tags: source?.tags ?? const [],
        models: source?.models ?? const [],
        recipe: source?.recipe,
        createdAt: now + saved,
      ),
    );
    lib = container.read(tagLibraryProvider).value ?? lib;
    saved++;
  }
  if (context.mounted) {
    hintSnack(
      context,
      saved == 0
          ? context.l10n.inspirationAllExist
          : skipped > 0
          ? context.l10n.inspirationSavedSkipped(saved, skipped)
          : context.l10n.inspirationSaved(saved),
      icon: Icons.check_circle_outline,
    );
  }
  return true;
}

/// 第一个词(去掉权重括号),太长截断,当条目名。
String _firstTag(String positive) {
  final first = outputOf(positive)
      .split(RegExp(r'[,，]'))
      .map((x) => x.trim())
      .firstWhere((x) => x.isNotEmpty, orElse: () => '未命名');
  final clean = first.replaceAll(RegExp(r'^[\[{(]+|[\]})]+$'), '');
  final t = clean.isEmpty ? first : clean;
  return t.length > 16 ? '${t.substring(0, 16)}…' : t;
}
