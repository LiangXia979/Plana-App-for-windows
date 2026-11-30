import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../gallery/widgets/gallery_drag_selection.dart';
import '../codex/codex_image_loading.dart';
import '../tag_models.dart';
import '../widgets/inspiration_entry_card.dart';
import 'oc_blocks.dart';
import 'oc_catalog.dart';
import 'oc_sources.dart';

typedef _Cover = ({
  OcSource source,
  OcCharacter character,
  CodexImageLoadController loading,
});

final _coverProvider = FutureProvider.autoDispose.family<String?, _Cover>((
  ref,
  item,
) async {
  final repository = ref.watch(ocRepositoryProvider);
  final ticket = item.loading.ticket();
  ref.onDispose(ticket.cancel);
  await ticket.waitForViewport();
  return repository.characterCover(
    item.source,
    item.character,
    schedule: ticket.run,
  );
}, retry: (count, error) => null);

class OcBlocklistView extends StatefulWidget {
  const OcBlocklistView({
    super.key,
    required this.source,
    required this.saved,
    required this.rule,
    required this.search,
    required this.onChanged,
    required this.header,
    required this.columns,
  });

  final OcSource source;
  final OcBlockRule saved, rule;
  final String search;
  final ValueChanged<OcBlockRule> onChanged;
  final Widget Function(String label, int count, Widget? action) header;
  final int Function(double width) columns;

  @override
  State<OcBlocklistView> createState() => _OcBlocklistViewState();
}

class _OcBlocklistViewState extends State<OcBlocklistView> {
  final _loading = CodexImageLoadController();
  late final _scroll = ScrollController(
    onAttach: _loading.attach,
    onDetach: _loading.detach,
  );

