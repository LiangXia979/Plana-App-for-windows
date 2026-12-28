import '../../l10n/l10n.dart';
import '../editor/editor_models.dart'
    show
        PromptFoldLink,
        kFoldClose,
        kPlainSectionSeparator,
        outputOf,
        parseFolds,
        sanitizeFoldName;
import '../generate/canvas_models.dart';
import '../generate/display_names.dart' show promptSectionName;
import '../generate/models.dart';
import '../generate/prompt_sections.dart'
    show importSectionsInto, retainedPromptLinks, withMainRow;
import '../generate/section_layout.dart'
    show sectionLayoutMatches, hasLegacyArtistDuplicate;

/// 图片元数据和反推结果共用；与助手的去重导入独立。
enum ImagePromptImportMode {
  replaceAll,
  addSection,
  replaceMain;

  String label(AppLocalizations l) => switch (this) {
    replaceAll => l.imageImportReplaceAll,
    addSection => l.importAppend,
    replaceMain => l.importReplaceMain,
  };

  String description(AppLocalizations l) => switch (this) {
    replaceAll => l.imageImportReplaceAllHint,
    addSection => l.imageImportAddSectionHint,
    replaceMain => l.imageImportReplaceMainHint,
  };
}

/// 分区有两张可独立勾选的卡片。预览标题也用作编辑器块名。
typedef ImagePromptPart = ({String title, String text});
typedef ImagePromptRow = ({
  PromptSection? source,
  ImagePromptPart? positive,
  ImagePromptPart? negative,
});

/// 两侧单独校验。不符的一侧回退到主体整串。
/// null 表示图里没有该侧，空串表示剥离预设后这一侧为空。
List<ImagePromptRow> imagePromptRows(
  AppLocalizations l, {
  List<PromptSection>? layout,
  bool legacyLayout = true,
  String? positive,
  String? negative,
}) {
  bool matches(String? text, bool pos) =>
      layout != null &&
      text != null &&
      text.trim().isNotEmpty &&
      sectionLayoutMatches(layout, text, positive: pos);
  final pos = matches(positive, true);
  final neg = matches(negative, false);
  final sources = pos || neg ? layout! : const <PromptSection>[];
  final skipMainNegative =
      legacyLayout && neg && hasLegacyArtistDuplicate(sources);
  final fallback = !pos && positive != null || !neg && negative != null;
  ImagePromptPart? part(PromptSection? s, bool isPositive) {
    if (isPositive ? pos : neg) {
      if (s == null) return null;
      if (!isPositive && s.isMain && skipMainNegative) return null;
      final text = isPositive ? s.positive : s.negative;
      if (text.trim().isEmpty) return null;
      final side = isPositive ? l.positiveShort : l.negativeShort;
      var name = promptSectionName(l, s).trim();
      if (name.isEmpty) {
        name = s.isMain ? l.sectionMain : l.sectionN(sources.indexOf(s) + 1);
      }
      return (title: '$side · $name', text: text);
    }
    final text = isPositive ? positive : negative;
    if (text == null || (s != null && !s.isMain)) return null;
    return (
      title: isPositive ? l.positivePrompt : l.negativePrompt,
      text: text,
    );
  }

  final rows = <ImagePromptRow>[];
  for (final s in <PromptSection?>[
    if (fallback && !sources.any((s) => s.isMain)) null,
    ...sources,
  ]) {
    final p = part(s, true), n = part(s, false);
    if (p != null || n != null) rows.add((source: s, positive: p, negative: n));
  }
  return rows;
}

/// 同一来源的两侧关联编辑。重名只给块名加序号，保留正文中的重复词和权重。
PromptSection imagePromptDraft(
  List<ImagePromptRow> rows, {
  required bool asBlocks,
}) {
  final names = <String>{};
  final links = <PromptFoldLink>[];
  final pos = <String>[], neg = <String>[];
  final posRaw = <String>[], negRaw = <String>[];
  String add(ImagePromptPart? part, List<String> body, List<String> raw) {
    if (part == null || part.text.trim().isEmpty) return '';
    final text = rows.length > 1
        ? part.text.replaceAll(RegExp(r'^[,，\s]+|[,，\s]+$'), '')
        : asBlocks
        ? part.text.trim()
        : part.text;
    if (text.isEmpty) return '';
    body.add(text);
    if (!asBlocks || parseFolds(text).isNotEmpty) {
      raw.add(text);
      return '';
    }
    final base = sanitizeFoldName(part.title);
    var name = base, n = 2;
    while (!names.add(name)) {
      name = '$base ${n++}';
    }
    raw.add('<#$name: $text$kFoldClose');
    return name;
  }

  for (final row in rows) {
    final p = add(row.positive, pos, posRaw);
    final n = add(row.negative, neg, negRaw);
    if (p.isNotEmpty && n.isNotEmpty) {
      links.add(
        PromptFoldLink.placed(
          positiveName: p,
          positiveBody: pos.last.trim(),
          negativeName: n,
          negativeBody: neg.last.trim(),
        ),
      );
    }
  }
  final separator = asBlocks ? ', ' : kPlainSectionSeparator;
  String draft(List<String> raw, String text) {
    if (!asBlocks || text.isEmpty) return '';
    final value = raw.join(separator);
    return value != text && outputOf(value) == text ? value : '';
  }

  final positive = pos.join(separator), negative = neg.join(separator);
  final positiveRaw = draft(posRaw, positive),
      negativeRaw = draft(negRaw, negative);
  final source = rows.length == 1 ? rows.single.source : null;
  return PromptSection(
    id: source?.id ?? kMainSectionId,
    name: source?.name ?? '主体',
    artist: source?.artist ?? false,
    positive: positive,
    negative: negative,
    positiveRaw: positiveRaw,
    negativeRaw: negativeRaw,
    foldLinks: positiveRaw.isEmpty || negativeRaw.isEmpty ? const [] : links,
  );
}

