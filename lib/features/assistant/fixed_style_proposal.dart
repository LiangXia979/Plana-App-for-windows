import '../../core/net/backend_client.dart' show AgentCharacter;
import '../../core/util/prompt_block.dart';
import '../generate/models.dart' show PromptSection;
import '../generate/prompt_sections.dart' show withoutLibraryCopy;
import '../inspiration/tag_models.dart';
import 'assistant_models.dart';

/// Convert the assistant's single-use library reference into an editable style
/// selection. A normal revision may echo an old style from chat history.
DrawProposal fixedStyleProposal(
  DrawProposal draw, {
  required Iterable<TagEntry> artists,
  required String userText,
  required PromptSection? current,
  Map<String, String> usedArtists = const {},
  Map<String, String> usedOcs = const {},
}) {
  final switchName = draw.section.startsWith('换画风·')
      ? draw.section.substring('换画风·'.length).trim().toLowerCase()
      : '';
  final switchRequested = switchName.isNotEmpty || draw.section == '换画风';
  final known = {
    ...usedArtists,
    for (final b in draw.blocks)
      if (!b.negative &&
          b.kind == PromptBlockKind.style &&
          b.libraryText != null)
        b.name: b.libraryText!,
  };
  // Prefer the exact requested library name before considering a returned copy.
  final entries = artists.toList();
  final named = entries
      .where(
        (e) =>
            switchName.isNotEmpty &&
            (e.name.toLowerCase() == switchName ||
                e.id.toLowerCase() == switchName),
      )
      .firstOrNull;
  final mentioned = userText.toLowerCase();
  final fields = [draw.positive, for (final c in draw.characters) c.positive];
  final seen =
      entries
          .where(
            (e) =>
                (switchRequested ||
                    known.containsKey(e.name) ||
                    e.positive.contains('artist:') ||
                    (e.name.isNotEmpty &&
                        mentioned.contains(e.name.toLowerCase()))) &&
                fields.any(
                  (field) => PromptBlock.containsLibraryCopy(field, e.positive),
                ),
          )
          .toList()
        ..sort((a, b) => b.positive.length.compareTo(a.positive.length));
  final selected =
      draw.selectedStyle ??
      named ??
      (switchRequested
          ? seen.firstOrNull
          : seen
                .where(
                  (e) =>
                      e.name.isNotEmpty &&
                      mentioned.contains(e.name.toLowerCase()),
                )
                .firstOrNull);
  final positiveCopies = {
    ...known.values,
    if (current != null) current.positive,
    for (final e in seen) e.positive,
    if (selected != null) selected.positive,
  };
  final negativeCopies = {
    if (current != null) current.negative,
    if (selected != null) selected.negative,
    for (final e in entries)
      if (known.containsKey(e.name) || seen.contains(e)) e.negative,
  };
  String clean(String field, Set<String> copies) {
    for (final body
        in copies.where((s) => s.isNotEmpty).toList()
          ..sort((a, b) => b.length.compareTo(a.length))) {
      field = withoutLibraryCopy(field, body);
    }
    return field;
  }

  var positive = clean(draw.positive, positiveCopies);
  final negative = clean(draw.negative, negativeCopies);
  final chars = [
    for (final c in draw.characters)
      AgentCharacter(
        name: c.name,
        position: c.position,
        positive: clean(c.positive, positiveCopies),
        negative: clean(c.negative, negativeCopies),
      ),
  ];
  // An exact OC lookup also lets us repair an OC accidentally placed in global
  // text. Keep its character position, actions and per-character exclusions.
  final roles = {
    for (final c in chars)
      if (c.name.isNotEmpty && c.positive.contains(',')) c.name: c.positive,
    ...usedOcs,
    for (final b in draw.blocks)
      if (!b.negative &&
          b.kind == PromptBlockKind.character &&
          b.libraryText != null)
        b.name: b.libraryText!,
  };
  for (final role in roles.entries) {
    final span = PromptBlock.libraryCopies(positive, role.value).firstOrNull;
    if (span == null) continue;
    final body = positive.substring(span.$1, span.$2);
    positive = withoutLibraryCopy(positive, role.value);
    final i = chars.indexWhere(
      (c) =>
          c.name == role.key ||
          PromptBlock.containsLibraryCopy(c.positive, role.value),
    );
    if (i < 0) {
      chars.add(AgentCharacter(name: role.key, positive: body));
    } else if (!PromptBlock.containsLibraryCopy(
      chars[i].positive,
      role.value,
    )) {
      final c = chars[i];
      chars[i] = AgentCharacter(
        name: c.name,
        position: c.position,
        negative: c.negative,
        positive: [body, if (c.positive.isNotEmpty) c.positive].join(', '),
      );
    }
  }
  final result = DrawProposal(
    section: draw.section == '无角色' ? draw.section : '',
    positive: positive,
    negative: negative,
    characters: chars,
    libraryBlocksOnly: draw.libraryBlocksOnly,
    clearNegative: draw.clearNegative,
    selectedStyle: selected,
  );
  final retained = <PromptBlock>[];
  for (final b in draw.blocks) {
    final owner = b.character < 0 ? null : chars.elementAtOrNull(b.character);
    final text = b.negative
        ? owner?.negative ?? negative
        : owner?.positive ?? positive;
    final at = text.startsWith(b.text, b.start.clamp(0, text.length))
        ? b.start
        : text.indexOf(b.text);
    if (at >= 0) retained.add(b.atSpan(at, b.text));
  }
  return result.withValidatedBlocks(retained);
}