  @override
  void dispose() {
    _loading.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final source = widget.source;
    final rule = widget.rule;
    final q = widget.search.trim().toLowerCase();
    bool matches(OcCharacter c) =>
        q.isEmpty ||
        [
          c.name,
          c.id,
          c.author,
          ...c.aliases,
        ].any((s) => s.toLowerCase().contains(q));
    final groups = <String, List<OcCharacter>>{
      for (final author in {...widget.saved.authors, ...rule.authors})
        author: [],
    };
    final ids = <String>{};
    for (final c in source.catalog.characters) {
      ids.add(c.id);
      (groups[c.author] ??= []).add(c);
    }
    final sections =
        <({String title, Widget? action, List<OcCharacter> visible})>[];
    for (final group in groups.entries) {
      final author = group.key;
      final visible = group.value.where(matches).toList();
      // Keep a removed author's saved rule reachable even when it has no covers.
      if (visible.isEmpty &&
          (group.value.isNotEmpty || !author.toLowerCase().contains(q))) {
        continue;
      }
      final whole =
          rule.authors.contains(author) &&
          (rule.exceptions[author]?.isEmpty ?? true);
      final partial =
          !whole &&
          (rule.authors.contains(author) || group.value.any(rule.hides));
      final action = author.isEmpty
          ? null
          : Semantics(
              checked: whole,
              mixed: partial,
              child: IconButton(
                key: ValueKey('oc-block-author-$author'),
                tooltip: whole ? l.unblockAll : l.blockPublicAuthor,
                icon: Icon(
                  whole
                      ? Icons.check_circle
                      : partial
                      ? Icons.remove_circle_outline
                      : Icons.radio_button_unchecked,
                  size: 21,
                ),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                onPressed: () {
                  final next = rule.selectAuthor(author, !whole);
                  widget.onChanged(
                    whole ? next.selectCharacters(group.value, false) : next,
                  );
                },
              ),
            );
      sections.add((
        title: author.isEmpty ? l.blocklistUncredited : author,
        action: action,
        visible: visible,
      ));
    }

    // Retain the last known label so an offline/removed character can still be unblocked.
    final missing = [
      for (final e in {...widget.saved.characters, ...rule.characters}.entries)
        if (!ids.contains(e.key))
          OcCharacter(e.key, e.value, '', const [], const [], const []),
    ].where(matches).toList();
    if (missing.isNotEmpty) {
      sections.add((
        title: l.blocklistUnavailable,
        action: null,
        visible: missing,
      ));
    }
    if (sections.isEmpty) return Center(child: Text(l.noMatchingEntries));
    final all = [for (final section in sections) ...section.visible];
    return LayoutBuilder(
      builder: (context, bounds) {
        const gap = 16.0, edge = 24.0;
        final columns = widget.columns(bounds.maxWidth);
        final width =
            (bounds.maxWidth - edge * 2 - (columns - 1) * gap) / columns;
        final height = InspirationEntryCard.extent(
          tagCategoryDef(TagCategory.character),
          width,
          MediaQuery.textScalerOf(context),
          blocklist: true,
        );
        final rows = <({Widget? header, List<OcCharacter> cards})>[];
        for (final section in sections) {
          rows.add((
            header: widget.header(
              section.title,
              section.visible.length,
              section.action,
            ),
            cards: const [],
          ));
          for (var i = 0; i < section.visible.length; i += columns) {
            rows.add((
              header: null,
              cards: section.visible.sublist(
                i,
                math.min(i + columns, section.visible.length),
              ),
            ));
          }
        }
        return GalleryDragSelection(
          enabled: true,
          mouseOnly: true,
          scrollController: _scroll,
          selected: {
            for (final c in all)
              if (rule.hides(c)) c.id,
          },
          order: [for (final c in all) c.id],
          onChanged: (selected) {
            final changed = all
                .where((c) => rule.hides(c) != selected.contains(c.id))
                .toList();
            widget.onChanged(
              rule
                  .selectCharacters(
                    changed.where((c) => selected.contains(c.id)),
                    true,
                  )
                  .selectCharacters(
                    changed.where((c) => !selected.contains(c.id)),
                    false,
                  ),
            );
          },
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: Scrollbar(
              controller: _scroll,
              interactive: true,
              thumbVisibility: true,
              child: ListView.builder(
                key: const ValueKey('oc-blocklist-scroll'),
                controller: _scroll,
                padding: const EdgeInsets.symmetric(horizontal: edge),
                scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                itemCount: rows.length,
                itemExtentBuilder: (i, _) => i >= rows.length
                    ? null
                    : rows[i].header == null
                    ? height + gap
                    : 42,
                itemBuilder: (context, i) {
                  final row = rows[i];
                  if (row.header case final header?) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8, top: 2),
                      child: header,
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: gap),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, c) in row.cards.indexed) ...[
                          if (index > 0) const SizedBox(width: gap),
                          SizedBox(
                            width: width,
                            child: MetaData(
                              key: ValueKey('oc-block-card-${c.id}'),
                              metaData: c.id,
                              child: Consumer(
                                builder: (context, ref, _) {
                                  final cover = _coverProvider((
                                    source: source,
                                    character: c,
                                    loading: _loading,
                                  ));
                                  final result = c.forms.isEmpty
                                      ? null
                                      : ref.watch(cover);
                                  return Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      CodexDeferredImage(
                                        key: ValueKey(c.id),
                                        controller: _loading,
                                        builder: (decorate) =>
                                            InspirationEntryCard(
                                              entry: TagEntry(
                                                id: c.id,
                                                name: c.name,
                                                category: TagCategory.character,
                                              ),
                                              preview: result?.value,
                                              width: width,
                                              providerDecorator: decorate,
                                              selected: rule.hides(c),
                                              masked: false,
                                              blocklist: true,
                                              onSelect: () => widget.onChanged(
                                                rule.selectCharacters([
                                                  c,
                                                ], !rule.hides(c)),
                                              ),
                                            ),
                                      ),
                                      if (result?.hasError == true)
                                        Center(
                                          child: IconButton.filledTonal(
                                            tooltip: l.retry,
                                            icon: const Icon(Icons.refresh),
                                            onPressed: () =>
                                                ref.invalidate(cover),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
