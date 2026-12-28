import '../../core/util/prompt_tokens.dart' show cleanPromptToken;
import '../editor/editor_models.dart'
    show
        PromptFoldLink,
        draftOf,
        kPlainSectionSeparator,
        outputOf,
        pickEditorText,
        parseFolds,
        setUnitsDisabled,
        stripFolds,
        topLevelUnits,
        validPromptFoldLinks;
import '../inspiration/tag_models.dart'
    show TagCategory, TagEntry, entryPromptDraft;
import 'models.dart';
import 'prompt_import_binding.dart';

/// 主提示词分区的纯函数:拼接、计数口径、列表整理。状态写入在 GenerateNotifier
/// 与 CanvasWorkspaceNotifier.updatePrompts。

/// 分区头尾的空白与逗号:拼接时去掉,免得出现 `a,, b`。
String _clean(String s) =>
    s.trim().replaceAll(RegExp(r'^[,，\s]+|[,，\s]+$'), '');

/// 旧画布删掉主体后可能仍留着整份画风负面。只比较整段，保留权重、顺序和重复词。
/// 旧版去重还可能在两份完整拷贝之间留下跨逗号权重组的起止片段。
bool repeatsArtistNegative(List<PromptSection> sections, String negative) {
  String key(String text) => text
      .split(RegExp(r'[,，]'))
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .join(',');
  if (negative.trim().isEmpty) return false;
  final whole = '${key(negative)},';
  for (final s in sections) {
    if (s.isMain || !s.enabled || !s.artist || s.positive.trim().isEmpty) {
      continue;
    }
    final body = key(s.negative);
    if (body.isEmpty) continue;
    final copy = '$body,';
    if (whole == copy) return true;
    if (whole.length < 2 * copy.length ||
        !whole.startsWith(copy) ||
        !whole.endsWith(copy)) {
      continue;
    }
    final boundaries = body
        .split(',')
        .where((p) => '::'.allMatches(p).length.isOdd)
        .toList();
    final residue = boundaries.isNotEmpty && boundaries.length.isEven
        ? '${boundaries.join(',')},'
        : '';
    var offset = copy.length;
    final end = whole.length - copy.length;
    while (offset < end) {
      if (whole.startsWith(copy, offset)) {
        offset += copy.length;
      } else if (residue.isNotEmpty && whole.startsWith(residue, offset)) {
        offset += residue.length;
      } else {
        break;
      }
    }
    if (offset == end) return true;
  }
  return false;
}

/// 编辑器计数和生成共用。已删除或停用主体时，两侧都不参与生成。
String mainNegativeForOutput(
  List<PromptSection> sections,
  String positive,
  String negative,
) {
  if (sections.isEmpty) return negative;
  final main = sections.where((s) => s.isMain).firstOrNull;
  return (main?.enabled ?? positive.trim().isNotEmpty) ? negative : '';
}

List<PromptSection> _withMain(List<PromptSection> list) =>
    list.any((x) => x.isMain) ? list : [const PromptSection.main(), ...list];

/// 新写入任一侧时，已删除的主体回到最上面。
List<PromptSection> withMainRow(
  List<PromptSection> list,
  String mainPrompt, {
  String negative = '',
}) =>
    list.isEmpty ||
        list.any((x) => x.isMain) ||
        (mainPrompt.trim().isEmpty && negative.trim().isEmpty)
    ? list
    : [const PromptSection.main(), ...list];

/// 主体的正向进不进载荷。没分区、主体那一行删掉了都算进:那时它要么就是
/// 全部的词,要么是空的。
bool mainEnabled(List<PromptSection> list) => list
    .firstWhere((x) => x.isMain, orElse: () => const PromptSection.main())
    .enabled;

/// 按行序把主体和启用的分区拼成一整串。[main] 是主体那一侧的词(正或负)。
///
/// 正负向都按分区顺序拼接，保留各分区内的原始权重与重复词。
String joinSections(
  List<PromptSection> sections,
  String main, {
  required bool positive,
  String mainPositive = '',
}) {
  if (sections.isEmpty) return main;
  return _joinRows(
    _withMain(sections),
    positive ? main : mainNegativeForOutput(sections, mainPositive, main),
    positive: positive,
  );
}

String _joinRows(
  List<PromptSection> rows,
  String main, {
  required bool positive,
}) => [
  for (final s in rows)
    if (s.enabled)
      _clean(s.isMain ? main : (positive ? s.positive : s.negative)),
].where((p) => p.isNotEmpty).join(', ');

