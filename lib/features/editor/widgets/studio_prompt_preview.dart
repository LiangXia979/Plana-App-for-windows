part of '../prompt_studio.dart';

/// Read-only snapshot. Main captions and character captions are distinct fields
/// in the protocol, so each gets its own copy action.
class _StudioPromptPreview extends StatelessWidget {
  const _StudioPromptPreview({
    required this.canvas,
    required this.raw,
    required this.sent,
    required this.prompts,
    required this.preset,
  });

  final String canvas;
  final GenerateState raw, sent;
  final RequestPrompts prompts;
  final PromptPreset? preset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l = context.l10n;
    final model = sent.params.isNaiMedium
        ? nai5FullMediumLabel
        : sent.params.model;
    return Dialog(
      key: const ValueKey('studio-preview-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      clipBehavior: Clip.antiAlias,
      backgroundColor: colors.surface,
      child: SizedBox(
        width: 740,
        height: 630,
        child: DefaultTabController(
          length: 2,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.studioPreview,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${canvasDisplayName(l, canvas)}  /  $model',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('studio-preview-close'),
                      tooltip: l.close,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              TabBar(
                tabs: [
                  Tab(text: l.studioFinal),
                  Tab(
                    key: const ValueKey('studio-preview-sources'),
                    text: l.studioSources,
                  ),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _list('final', _finalText(context)),
                    _list('sources', _sources(context)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(String key, List<Widget> items) => ListView.separated(
    key: PageStorageKey('studio-preview-$key-list'),
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
    itemCount: items.length,
    itemBuilder: (_, i) => items[i],
    separatorBuilder: (_, _) => const SizedBox(height: 12),
  );

  List<Widget> _finalText(BuildContext context) {
    final l = context.l10n;
    return [
      _caption(context, 'positive', l.desktopPositivePrompt, prompts.positive),
      if (sent.params.isNaiMedium) _note(context, l.studioFixedNegative),
      _caption(
        context,
        'negative',
        l.studioNegative,
        prompts.negative,
        negative: true,
      ),
      for (final c in prompts.characters)
        _section(
          context,
          'character-${c.source.id}',
          '${l.refCharacter} · ${promptCharacterName(l, c.source)}',
          c.positive,
          c.negative,
        ),
    ];
  }

  List<Widget> _sources(BuildContext context) {
    final l = context.l10n;
    final medium = sent.params.isNaiMedium;
    final p = preset;
    final ignored = [
      for (final s in raw.sections)
        if (!s.enabled) promptSectionName(l, s),
      for (final c in raw.characters)
        if (!prompts.characters.any((item) => item.source.id == c.id))
          '${l.refCharacter} · ${promptCharacterName(l, c)}',
    ];
    // composeSections records cleaned, enabled rows in actual request order.
    // With no sections the main caption is already the whole input.
    final rows = raw.sections.isEmpty
        ? [
            PromptSection(
              id: kMainSectionId,
              name: l.sectionMain,
              positive: sent.prompt,
              negative: sent.negativePrompt,
            ),
          ]
        : sent.composedSections;
    return [
      _note(context, l.studioSourceOrder),
      if (medium) _note(context, l.studioFixedNegative),
      if (prompts.addedBackground) _note(context, l.studioAutoBackground),
      if (prompts.addedText) _note(context, l.studioAutoText),
      if (ignored.isNotEmpty)
        _note(
          context,
          '${l.studioNotSent} · ${ignored.join('、')}',
          icon: Icons.visibility_off_outlined,
        ),
      if (p != null &&
          (p.positive.isNotEmpty || !medium && p.negative.isNotEmpty))
        _section(
          context,
          'preset',
          '${l.promptPresets} · ${presetDisplayName(l, p)}',
          p.positive,
          medium ? '' : p.negative,
          positiveLabel: p.suffixPositive
              ? l.studioPresetTail
              : l.studioPresetHead,
          negativeLabel: l.studioPresetNegative,
        )
      else
        _note(
          context,
          '${l.promptPresets} · ${l.presetNone}',
          icon: Icons.tune,
        ),
      for (final row in rows)
        if (row.positive.isNotEmpty || !medium && row.negative.isNotEmpty)
          _section(
            context,
            'source-${row.id}',
            promptSectionName(l, row),
            row.positive,
            medium ? '' : row.negative,
          ),
    ];
  }

  Widget _note(
    BuildContext context,
    String text, {
    IconData icon = Icons.info_outline,
  }) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _section(
    BuildContext context,
    String key,
    String name,
    String pos,
    String neg, {
    String? positiveLabel,
    String? negativeLabel,
  }) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Text(
            name,
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        if (pos.isNotEmpty)
          _caption(
            context,
            '$key-positive',
            positiveLabel ?? l.positiveShort,
            pos,
          ),
        if (pos.isNotEmpty && neg.isNotEmpty) const SizedBox(height: 6),
        if (neg.isNotEmpty)
          _caption(
            context,
            '$key-negative',
            negativeLabel ?? l.negativeShort,
            neg,
            negative: true,
          ),
      ],
    );
  }

  Widget _caption(
    BuildContext context,
    String id,
    String title,
    String text, {
    bool negative = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tone = negative ? colors.error : colors.primary;
    return Container(
      // SelectableText owns a Scrollable even when it fits its content.
      // Keep it from restoring or overwriting the enclosing tab's offset.
      key: PageStorageKey('studio-preview-caption-$id'),
      padding: const EdgeInsets.fromLTRB(14, 6, 10, 13),
      decoration: BoxDecoration(
        color: Color.alphaBlend(tone.withValues(alpha: .045), colors.surface),
        border: Border.all(color: tone.withValues(alpha: .18)),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.circle, size: 8, color: tone),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                key: ValueKey('studio-preview-copy-$id'),
                icon: const Icon(Icons.copy_outlined, size: 17),
                visualDensity: VisualDensity.compact,
                tooltip: context.l10n.copy,
                onPressed: text.isEmpty
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: text));
                        if (context.mounted) {
                          hintSnack(
                            context,
                            context.l10n.copied,
                            atBottom: true,
                          );
                        }
                      },
              ),
            ],
          ),
          SelectableText(
            text.isEmpty ? context.l10n.emptyParen : text,
            key: ValueKey('studio-preview-$id'),
            scrollPhysics: const NeverScrollableScrollPhysics(),
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
          ),
        ],
      ),
    );
  }
}