CanvasPrompts importImageRowsInto(
  GenerateState current,
  ImagePromptImportMode mode,
  List<ImagePromptRow> rows, {
  required bool asBlocks,
  required String Function() newId,
}) {
  final hasPos = rows.any((r) => r.positive != null);
  final hasNeg = rows.any((r) => r.negative != null);
  if (mode != ImagePromptImportMode.replaceMain &&
      rows.any((r) => r.source != null)) {
    final sections = [
      for (final row in rows) imagePromptDraft([row], asBlocks: asBlocks),
    ];
    final main = sections.where((s) => s.isMain).firstOrNull;
    return CanvasPrompts.of(
      importSectionsInto(
        current,
        sections,
        replacePositive: hasPos,
        mainNegative: hasNeg ? main?.negative ?? '' : null,
        append: mode == ImagePromptImportMode.addSection,
        newId: newId,
      ),
    );
  }
  final merged = imagePromptDraft(rows, asBlocks: asBlocks);
  return importImagePromptsInto(
    CanvasPrompts.of(current),
    mode,
    positive: hasPos ? merged.positive : null,
    negative: hasNeg ? merged.negative : null,
    positiveRaw: merged.positiveRaw,
    negativeRaw: merged.negativeRaw,
    links: merged.foldLinks,
    newId: newId,
  );
}

/// null 表示未勾选该侧。完整保留图片里的词，不按已有分区去重。
/// 「完全覆盖」明确删除全部分区，但不改未勾选的主体提示词。
CanvasPrompts importImagePromptsInto(
  CanvasPrompts current,
  ImagePromptImportMode mode, {
  String? positive,
  String? negative,
  String positiveRaw = '',
  String negativeRaw = '',
  List<PromptFoldLink> links = const [],
  required String Function() newId,
}) {
  if (positive == null && negative == null) return current;
  if (mode == ImagePromptImportMode.addSection) {
    if ((positive ?? '').trim().isEmpty && (negative ?? '').trim().isEmpty) {
      return current;
    }
    var next = 1;
    final pattern = RegExp(r'^图片导入\s*(\d+)$');
    for (final section in current.sections) {
      final match = pattern.firstMatch(section.name.trim());
      final number = match == null ? null : int.tryParse(match[1]!);
      if (number != null && number >= next) next = number + 1;
    }
    final rows = current.sections.isEmpty
        ? const [PromptSection.main()]
        : withMainRow(current.sections, current.prompt);
    return current.copyWith(
      sections: [
        ...rows,
        PromptSection(
          id: newId(),
          name: '图片导入$next',
          positive: positive ?? '',
          negative: negative ?? '',
          positiveRaw: positiveRaw,
          negativeRaw: negativeRaw,
          foldLinks: links,
        ),
      ],
    );
  }
  return current.copyWith(
    prompt: positive,
    promptRaw: positive == null ? null : positiveRaw,
    negativePrompt: negative,
    negativePromptRaw: negative == null ? null : negativeRaw,
    promptFoldLinks: [
      ...retainedPromptLinks(
        current.promptFoldLinks,
        preservePos: positive == null,
        preserveNeg: negative == null,
      ),
      ...links,
    ],
    sections: mode == ImagePromptImportMode.replaceAll
        ? const []
        : (positive ?? '').trim().isNotEmpty ||
              (negative ?? '').trim().isNotEmpty
        ? [
            for (final section in withMainRow(
              current.sections,
              positive ?? '',
              negative: negative ?? '',
            ))
              if (section.isMain && !section.enabled)
                section.copyWith(enabled: true)
              else
                section,
          ]
        : current.sections,
  );
}