/// 带记号(权重、折叠、禁用、换行)的词不参与去重:拆开比对会拆坏它们。
final _syntax = RegExp(r'[{}\[\]:~<>#|\n]');

/// 去重比对用的键:普通词按 [cleanPromptToken],带记号的按原样(空白归一)。
String _wordKey(String piece) {
  final t = piece.trim();
  if (!_syntax.hasMatch(t)) return 'p:${cleanPromptToken(t)}';
  return 's:${t.replaceAll(RegExp(r'\s+'), ' ').toLowerCase()}';
}

/// 逗号切开,标出哪几段是能整段拿掉的顶层词:不在 `{}` `[]` `::` 组里,
/// 自身记号也收了口。
List<(String, bool)> _topPieces(String text) {
  final out = <(String, bool)>[];
  var depth = 0;
  var inWeight = false;
  var inDisabled = false;
  var foldDepth = 0;
  for (final piece in text.split(RegExp(r'[,，]'))) {
    final top = depth == 0 && !inWeight && !inDisabled && foldDepth == 0;
    var d = 0;
    var tildes = 0;
    for (final c in piece.split('')) {
      if (c == '{' || c == '[') d++;
      if (c == '}' || c == ']') d--;
      if (c == '~') tildes++;
    }
    final weights = '::'.allMatches(piece).length;
    depth += d;
    foldDepth += '<#'.allMatches(piece).length - '#>'.allMatches(piece).length;
    if (weights.isOdd) inWeight = !inWeight;
    if (tildes.isOdd) inDisabled = !inDisabled;
    out.add((
      piece,
      top &&
          d == 0 &&
          foldDepth == 0 &&
          !inDisabled &&
          weights.isEven &&
          tildes.isEven &&
          piece.trim().isNotEmpty,
    ));
  }
  return out;
}

/// 从 [text] 里拿掉启用的格子里已有的顶层词。[main] 是主体那一侧的词,
/// [withMain] 为 false 时主体不算。
String dropSectionWords(
  String text,
  List<PromptSection> sections,
  String main, {
  required bool positive,
  bool withMain = false,
}) {
  if (text.trim().isEmpty) return text;
  final have = <String>{
    for (final s in _withMain(sections))
      if ((withMain || !s.isMain) && s.enabled)
        for (final (p, top) in _topPieces(
          s.isMain ? main : (positive ? s.positive : s.negative),
        ))
          if (top) _wordKey(p),
  };
  if (have.isEmpty) return text;
  return _clean(
    [
      for (final (p, top) in _topPieces(text))
        if (!top || !have.contains(_wordKey(p))) p,
    ].join(','),
  );
}

/// AI 助手的提议写进创作页的方式。存档用枚举名。
enum SectionImport { aiSection, appendMain, main, newSection, clear }

typedef ImportBlockDecorator =
    PromptSection Function(
      PromptSection row,
      String Function(String, bool) retained,
      Set<String> reservedNames,
    );

/// 只保留本次没有覆盖的那一侧。重复导入同一份内容时，旧关联不能认领新块。
List<PromptFoldLink> retainedPromptLinks(
  List<PromptFoldLink> links, {
  required bool preservePos,
  required bool preserveNeg,
}) => [
  for (final link in links)
    if (preservePos && preserveNeg)
      link
    else if (preserveNeg && link.negativeName.isNotEmpty)
      link.copyWith(positiveName: '', positiveBody: '')
    else if (preservePos && link.positiveName.isNotEmpty)
      link.copyWith(negativeName: '', negativeBody: ''),
];

