part of 'preset_manage_page.dart';

String _shortTier(AppLocalizations l, String tier, String model) =>
    switch (tier) {
      'humanFocus' => 'Human Focus',
      'furryFocus' => 'Furry Focus',
      'standard' when model == 'NAI 4.5 Curated' => 'Quality',
      _ => officialTierLabel(l, tier).split(RegExp(r'[ (（]')).first,
    };

String _presetSummary(
  AppLocalizations l,
  String model,
  String id,
  List<PromptPreset> library,
) {
  final choice = OfficialPromptChoice.forModel(model, id);
  if (choice != null && choice.id != 'none') {
    final tiers = [
      _shortTier(l, choice.positive, model),
      _shortTier(l, choice.negative, model),
    ];
    return '${l.modelPresetOfficial} · ${tiers.join(' + ')}';
  }
  final p = library.where((it) => it.id == id).firstOrNull;
  if (p == null || id == 'none') return l.modelPresetNone;
  return p.isDefault
      ? presetDisplayName(l, p)
      : '${l.modelPresetCustom} · ${presetDisplayName(l, p)}';
}

class _PresetBadge extends StatelessWidget {
  const _PresetBadge(this.label, {this.highlight = false});
  final String label;
  final bool highlight;
  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlight
            ? scheme.primaryContainer.withValues(alpha: .55)
            : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        label,
        style: context.texts.labelSmall!.copyWith(
          color: highlight ? scheme.primary : scheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ModelPresetTabs extends StatefulWidget {
  const _ModelPresetTabs({
    required this.model,
    required this.memory,
    required this.library,
    required this.onModel,
  });
  final String model;
  final Map<String, ModelPresetSlot> memory;
  final List<PromptPreset> library;
  final ValueChanged<String> onModel;
  @override
  State<_ModelPresetTabs> createState() => _ModelPresetTabsState();
}

class _ModelPresetTabsState extends State<_ModelPresetTabs> {
  final _scroll = ScrollController();
  final _selected = GlobalKey();

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final target = _selected.currentContext?.findRenderObject();
    if (mounted && _scroll.hasClients && target != null && target.attached) {
      _scroll.position.ensureVisible(target, alignment: .5);
    }
  });

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_ModelPresetTabs old) {
    super.didUpdateWidget(old);
    if (old.model != widget.model) _reveal();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final l = context.l10n;
    final models = {
      ...presetModelLabels,
      if (!presetModelLabels.containsKey(widget.model))
        widget.model: widget.model,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < models.length * 114;
          final width = compact
              ? 134.0
              : (box.maxWidth - 8 * (models.length - 1)) / models.length;
          final row = Row(
            children: [
              for (final entry in models.entries) ...[
                if (entry.key != models.keys.first) const SizedBox(width: 8),
                SizedBox(
                  key: entry.key == widget.model ? _selected : null,
                  width: width,
                  child: Builder(
                    builder: (context) {
                      final selected = entry.key == widget.model;
                      final summary = _presetSummary(
                        l,
                        entry.key,
                        widget.memory[entry.key]?.activeId ?? 'none',
                        widget.library,
                      );
                      return Semantics(
                        selected: selected,
                        button: true,
                        child: Tooltip(
                          message: '${entry.key} · $summary',
                          child: Material(
                            color: selected
                                ? Color.alphaBlend(
                                    scheme.primary.withValues(alpha: .07),
                                    scheme.surfaceContainerLow,
                                  )
                                : scheme.surfaceContainerLow,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: selected
                                    ? scheme.primary
                                    : scheme.outlineVariant,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: ValueKey('preset-model-${entry.key}'),
                              onTap: () => widget.onModel(entry.key),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            entry.value,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: context.texts.labelLarge!
                                                .copyWith(
                                                  fontWeight: FontWeight.w700,
                                                  color: selected
                                                      ? scheme.primary
                                                      : null,
                                                ),
                                          ),
                                        ),
                                        if (selected)
                                          Icon(
                                            Icons.circle,
                                            size: 6,
                                            color: scheme.primary,
                                          ),
                                      ],
                                    ),
                                    Text(
                                      summary,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.texts.labelSmall!.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          );
          return compact
              ? SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  child: row,
                )
              : row;
        },
      ),
    );
  }
}

class _OfficialPresetCard extends StatefulWidget {
  const _OfficialPresetCard({
    super.key,
    required this.choice,
    required this.displayPreset,
    required this.customActive,
    required this.medium,
    required this.onSelect,
    required this.onCopy,
  });
  final OfficialPromptChoice choice;
  final PromptPreset displayPreset;
  final bool customActive, medium;
  final ValueChanged<String> onSelect;
  final VoidCallback onCopy;
  @override
  State<_OfficialPresetCard> createState() => _OfficialPresetCardState();
}

class _OfficialPresetCardState extends State<_OfficialPresetCard> {
  bool _expanded = false;

  Widget _tiers(BuildContext context, {required bool positive}) {
    final l = context.l10n;
    final c = widget.choice;
    final options = positive
        ? officialPositiveTiers(c.model)
        : officialNegativeTiers(c.model);
    final labels = Wrap(
      spacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          positive ? l.modelPresetQuality : l.modelPresetNegative,
          style: context.texts.labelLarge!.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        _PresetBadge(
          positive
              ? l.officialPositivePosition
              : widget.medium
              ? l.officialMediumNegativePosition
              : l.officialNegativePosition,
        ),
      ],
    );
    final pills = Wrap(
      spacing: 5,
      runSpacing: 5,
      children: [
        for (final tier in options.keys)
          ChoiceChip(
            key: ValueKey('preset-${positive ? 'positive' : 'negative'}-$tier'),
            label: Text(
              officialTierLabel(
                l,
                tier,
                curated: positive && c.model == 'NAI 4.5 Curated',
              ),
            ),
            selected: tier == (positive ? c.positive : c.negative),
            selectedColor: widget.customActive
                ? context.scheme.surfaceContainerHigh
                : context.scheme.primary,
            labelStyle: context.texts.labelMedium!.copyWith(
              color:
                  !widget.customActive &&
                      tier == (positive ? c.positive : c.negative)
                  ? context.scheme.onPrimary
                  : context.scheme.onSurfaceVariant,
            ),
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onSelected: (_) => widget.onSelect(
              OfficialPromptChoice(
                c.model,
                positive ? tier : c.positive,
                positive ? c.negative : tier,
              ).id,
            ),
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 490 ||
            MediaQuery.textScalerOf(context).scale(14) > 18) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [labels, const SizedBox(height: 5), pills],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SizedBox(width: 122, child: labels),
            ),
            Expanded(child: pills),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final l = context.l10n;
    final preset = widget.displayPreset;
    final title = Wrap(
      spacing: 7,
      runSpacing: 3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '${l.modelPresetOfficial} · ${widget.choice.model}',
          style: context.texts.titleSmall!.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        _PresetBadge(
          widget.customActive
              ? l.modelPresetUsingCustom
              : preset.id == 'none'
              ? l.modelPresetIdle
              : l.modelPresetEnabled,
          highlight: !widget.customActive,
        ),
      ],
    );
    final actions = Wrap(
      spacing: 3,
      children: [
        TextButton.icon(
          key: const ValueKey('preset-view-full'),
          onPressed: () => setState(() => _expanded = !_expanded),
          icon: Icon(
            _expanded
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            size: 16,
          ),
          label: Text(_expanded ? l.collapse : l.modelPresetView),
        ),
        TextButton.icon(
          key: const ValueKey('preset-copy-official'),
          onPressed: widget.onCopy,
          icon: const Icon(Icons.copy_outlined, size: 16),
          label: Text(l.modelPresetCopy),
        ),
      ],
    );
    final lines = [
      if (preset.positive.isNotEmpty) '+ ${preset.positive}',
      if (preset.negative.isNotEmpty) '− ${preset.negative}',
    ];
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: widget.customActive ? scheme.outlineVariant : scheme.primary,
          width: 1.3,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) =>
                box.maxWidth > 590 &&
                    MediaQuery.textScalerOf(context).scale(14) < 18
                ? Row(
                    children: [
                      Expanded(child: title),
                      actions,
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [title, actions],
                  ),
          ),
          const SizedBox(height: 7),
          _tiers(context, positive: true),
          const SizedBox(height: 9),
          _tiers(context, positive: false),
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (lines.isEmpty)
                    Text(
                      widget.customActive
                          ? l.modelPresetNone
                          : l.modelPresetOriginal,
                      style: context.texts.bodySmall,
                    ),
                  for (final line in lines)
                    if (_expanded)
                      SelectableText(line, style: mono(context, size: 12))
                    else
                      Text(
                        line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: mono(context, size: 12),
                      ),
                  if (widget.medium)
                    Text(l.modelPresetMedium, style: context.texts.labelSmall),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
