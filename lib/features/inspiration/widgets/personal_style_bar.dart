import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../l10n/l10n.dart';
import '../artist_models.dart';
import '../tag_library.dart';
import '../tag_models.dart';
import 'desktop_tag_filter_bar.dart';
import 'tag_sheets.dart';

typedef StyleSection = ({
  String id,
  String label,
  IconData icon,
  List<TagEntry> items,
});

/// [mine] is the merged library, with local entries first and online-only publications last.
List<StyleSection> personalStyleSections(
  BuildContext context,
  TagLibraryState lib,
  List<TagEntry> mine,
) {
  final local = lib.of(TagCategory.artist);
  final byId = {for (final e in local) e.id: e};
  final recent = [
    for (final id in lib.usage[TagCategory.artist] ?? const <String>[])
      ?byId[id],
  ];
  final grouped = <PersonalStyleGroup, List<TagEntry>>{};
  for (final e in local) {
    (grouped[PersonalStyleGroup.of(e)] ??= []).add(e);
  }
  final published = mine.skip(local.length).toList();
  return [
    (
      id: 'local',
      label: context.l10n.localLibrary,
      icon: Icons.folder_outlined,
      items: local,
    ),
    for (final group in PersonalStyleGroup.values)
      if (grouped[group] case final items?)
        (
          id: group.name,
          label: group.label,
          icon: personalStyleIcon(group),
          items: items,
        ),
    if (recent.isNotEmpty)
      (
        id: 'recent',
        label: context.l10n.recentStyles,
        icon: Icons.history,
        items: recent,
      ),
    if (published.isNotEmpty)
      (
        id: 'published',
        label: context.l10n.desktopPublished,
        icon: Icons.cloud_outlined,
        items: published,
      ),
  ];
}

IconData personalStyleIcon(PersonalStyleGroup group) => switch (group) {
  PersonalStyleGroup.artist => Icons.brush_outlined,
  PersonalStyleGroup.mixed => Icons.layers_outlined,
  PersonalStyleGroup.legacy => Icons.inventory_2_outlined,
};

class PersonalStyleBar extends StatelessWidget {
  const PersonalStyleBar({
    super.key,
    required this.sections,
    required this.selected,
    required this.onSelected,
    this.compact = false,
    this.actions = const [],
  });

  final List<StyleSection> sections;
  final String selected;
  final ValueChanged<String> onSelected;
  final bool compact;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    Widget chip(StyleSection section) {
      final active = section.id == selected;
      final ink = active ? scheme.onPrimary : scheme.onSurface;
      return ChoiceChip(
        key: ValueKey('style-section-${section.id}'),
        avatar: compact ? null : Icon(section.icon, size: 16, color: ink),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                section.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              '${section.items.length}',
              style: const TextStyle(fontWeight: FontWeight.normal),
            ),
          ],
        ),
        selected: active,
        onSelected: (_) => onSelected(section.id),
        showCheckmark: false,
        selectedColor: scheme.primary,
        backgroundColor: scheme.surfaceContainerLowest,
        labelStyle: TextStyle(
          fontSize: compact ? 12 : 14,
          fontWeight: FontWeight.w600,
          color: ink,
        ),
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 3 : 8,
          vertical: compact ? 3 : 5,
        ),
        labelPadding: EdgeInsets.symmetric(horizontal: compact ? 4 : 6),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
    }

    return Wrap(
      spacing: compact ? 5 : 8,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [for (final section in sections) chip(section), ...actions],
    );
  }
}

/// Secondary labels, such as a project shared by several styles, stay in the filter.
class StyleTagButton extends ConsumerWidget {
  const StyleTagButton({
    super.key,
    required this.tags,
    required this.selected,
    required this.onChanged,
  });

  final List<String> tags;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void manage() => showTagPoolSheet(context, ref, TagCategory.artist);
    return IconButton(
      tooltip: tags.isEmpty
          ? context.l10n.manageTags
          : context.l10n.desktopFilterByTag,
      visualDensity: VisualDensity.compact,
      icon: Badge.count(
        count: selected.length,
        isLabelVisible: selected.isNotEmpty,
        child: const Icon(Icons.sell_outlined, size: 18),
      ),
      onPressed: tags.isEmpty
          ? manage
          : () => showDesktopTagPicker(
              context,
              tags: tags,
              selectedTags: selected,
              onChanged: onChanged,
              onManage: manage,
            ),
    );
  }
}