/// Decorate the actual destination before merging it into the canvas. Both
/// generation and import use this projection; only committing an import saves
/// the returned ownership in the conversation.
GenerateState importPromptsInto(
  GenerateState s,
  String positive,
  String negative,
  SectionImport mode, {
  bool preserveSectionWords = false,
  required String Function() newId,
  String sectionName = '',
  String fallbackName = 'AI',
  bool allowEditNegative = true,
  // null 表示来自手动操作或灵感库，不参与 AI 分区的轮换。
  bool? disablePreviousAiSection,
  bool clearNegative = false,
  PromptImportBinding binding = const PromptImportBinding(),
  void Function(PromptImportBinding)? onBinding,
  ImportBlockDecorator? decorate,
}) {
  final dedicated = mode == SectionImport.aiSection;
  final append = mode == SectionImport.appendMain;
  final section = dedicated || mode == SectionImport.newSection;
  final autoSection =
      mode == SectionImport.newSection && disablePreviousAiSection != null;
  final previous = autoSection
      ? s.sections
            .where((r) => r.lastAiSection && !r.isMain && !r.artist)
            .firstOrNull
      : null;
  // 先排除将停用的分区再去重，否则新旧提示词共有的部分会丢失。
  final retiring = disablePreviousAiSection == true ? previous : null;
  final target = dedicated
      ? s.sections
            .where((r) => !r.isMain && r.id == binding.sectionId)
            .firstOrNull
      : null;
  final excluded = target ?? retiring;
  final others = excluded == null
      ? s.sections
      : s.sections.where((r) => r.id != excluded.id).toList();
  final writeNeg =
      allowEditNegative &&
      (negative.trim().isNotEmpty ||
          clearNegative ||
          mode == SectionImport.clear);
  final mainPos = pickEditorText(s.promptRaw, s.prompt);
  final mainNeg = pickEditorText(s.negativePromptRaw, s.negativePrompt);
  final posSlot = append
      ? PromptInsertSlot.locate(
          mainPos,
          binding.positive,
          s.promptFoldLinks,
          negative: false,
        )
      : null;
  final negSlot = append && writeNeg
      ? PromptInsertSlot.locate(
          mainNeg,
          binding.negative,
          s.promptFoldLinks,
          negative: true,
        )
      : null;
  final basePos = posSlot == null ? s.prompt : outputOf(posSlot.remainder);
  final baseNeg = negSlot == null
      ? s.negativePrompt
      : outputOf(negSlot.remainder);
  String retained(String text, bool neg) {
    if (neg && !writeNeg) return '';
    if (mode == SectionImport.clear || preserveSectionWords) return text;
    return dropSectionWords(
      text,
      others,
      neg ? baseNeg : basePos,
      positive: !neg,
      withMain: section || append,
    );
  }

  final pos = retained(positive, false);
  final neg = retained(negative, true);
  if (section && target == null && pos.trim().isEmpty && neg.trim().isEmpty) {
    return s;
  }
  final old =
      target ??
      (append || section
          ? null
          : PromptSection(
              id: kMainSectionId,
              name: '',
              positive: s.prompt,
              negative: s.negativePrompt,
              positiveRaw: s.promptRaw,
              negativeRaw: s.negativePromptRaw,
              foldLinks: s.promptFoldLinks,
            ));
  final oldLinks = old?.foldLinks ?? const <PromptFoldLink>[];
  final preservePos = !dedicated && old?.positive == pos;
  final preserveNeg = !writeNeg || !dedicated && old?.negative == neg;
  var row = PromptSection(
    id: target?.id ?? (section ? newId() : kMainSectionId),
    name: sectionName.isNotEmpty ? sectionName : target?.name ?? fallbackName,
    enabled: target?.enabled ?? true,
    lastAiSection: autoSection,
    artist: target?.artist ?? false,
    sources: target?.sources ?? const [],
    positive: pos,
    negative: writeNeg ? neg : old?.negative ?? '',
    positiveRaw: preservePos ? old!.positiveRaw : '',
    negativeRaw: preserveNeg ? old?.negativeRaw ?? '' : '',
    foldLinks: retainedPromptLinks(
      oldLinks,
      preservePos: preservePos,
      preserveNeg: preserveNeg,
    ),
  );
  if (decorate != null) {
    final reserved = <String>{
      if (posSlot != null)
        for (final f in parseFolds(posSlot.remainder)) f.name,
      if (append)
        for (final f in parseFolds(negSlot?.remainder ?? mainNeg)) f.name,
    };
    row = decorate(row, retained, reserved);
  }
  if (section) {
    if (dedicated) {
      onBinding?.call(
        PromptImportBinding(
          sectionId: row.id,
          positive: binding.positive,
          negative: binding.negative,
        ),
      );
    }
    if (target != null) {
      return s.copyWith(
        sections: [for (final r in s.sections) r.id == target.id ? row : r],
      );
    }
    final rows = s.sections.isEmpty
        ? const [PromptSection.main()]
        : withMainRow(s.sections, s.prompt);
    return s.copyWith(
      sections: [
        for (final r in rows)
          if (r == previous)
            r.copyWith(
              lastAiSection: false,
              enabled: retiring == null && r.enabled,
            )
          else
            r,
        row,
      ],
    );
  }
  if (append) {
    return _appendMainImport(s, row, posSlot!, negSlot, binding, onBinding);
  }
  onBinding?.call(
    PromptImportBinding(
      sectionId: binding.sectionId,
      negative: writeNeg ? null : binding.negative,
    ),
  );
  return s.copyWith(
    prompt: pos,
    promptRaw: row.positiveRaw,
    negativePrompt: row.negative,
    negativePromptRaw: row.negativeRaw,
    promptFoldLinks: row.foldLinks,
    sections: _sectionsAfterMainImport(
      s.sections,
      pos,
      row.negative,
      mode,
      writeNeg,
    ),
  );
}

