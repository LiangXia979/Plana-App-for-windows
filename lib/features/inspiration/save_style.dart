import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/image_ops.dart';
import '../../core/util/png_meta.dart' show readPngText;
import '../../core/util/webp_to_png.dart' show isWebp, readWebpText;
import '../generate/models.dart';
import '../generate/style_recipes.dart';
import '../generate/section_layout.dart';
import 'artist_models.dart';
import 'public_tags.dart';
import 'style_draft.dart';
import 'style_examples.dart';
import 'tag_editor_page.dart';
import 'tag_library.dart';
import 'tag_models.dart';

/// A generated result stores composed rows in RAM and the row layout in the
/// original PNG/WebP. The joined prompt is only a manual selection fallback.
List<PromptSection> resultStyleRows(GenerateState? input, Uint8List bytes) {
  if (input != null && input.composedSections.isNotEmpty) {
    return input.composedSections;
  }
  if (input != null && input.sections.isNotEmpty) {
    return [
      for (final row in input.sections)
        row.isMain ? row.copyWith(positive: input.prompt) : row,
    ];
  }
  final meta = isWebp(bytes) ? readWebpText(bytes) : readPngText(bytes);
  return decodeSectionLayout(meta[kSectionLayoutKey]) ??
      [
        if (input != null && input.prompt.trim().isNotEmpty)
          const PromptSection.main().copyWith(positive: input.prompt),
      ];
}

Future<void> showSaveStyle(
  BuildContext context, {
  required Uint8List bytes,
  required GenerateState? input,
}) async {
  final rows = resultStyleRows(input, bytes);
  final image = await makeThumb(bytes);
  if (!context.mounted) return;
  await _openStyle(
    context,
    activeStyleSections(rows),
    image: image.bytes,
    candidates: [
      for (final r in rows)
        if (r.enabled && r.positive.trim().isNotEmpty) r,
    ],
    usedEntries: input?.usedEntries ?? const [],
    recipe: input == null
        ? null
        : recipeOf(input.params, promptPresetId: input.promptPresetId),
  );
}

Future<void> showSectionStyleEditor(
  BuildContext context, {
  required List<PromptSection> sections,
  required List<TagCategory> categories,
  required String lastPageKey,
}) => _openStyle(
  context,
  sections,
  categories: categories,
  lastPageKey: lastPageKey,
);

Future<void> _openStyle(
  BuildContext context,
  List<PromptSection> sections, {
  List<TagCategory>? categories,
  String? lastPageKey,
  Uint8List? image,
  StyleRecipe? recipe,
  List<PromptSection> candidates = const [],
  List<String> usedEntries = const [],
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final library = await container.read(tagLibraryProvider.future);
  if (!context.mounted) return;
  final styles = library.of(TagCategory.artist);
  final text = styleText(sections);
  final row = sections.singleOrNull;
  // Historical composed rows lost per-section links. Use a recorded ID only
  // if there was one style and its name agrees with the saved section.
  final source =
      styleSource(styles, sections) ??
      (row != null && row.sources.isEmpty && row.foldLinks.isEmpty
          ? styles
                .where((e) => usedEntries.contains(e.id) && e.name == row.name)
                .singleOrNull
          : null);
  final same = text.positive.isEmpty
      ? null
      : matchingStyle([?source, ...styles], text.positive, text.negative);
  if (same != null && same.origin != TagOrigin.favorited) {
    if (image == null) {
      return showTagEditor(context, cat: TagCategory.artist, edit: same);
    }
    await saveStyleExample(context, same, image);
    return;
  }
  final published = publicTagsProvider(TagCategory.artist);
  final names = {
    for (final style in styles) style.name,
    if (container.exists(published))
      for (final style in container.read(published).value ?? const <TagEntry>[])
        style.name,
  };
  final base =
      source?.name ??
      (row == null
          ? null
          : customSectionName(row, categories ?? library.visibleCategories));
  final name = base == null
      ? suggestArtistCode(names) ?? ''
      : names.contains(base)
      ? nextStyleVariant(base, names)
      : base;
  final group = sections.length > 1
      ? PersonalStyleGroup.mixed
      : source != null
      ? PersonalStyleGroup.of(source)
      : findArtistModel(recipe?.model ?? '')?.group == ArtistModelGroup.naiV4
      ? PersonalStyleGroup.legacy
      : PersonalStyleGroup.artist;
  await showTagEditor(
    context,
    cat: TagCategory.artist,
    draft: (
      name: name,
      positive: text.positive,
      negative: text.negative,
      tags: [
        for (final tag in source?.tags ?? const <String>[])
          if (!isStyleGroupTag(tag)) tag,
      ],
    ),
    styleGroup: group,
    categories: categories,
    lastPageKey: lastPageKey,
    capture: (
      image: image,
      recipe: image == null ? source?.recipe : recipe,
      source: source,
      candidates: candidates,
    ),
  );
}
