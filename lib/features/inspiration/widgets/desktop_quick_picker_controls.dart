part of 'char_pick_sheet.dart';

class _DesktopPickerHeader extends StatelessWidget {
  const _DesktopPickerHeader({
    required this.title,
    required this.tabs,
    required this.filters,
    required this.hasSourcePicker,
    required this.search,
  });

  final String title;
  final Widget? tabs;
  final Widget filters, search;
  final bool hasSourcePicker;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return LayoutBuilder(
      builder: (context, box) {
        final narrow =
            box.maxWidth <
            560 * MediaQuery.textScalerOf(context).scale(14) / 14;
        final heading = Text(
          title,
          style: context.texts.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        );
        final categories = tabs;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 10, 6),
              child: Row(
                children: [
                  if (narrow) Expanded(child: heading) else heading,
                  if (!narrow && categories != null) ...[
                    const SizedBox(width: 14),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: categories,
                      ),
                    ),
                  ] else if (!narrow)
                    const Spacer(),
                  IconButton(
                    tooltip: context.l10n.close,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 19),
                  ),
                ],
              ),
            ),
            if (narrow && categories != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: categories,
                ),
              ),
            Divider(height: 1, color: scheme.outlineVariant),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: narrow ? 12 : 18,
                vertical: 6,
              ),
              child: hasSourcePicker
                  ? Row(
                      children: [
                        SizedBox(
                          width: math.min(180, box.maxWidth * .36),
                          child: filters,
                        ),
                        SizedBox(width: narrow ? 8 : 12),
                        Expanded(child: search),
                      ],
                    )
                  : narrow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [search, const SizedBox(height: 4), filters],
                    )
                  : Row(
                      children: [
                        Expanded(child: filters),
                        const SizedBox(width: 16),
                        SizedBox(
                          width: math.min(248, box.maxWidth * .35),
                          child: search,
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _DesktopPickerTabs extends StatelessWidget {
  const _DesktopPickerTabs({
    required this.labels,
    required this.counts,
    required this.index,
    required this.onTap,
  });
  final List<String> labels;
  final List<int> counts;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return SingleChildScrollView(
      key: const ValueKey('quick-picker-categories'),
      primary: false,
      scrollDirection: Axis.horizontal,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: scheme.surfaceContainerLowest,
          shape: StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < labels.length; i++)
                Semantics(
                  selected: index == i,
                  child: TextButton(
                    onPressed: () => onTap(i),
                    style: TextButton.styleFrom(
                      foregroundColor: index == i
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                      backgroundColor: index == i
                          ? scheme.secondaryContainer
                          : null,
                      minimumSize: const Size(54, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(labels[i], maxLines: 1),
                        if (counts[i] > 0) ...[
                          const SizedBox(width: 5),
                          Badge(
                            backgroundColor: scheme.primary,
                            textColor: scheme.onPrimary,
                            label: Text('${counts[i]}'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopPickerFooter extends StatelessWidget {
  const _DesktopPickerFooter({
    required this.picks,
    required this.controller,
    required this.confirm,
    required this.onRemove,
    required this.onClear,
  });
  final Map<String, LibraryPick> picks;
  final ScrollController controller;
  final Widget confirm;
  final ValueChanged<String> onRemove;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final content = picks.isEmpty
        ? Align(
            alignment: Alignment.centerLeft,
            child: Text(
              context.l10n.quickPickerHint,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          )
        : Tooltip(
            message: context.l10n.quickPickerWheelHint,
            child: ScrollbarTheme(
              data: ScrollbarTheme.of(
                context,
              ).copyWith(minThumbLength: 36, crossAxisMargin: 2),
              child: HorizontalScrollStrip(
                key: const ValueKey('quick-picker-tray'),
                controller: controller,
                shiftWheelOnly: true,
                dragWithMouse: false,
                child: Row(
                  children: [
                    for (final (index, entry) in picks.entries.indexed)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _chip(context, index + 1, entry),
                      ),
                  ],
                ),
              ),
            ),
          );
    final actions = Wrap(
      spacing: 8,
      alignment: WrapAlignment.end,
      children: [
        OutlinedButton(
          key: const ValueKey('quick-picker-clear'),
          onPressed: picks.isEmpty ? null : onClear,
          child: Text(context.l10n.clear),
        ),
        confirm,
      ],
    );
    return Container(
      key: const ValueKey('quick-picker-footer'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context);
          final tray = SizedBox(
            height: math.max(48, scale.scale(16) + 32),
            child: content,
          );
          if (box.maxWidth < 445 * scale.scale(14) / 14) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [tray, actions],
            );
          }
          return Row(
            children: [
              Expanded(child: tray),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    int number,
    MapEntry<String, LibraryPick> entry,
  ) {
    final scheme = context.scheme;
    final tag = entry.value.tag?.entry;
    final name = tag?.name ?? entry.value.codex!.entry.title;
    final category = tag == null
        ? codexTabLabel()
        : tagCategoryDef(tag.category).label;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.secondaryContainer.withValues(alpha: .4),
        shape: StadiumBorder(
          side: BorderSide(color: scheme.primary.withValues(alpha: .35)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 9, right: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: name,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  '$number. $name',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              category,
              style: context.texts.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            IconButton(
              key: ValueKey('quick-unpick-${entry.key}'),
              tooltip: '${context.l10n.remove} $name',
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.close, size: 13),
              onPressed: () => onRemove(entry.key),
            ),
          ],
        ),
      ),
    );
  }
}