GenerateState _appendMainImport(
  GenerateState state,
  PromptSection row,
  PromptInsertSlot positiveSlot,
  PromptInsertSlot? negativeSlot,
  PromptImportBinding binding,
  void Function(PromptImportBinding)? onBinding,
) {
  final mainNeg = pickEditorText(state.negativePromptRaw, state.negativePrompt);
  final (rawNeg, nextNeg) =
      negativeSlot?.insert(pickEditorText(row.negativeRaw, row.negative), [
        for (final link in row.foldLinks)
          if (link.negativeName.isNotEmpty) link.id,
      ]) ??
      (mainNeg, binding.negative);
  final posRest = positiveSlot.remainder,
      negRest = negativeSlot?.remainder ?? mainNeg;
  final surviving = validPromptFoldLinks(
    posRest,
    negRest,
    state.promptFoldLinks,
  );
  final survivingIds = surviving.map((link) => link.id).toSet();
  // When one side of a pair was replaced, the untouched side keeps its identity.
  final singles = validPromptFoldLinks(posRest, negRest, [
    for (final link in state.promptFoldLinks)
      if (link.paired && !survivingIds.contains(link.id)) ...[
        link.copyWith(positiveName: '', positiveBody: ''),
        link.copyWith(negativeName: '', negativeBody: ''),
      ],
  ]);
  final placed = [...row.foldLinks];
  if (negativeSlot == null && singles.isNotEmpty) {
    // The canvas negative was omitted. Keep its link ID when the same
    // conversation replaces the other half of this exact named pair.
    final ownedPairs = state.promptFoldLinks.where(
      (l) =>
          l.paired &&
          binding.positive?.linkIds.contains(l.id) == true &&
          binding.negative?.linkIds.contains(l.id) == true,
    );
    for (var i = 0; i < placed.length; i++) {
      final fresh = placed[i];
      if (fresh.paired || fresh.temporaryCategory == null) continue;
      final old = ownedPairs
          .where(
            (l) =>
                l.positiveName == fresh.positiveName &&
                l.temporaryCategory == fresh.temporaryCategory,
          )
          .singleOrNull;
      final kept = singles
          .where((s) => s.id == old?.id && s.negativeName.isNotEmpty)
          .singleOrNull;
      if (kept == null) continue;
      placed[i] = kept.copyWith(
        positiveName: fresh.positiveName,
        positiveBody: fresh.positiveBody,
      );
      singles.remove(kept);
    }
  }
  final (rawPos, nextPos) = positiveSlot.insert(
    pickEditorText(row.positiveRaw, row.positive),
    [
      for (final link in placed)
        if (link.positiveName.isNotEmpty) link.id,
    ],
  );
  onBinding?.call(
    PromptImportBinding(
      sectionId: binding.sectionId,
      positive: nextPos,
      negative: nextNeg,
    ),
  );
  final samePos = rawPos == pickEditorText(state.promptRaw, state.prompt);
  final pos = samePos ? state.prompt : outputOf(rawPos);
  final neg = rawNeg == mainNeg ? state.negativePrompt : outputOf(rawNeg);
  return state.copyWith(
    prompt: pos,
    promptRaw: samePos ? state.promptRaw : draftOf(rawPos, pos),
    negativePrompt: neg,
    negativePromptRaw: rawNeg == mainNeg
        ? state.negativePromptRaw
        : draftOf(rawNeg, neg),
    promptFoldLinks: [...surviving, ...singles, ...placed],
    sections: withMainRow(state.sections, pos, negative: neg),
  );
}

