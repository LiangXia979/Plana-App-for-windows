import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/l10n.dart';
import '../external/oc_sources.dart';
import '../tag_models.dart';
import 'desktop_inspiration_search.dart';
import 'sidebar_inspiration.dart' show ScopeScrollStrip;

class BlocklistToolbar extends StatelessWidget {
  const BlocklistToolbar({
    super.key,
    this.publicAvailable = true,
    required this.sources,
    required this.source,
    required this.category,
    required this.scroll,
    required this.search,
    required this.onSource,
    required this.onCategory,
    required this.onSearch,
  });

  final bool publicAvailable;
  final List<OcSource> sources;
  final OcSource? source;
  final TagCategory category;
  final ScrollController scroll;
  final TextEditingController search;
  final ValueChanged<String?> onSource;
  final ValueChanged<TagCategory> onCategory;
  final ValueChanged<String> onSearch;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = context.scheme;
    Widget tab(String? id, String label) {
      final active = source?.id == id;
      return Semantics(
        selected: active,
        child: TextButton(
          key: ValueKey('oc-block-source-${id ?? 'public'}'),
          style: TextButton.styleFrom(
            foregroundColor: active ? scheme.primary : scheme.onSurfaceVariant,
            backgroundColor: active
                ? scheme.surfaceContainerLowest
                : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            textStyle: context.texts.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          onPressed: () => onSource(id),
          child: Text(label, maxLines: 1),
        ),
      );
    }

    final libraries = ScopeScrollStrip(
      controller: scroll,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (publicAvailable) tab(null, l.publicLibrary),
              for (final library in sources) tab(library.id, library.label),
            ],
          ),
        ),
      ),
    );
    final filter = source == null
        ? SegmentedButton<TagCategory>(
            segments: [
              for (final cat in [TagCategory.character, TagCategory.artist])
                ButtonSegment(
                  value: cat,
                  icon: Icon(tagCategoryDef(cat).icon, size: 18),
                  label: Text(tagCategoryDef(cat).label),
                ),
            ],
            selected: {category},
            showSelectedIcon: false,
            onSelectionChanged: (v) => onCategory(v.single),
          )
        : Text(
            l.ocBlocklistHint,
            style: context.texts.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          );
    final field = buildDesktopInspirationSearch(
      context,
      key: const ValueKey('blocklist-search'),
      controller: search,
      onChanged: onSearch,
      hint: l.searchPublicEntries,
      borderRadius: 24,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          if (bounds.maxWidth < 660 * scale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [libraries, filter],
                ),
                const SizedBox(height: 8),
                field,
              ],
            );
          }
          return Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: libraries),
                    const SizedBox(width: 12),
                    if (source == null) ...[
                      SizedBox(
                        height: 20,
                        child: VerticalDivider(
                          width: 1,
                          color: scheme.outlineVariant,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    filter,
                  ],
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: (bounds.maxWidth * .28).clamp(210, 320),
                child: field,
              ),
            ],
          );
        },
      ),
    );
  }
}
