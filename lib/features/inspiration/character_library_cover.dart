import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/name_query.dart';
import '../../core/util/prompt_block.dart';
import '../generate/models.dart';
import 'external/oc_sources.dart';
import 'external/oc_blocks.dart';
import 'public_tags.dart';
import 'tag_library.dart';
import 'tag_models.dart';

/// Explicit form identity from a card takes precedence over similar prompts.
/// A missing ID may fall back to a unique display name, never an alias.
TagEntry? characterFormByIdentity(
  Iterable<TagEntry> entries,
  Object? id,
  Object? name,
) {
  final people = entries.where((e) => e.category == TagCategory.character);
  if (id is String && id.isNotEmpty) {
    return people.where((e) => e.id == id).firstOrNull;
  }
  if (name is! String || name.trim().isEmpty) return null;
  return people.where((e) => e.name.trim() == name.trim()).singleOrNull;
}

/// Old star imports saved only a workshop-generated row ID and form name.
bool isUnboundWorkshopCharacter(CharacterPrompt char) =>
    char.source == null &&
    char.id.startsWith('workshop-') &&
    char.name.isNotEmpty &&
    char.name != '角色';

/// Match the name of the character or its OC block and a complete copy of
/// that entry's tags. This distinguishes costumes sharing the same alias.
class CharacterLibraryQuery {
  CharacterLibraryQuery(Iterable<(String, String)> hints) {
    for (final (name, text) in hints) {
      final key = normalizeName(name);
      if (key.isNotEmpty && text.isNotEmpty) {
        (_byName[key] ??= {}).add(text);
      }
    }
  }

  final _byName = <String, Set<String>>{};

  bool namesMatch(Iterable<String> names) =>
      names.any((name) => _byName.containsKey(normalizeName(name)));

  TagEntry? match(Iterable<TagEntry> entries) => entries.where((e) {
    if (e.category != TagCategory.character || e.positive.isEmpty) return false;
    for (final name in [e.name, ...e.aliases, e.publicId ?? e.id]) {
      final texts = _byName[normalizeName(name)];
      if (texts != null &&
          texts.any(
            (text) => PromptBlock.containsLibraryCopy(text, e.positive),
          )) {
        return true;
      }
    }
    return false;
  }).singleOrNull;
}

// External assistant lookups deliberately read text only. Resolve artwork
// through the library's own file/visitor handling only for a displayed OC.
final externalCharacterCoverProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, entryId) async {
      final repo = ref.watch(ocRepositoryProvider);
      final blocks = ref.watch(ocBlocksProvider);
      final sources = await ref.watch(ocSourcesProvider.future);
      if (!ref.mounted) return null;
      for (final source in sources) {
        if (!entryId.startsWith('ext:${source.id}:')) continue;
        final character = source.characterForEntry(entryId);
        if (character == null ||
            (blocks[source.id]?.hides(character) ?? false)) {
          return null;
        }
        final forms = await repo.character(
          source,
          character,
          coverEntryId: entryId,
        );
        return forms.singleOrNull?.previewUrl;
      }
      return null;
    });

/// Older AI imports saved their named OC folds without a source or avatar.
/// Resolve those at display time so opening an old canvas preserves undo.
final characterLibraryCoverProvider = FutureProvider.autoDispose
    .family<String?, CharacterPrompt>((ref, char) async {
      final id = char.source;
      if (id != null && id.startsWith('ext:')) {
        return ref.watch(externalCharacterCoverProvider(id).future);
      }
      final kind = PromptBlockKind.character;
      final folds = char.foldLinks.where(
        (f) =>
            f.temporaryCategory == kind.libraryId && f.positiveName.isNotEmpty,
      );
      final legacyCard = isUnboundWorkshopCharacter(char);
      if (id == null && !legacyCard && folds.isEmpty) return null;
      final local =
          ref.watch(tagLibraryProvider).value?.of(TagCategory.character) ??
          const <TagEntry>[];
      if (legacyCard) {
        final form = characterFormByIdentity(local, null, char.name);
        if (form == null || form.publicId == null) return form?.previewUrl;
        return tagPreviewOf(
          form,
          ref.watch(tagCoverPreviewsProvider(TagCategory.character)),
        );
      }
      final query = CharacterLibraryQuery([
        (char.name, char.positive),
        for (final f in folds)
          (
            f.positiveName
                .replaceFirst('${kind.glyph} ', '')
                .split(' · ${kind.label}')
                .first,
            f.positiveBody,
          ),
      ]);
      TagEntry? find(Iterable<TagEntry> entries) => id == null
          ? query.match(entries)
          : entries.where((e) => e.id == id).firstOrNull;
      final entry =
          find(local) ??
          find(
            ref.watch(visiblePublicTagsProvider(TagCategory.character)).value ??
                const [],
          );
      if (entry != null) {
        if (entry.publicId == null) return entry.previewUrl;
        return tagPreviewOf(
          entry,
          ref.watch(tagCoverPreviewsProvider(TagCategory.character)),
        );
      }
      if (id != null) return null;

      final candidates = <TagEntry>[];
      final sources = ref.watch(ocSourcesProvider).value ?? const <OcSource>[];
      final repo = ref.watch(ocRepositoryProvider);
      final blocks = ref.watch(ocBlocksProvider);
      for (final source in sources) {
        final rule = blocks[source.id];
        final entries = await repo.referenceEntries(
          source,
          matches: (c) =>
              !(rule?.hides(c) ?? false) &&
              c.forms.any((f) => query.namesMatch(c.formNames(f))),
        );
        if (!ref.mounted) return null;
        candidates.addAll(entries);
      }
      final external = query.match(candidates);
      return external == null
          ? null
          : ref.watch(externalCharacterCoverProvider(external.id).future);
    });