List<PromptSection> _sectionsAfterMainImport(
  List<PromptSection> sections,
  String positive,
  String negative,
  SectionImport mode,
  bool writeNegative,
) {
  final rows = withMainRow(
    sections,
    positive,
    negative: writeNegative ? negative : '',
  );
  if (mode != SectionImport.clear) {
    return [
      for (final row in rows)
        row.isMain && positive.trim().isNotEmpty
            ? row.copyWith(enabled: true)
            : row,
    ];
  }
  // Clearing positives must keep each locked exclusion in its original row.
  bool hasNegative(PromptSection row) =>
      row.negative.isNotEmpty || row.negativeRaw.isNotEmpty;
  if (writeNegative || !rows.any((row) => !row.isMain && hasNegative(row))) {
    return const [];
  }
  return [
    for (final row in rows)
      if (row.isMain)
        row.copyWith(enabled: true)
      else if (hasNegative(row))
        row.copyWith(
          positive: '',
          positiveRaw: '',
          foldLinks: [
            for (final link in row.foldLinks)
              if (link.negativeName.isNotEmpty)
                link.copyWith(positiveName: '', positiveBody: ''),
          ],
        ),
  ];
}

/// Compose raw drafts as well as their paired-fold provenance. Fold names and
/// link IDs are local to an editor, so separate sections may reuse both.
(String, String, List<PromptFoldLink>) _composeDrafts(
  GenerateState state,
  List<PromptSection> rows,
) {
  final parts = [
    for (final section in rows)
      (
        positive: section.enabled
            ? pickEditorText(
                section.isMain ? state.promptRaw : section.positiveRaw,
                section.isMain ? state.prompt : section.positive,
              )
            : '',
        negative: section.enabled
            ? pickEditorText(
                section.isMain ? state.negativePromptRaw : section.negativeRaw,
                section.isMain ? state.negativePrompt : section.negative,
              )
            : '',
        links: section.isMain ? state.promptFoldLinks : section.foldLinks,
      ),
  ];
  return _mergeDraftParts(parts);
}

/// 手动合并和关闭分区时按图片「替换主体」留空两行。命名块本身有边界，
/// 只有两段相接处都是普通文字才留白。正负面分别判断。
String _joinMergedDrafts(List<String> drafts) {
  if (drafts.length < 2) return drafts.join();
  final out = StringBuffer();
  var endsWithFold = false;
  for (final draft in drafts) {
    final folds = parseFolds(draft);
    if (out.isNotEmpty) {
      final compact = endsWithFold || folds.firstOrNull?.start == 0;
      out.write(compact ? ', ' : kPlainSectionSeparator);
    }
    out.write(draft);
    endsWithFold = folds.lastOrNull?.end == draft.length;
  }
  return out.toString();
}

(String, String, List<PromptFoldLink>) _mergeDraftParts(
  List<({String positive, String negative, List<PromptFoldLink> links})>
  parts, {
  bool separatePlainSections = false,
}) {
  final reservedPos = {
    for (final p in parts)
      for (final f in parseFolds(p.positive)) f.name,
  };
  final reservedNeg = {
    for (final p in parts)
      for (final f in parseFolds(p.negative)) f.name,
  };
  final usedPos = <String>{}, usedNeg = <String>{}, ids = <String>{};
  final positives = <String>[], negatives = <String>[];
  final links = <PromptFoldLink>[];
  for (final part in parts) {
    final valid = validPromptFoldLinks(
      part.positive,
      part.negative,
      part.links,
    );
    final (positive, posNames) = _uniqueFoldNames(
      part.positive,
      usedPos,
      reservedPos,
    );
    final (negative, negNames) = _uniqueFoldNames(
      part.negative,
      usedNeg,
      reservedNeg,
    );
    final pos = _clean(positive);
    final neg = _clean(negative);
    if (pos.isNotEmpty) positives.add(pos);
    if (neg.isNotEmpty) negatives.add(neg);
    final posFolds = parseFolds(pos), negFolds = parseFolds(neg);
    for (final link in valid) {
      final pn = posNames[link.positiveName] ?? '',
          nn = negNames[link.negativeName] ?? '';
      final pf = posFolds.where((f) => f.name == pn).firstOrNull;
      final nf = negFolds.where((f) => f.name == nn).firstOrNull;
      final pb = pf == null
          ? ''
          : pos.substring(pf.bodyStart, pf.bodyEnd).trim();
      final nb = nf == null
          ? ''
          : neg.substring(nf.bodyStart, nf.bodyEnd).trim();
      if ((link.positiveName.isNotEmpty && pb.isEmpty) ||
          (link.negativeName.isNotEmpty && nb.isEmpty)) {
        continue;
      }
      var id = link.id;
      for (var suffix = 2; !ids.add(id); suffix++) {
        id = '${link.id}:$suffix';
      }
      links.add(
        link.copyWith(
          id: id,
          positiveName: pn,
          positiveBody: pb,
          negativeName: nn,
          negativeBody: nb,
        ),
      );
    }
  }
  String join(List<String> drafts) =>
      separatePlainSections ? _joinMergedDrafts(drafts) : drafts.join(', ');
  return (join(positives), join(negatives), links);
}

(String, Map<String, String>) _uniqueFoldNames(
  String raw,
  Set<String> used,
  Set<String> reserved,
) {
  final names = <String, String>{};
  final edits = <(int, int, String)>[];
  for (final fold in parseFolds(raw)) {
    var name = fold.name;
    if (used.contains(name)) {
      for (var suffix = 2; ; suffix++) {
        name = '${fold.name} · $suffix';
        if (!used.contains(name) && !reserved.contains(name)) break;
      }
    }
    used.add(name);
    names[fold.name] = name;
    if (name != fold.name) edits.add((fold.nameStart, fold.nameEnd, name));
  }
  for (final (start, end, name) in edits.reversed) {
    raw = raw.replaceRange(start, end, name);
  }
  return (raw, names);
}

/// 生成快照:分区拼进主提示词,快照里不再带分区。
///
/// 入库、「重新生成」、图库搜索、图片元数据都按这一整串走,和发给 NAI 的一致;
/// 草稿也照样拼一份,导回创作页时折叠还在。拼进去的那几格记在
/// [GenerateState.composedSections],它们来自的灵感库条目记在
/// [GenerateState.usedEntries]。没有分区原样返回。
GenerateState composeSections(GenerateState s) {
  if (s.sections.isEmpty) {
    return s.composedSections.isEmpty && s.usedEntries.isEmpty
        ? s
        : s.copyWith(composedSections: const [], usedEntries: const []);
  }
  // 载荷、草稿和图片分区共用同一份行，避免隐藏主体在其中一处被补回。
  final mainNeg = mainNegativeForOutput(s.sections, s.prompt, s.negativePrompt);
  final rows = withMainRow(
    s.sections,
    s.prompt,
  ).where((x) => x.enabled).toList();
  final pos = _joinRows(rows, s.prompt, positive: true);
  final neg = _joinRows(rows, mainNeg, positive: false);
  final (posDraft, negDraft, links) = _composeDrafts(s, rows);
  String draft(String d, String out) =>
      outputOf(d) == out ? draftOf(d, out) : '';
  return s.copyWith(
    prompt: pos,
    negativePrompt: neg,
    promptRaw: draft(posDraft, pos),
    negativePromptRaw: draft(negDraft, neg),
    promptFoldLinks: validPromptFoldLinks(
      draft(posDraft, pos),
      draft(negDraft, neg),
      links,
    ),
    sections: const [],
    usedEntries: {
      for (final x in s.sections)
        if (!x.isMain && x.enabled && _clean(x.positive).isNotEmpty)
          ...x.sources,
    }.toList(),
    composedSections: [
      for (final x in rows)
        if (x.isMain)
          PromptSection(
            id: kMainSectionId,
            name: x.name,
            positive: _clean(s.prompt),
            negative: _clean(mainNeg),
          )
        else
          PromptSection(
            id: x.id,
            name: x.name,
            positive: _clean(x.positive),
            negative: _clean(x.negative),
            artist: x.artist,
          ),
    ],
  );
}

/// 读图导入的分区按 [append] 写进 [s]。[rows] 是图里存的那几格(主体的词写在
/// 主体行里);[mainNegative] 为 null 时负面不动。
///
/// 完全覆盖时未选中任何正向，保留原主体正向。追加时每格接在最后，
/// 主体那格叫「分区 N」。完整保留图片的重复词、草稿与块关联。
GenerateState importSectionsInto(
  GenerateState s,
  List<PromptSection> rows, {
  String? mainNegative,
  bool replacePositive = true,
  required bool append,
  required String Function() newId,
}) {
  PromptSection imported(PromptSection row, {String? name, String? negative}) =>
      PromptSection(
        id: newId(),
        name: name ?? row.name,
        positive: row.positive,
        negative: negative ?? row.negative,
        positiveRaw: row.positiveRaw,
        negativeRaw: negative == null || negative == row.negative
            ? row.negativeRaw
            : '',
        foldLinks: negative == null || negative == row.negative
            ? row.foldLinks
            : const [],
        artist: row.artist,
      );
  if (!append) {
    final main = rows.where((x) => x.isMain).firstOrNull;
    // A one-sided selection can replace every section while retaining the
    // other side of the old main row. Keep it visible with its original switch.
    final oldMain = s.sections.where((x) => x.isMain).firstOrNull;
    final keepMain =
        main == null &&
        ((!replacePositive &&
                (s.prompt.isNotEmpty || s.promptRaw.isNotEmpty)) ||
            (mainNegative == null &&
                (s.negativePrompt.isNotEmpty ||
                    s.negativePromptRaw.isNotEmpty)));
    return s.copyWith(
      prompt: replacePositive ? main?.positive ?? '' : null,
      promptRaw: replacePositive ? main?.positiveRaw ?? '' : null,
      negativePrompt: mainNegative,
      negativePromptRaw: mainNegative == null ? null : main?.negativeRaw ?? '',
      promptFoldLinks: [
        ...retainedPromptLinks(
          s.promptFoldLinks,
          preservePos: !replacePositive,
          preserveNeg: mainNegative == null,
        ),
        ...?main?.foldLinks,
      ],
      sections: normalizeSections([
        if (keepMain)
          oldMain ??
              PromptSection.main(
                enabled: s.sections.isEmpty || s.prompt.trim().isNotEmpty,
              ),
        for (final x in rows)
          x.isMain ? PromptSection.main(name: x.name) : imported(x),
      ]),
    );
  }
  final hasMain = rows.any((x) => x.isMain);
  final out = [
    if (s.sections.isEmpty)
      const PromptSection.main()
    else
      ...withMainRow(s.sections, s.prompt),
  ];
  final initialLength = out.length;
  for (var i = 0; i < rows.length; i++) {
    final x = rows[i];
    final neg = x.isMain
        ? mainNegative ?? ''
        : !hasMain && i == 0 && mainNegative != null && mainNegative.isNotEmpty
        ? [
            mainNegative,
            x.negative,
          ].map(_clean).where((p) => p.isNotEmpty).join(', ')
        : x.negative;
    if (x.positive.trim().isEmpty && neg.trim().isEmpty) continue;
    out.add(
      imported(
        x,
        name: x.isMain ? nextSectionName(out) : x.name,
        negative: neg,
      ),
    );
  }
  return out.length == initialLength ? s : s.copyWith(sections: out);
}

/// token 读数要算进去的分区词(启用、不含主体),[except] 那一格除外
/// (编辑器里正开着它,读数用编辑器里的实时文本)。
List<String> sectionTexts(
  List<PromptSection> sections, {
  required bool positive,
  String? except,
}) => [
  for (final s in sections)
    if (!s.isMain && s.enabled && s.id != except)
      positive ? s.positive : s.negative,
];

/// 主体最多一行(可以没有:那一行删掉了)。只剩主体(或什么都没有)就整列清空,
/// 卡片回到原来的样子 —— 剩下的主体是停用着的除外:回到原样就没处看出它停着,
/// 正向会悄悄又进载荷。
List<PromptSection> normalizeSections(List<PromptSection> list) {
  if (!list.any((s) => !s.isMain)) {
    final main = list.where((s) => s.isMain).firstOrNull;
    return main != null && !main.enabled ? [main] : const [];
  }
  final out = <PromptSection>[];
  var hasMain = false;
  for (final s in list) {
    if (s.isMain) {
      if (hasMain) continue;
      hasMain = true;
    }
    out.add(s);
  }
  return out;
}

/// 整段的词都标成禁用(`~tag~`)。折叠先摊开:折叠单元套不了禁用。
String disableAllTags(String draft) {
  final plain = stripFolds(draft);
  final n = topLevelUnits(plain, const {}).length;
  if (n == 0) return plain;
  return setUnitsDisabled(plain, const {}, [
    for (var i = 0; i < n; i++) i,
  ], true);
}

(String, String, List<PromptFoldLink>) _mergeRows(
  GenerateState s,
  List<PromptSection> picked, {
  required bool on,
}) {
  String pos(PromptSection x) => x.isMain
      ? pickEditorText(s.promptRaw, s.prompt)
      : pickEditorText(x.positiveRaw, x.positive);
  String neg(PromptSection x) => x.isMain
      ? pickEditorText(s.negativePromptRaw, s.negativePrompt)
      : pickEditorText(x.negativeRaw, x.negative);
  String side(PromptSection x, String d) =>
      on && !x.enabled && d.trim().isNotEmpty ? disableAllTags(d) : d;
  return _mergeDraftParts([
    for (final x in picked)
      (
        positive: side(x, pos(x)),
        negative: side(x, neg(x)),
        links: x.isMain ? s.promptFoldLinks : x.foldLinks,
      ),
  ], separatePlainSections: true);
}

/// 单卡片没有整行开关。将停用状态写到词上，两侧都遵循主体的开关。
GenerateState flattenSectionsIn(GenerateState s) {
  if (s.sections.isEmpty) return s;
  final rows = withMainRow(s.sections, s.prompt);
  final (pos, neg, links) = _mergeRows(s, rows, on: true);
  final p = outputOf(pos), n = outputOf(neg);
  return s.copyWith(
    prompt: p,
    promptRaw: draftOf(pos, p),
    negativePrompt: n,
    negativePromptRaw: draftOf(neg, n),
    promptFoldLinks: links,
    sections: const [],
  );
}

/// 多选合并按行序保留词，勾选主体时合入主体，否则保留最上方分区的名字和位置。
/// 有一格启用，合并后就启用，停用分区的词带着禁用标记进来。不到两格返回 null。
GenerateState? mergeSectionsIn(GenerateState s, Set<String> ids) {
  final picked = [
    for (final x in s.sections)
      if (ids.contains(x.id)) x,
  ];
  if (picked.length < 2) return null;
  final target = picked.firstWhere((x) => x.isMain, orElse: () => picked.first);
  final on = picked.any((x) => x.enabled);
  final (pDraft, nDraft, links) = _mergeRows(s, picked, on: on);
  final p = outputOf(pDraft), n = outputOf(nDraft);
  final rest = [
    for (final x in s.sections)
      if (!ids.contains(x.id) || x.id == target.id) x,
  ];
  if (target.isMain) {
    return s.copyWith(
      prompt: p,
      promptRaw: draftOf(pDraft, p),
      negativePrompt: n,
      negativePromptRaw: draftOf(nDraft, n),
      promptFoldLinks: links,
      sections: normalizeSections([
        for (final x in rest) x.isMain ? x.copyWith(enabled: on) : x,
      ]),
    );
  }
  return s.copyWith(
    sections: normalizeSections([
      for (final x in rest)
        x.id == target.id
            ? x.copyWith(
                positive: p,
                positiveRaw: draftOf(pDraft, p),
                negative: n,
                negativeRaw: draftOf(nDraft, n),
                foldLinks: links,
                enabled: on,
                sources: {for (final y in picked) ...y.sources}.toList(),
              )
            : x,
    ]),
  );
}

/// 新分区的默认名「分区 N」,N 取第一个没被占用的序号。
String nextSectionName(List<PromptSection> list) {
  final used = {for (final s in list) s.name};
  var n = 1;
  while (used.contains('分区 $n')) {
    n++;
  }
  return '分区 $n';
}

/// 删掉的分区放回原位。删的是最后一格时主体也跟着没了,[main] 是当时的主体
/// (那时本来就没有主体那一行就是 null)。
List<PromptSection> restoreSection(
  List<PromptSection> list,
  PromptSection removed,
  int index, {
  PromptSection? main = const PromptSection.main(),
}) {
  final out = list.isEmpty && main != null && !removed.isMain
      ? [main]
      : [...list];
  out.insert(index.clamp(0, out.length), removed);
  return normalizeSections(out);
}

/// 为每个条目新建同名分区，按导入顺序追加。正负两侧的草稿都遵循 [asBlocks]。
///
/// 每次导入都建立独立分区,不按已有词或同名分区去重,也不修改旧分区的开关。
/// 没分区时连主体一起建出来。
List<PromptSection> withEntrySections(
  List<PromptSection> list,
  String mainPrompt,
  Iterable<TagEntry> entries, {
  required String Function() newId,
  bool asBlocks = true,
}) {
  final rows = withMainRow(list, mainPrompt);
  final out = rows.isEmpty ? [const PromptSection.main()] : [...rows];
  for (final e in entries) {
    final rawPos = e.positive.trim(), rawNeg = e.negative.trim();
    if (rawPos.isEmpty && rawNeg.isEmpty) continue;
    final draft = entryPromptDraft(e, asBlock: asBlocks);
    final pos = outputOf(draft.positiveDraft),
        neg = outputOf(draft.negativeDraft);
    final name = e.name.trim();
    final sec = PromptSection(
      id: newId(),
      name: name.isEmpty ? nextSectionName(out) : name,
      positive: pos,
      positiveRaw: draftOf(draft.positiveDraft, pos),
      negative: neg,
      negativeRaw: draftOf(draft.negativeDraft, neg),
      foldLinks: draft.links,
      artist: e.category == TagCategory.artist,
      sources: [e.id],
    );
    out.add(sec);
  }
  return normalizeSections(out);
}
