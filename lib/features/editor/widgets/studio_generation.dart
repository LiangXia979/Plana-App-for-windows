part of '../prompt_studio.dart';

GenerateState _studioJob(GenerateState raw, GenModuleSettings? settings) =>
    withoutInpaintReferences(
      stripHiddenModules(raw, settings ?? const GenModuleSettings()),
    );

GallerySaveTarget _studioDestination(WidgetRef ref, CanvasDraft canvas) {
  if (ref.read(temporaryOptionsProvider).canvases.contains(canvas.id)) {
    return GallerySaveTarget.temporary(canvas.id, canvas.name);
  }
  final library = ref.read(desktopLibraryProvider);
  return library.automatic
      ? library.capture(DateTime.now())
      : ref.read(permanentGallerySaveTargetProvider);
}

class _StudioGenerateActions extends ConsumerWidget {
  const _StudioGenerateActions({
    required this.window,
    required this.compact,
    required this.canvas,
    required this.busy,
    required this.jobId,
    required this.onGenerate,
  });
  final bool window, compact, busy;
  final String canvas;
  final String? jobId;
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final returns = ref.watch(
      themeSettingsProvider.select((s) => s.studioReturns(window)),
    );
    final behavior = returns ? l.studioReturn : l.studioStay;
    final icon = returns ? Icons.open_in_new : Icons.push_pin_outlined;
    final sent = _studioJob(
      ref.watch(generateProvider),
      ref.watch(genModulesProvider).value,
    );
    final size = billedGenerationSize(sent);
    final p = sent.params;
    final fee = ref.watch(vibeEncodeFeeProvider(vibeEncodeFeeKey(sent))).value;
    final cost =
        estimateCost(
          sent,
          isOpus: ref.watch(generationOpusProvider),
          v5Charged: ref.watch(v5ChargedProvider),
        ) +
        (fee ?? 0);
    final quote = ref.watch(botImagePriceProvider(p.model));
    final estimate = quote?.yuan != null
        ? formatRelayPrice(quote!.yuan!, l)
        : quote?.statusLabel(l) ??
              (isModalModel(p.model)
                  ? l.studioBilling
                  : fee == null
                  ? '…'
                  : cost == 0
                  ? l.free
                  : '$cost Anlas');
    final details = [
      '$canvas · ${p.model}',
      '${size.w} × ${size.h} · ${l.stepsN(p.activeSteps)} · ${l.imagesN(p.effectiveBatch)}',
      '${l.estimatedSpend} · $estimate',
      if (ref.watch(desktopShortcutsProvider)[DesktopCommand.generate] case final key?)
        shortcutLabel(key),
    ].join('\n');
    final progress = busy
        ? ref.watch(
            generationProvider.select(
              (pool) =>
                  pool.jobs.where((j) => j.id == jobId).firstOrNull?.progress,
            ),
          )
        : null;
    void toggle() => ref
        .read(themeSettingsProvider.notifier)
        .patch((s) => s.withStudioReturn(window, !returns));
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message:
              '$behavior · ${l.studioSwitchReturn}\n${window ? l.studioWindowReturnHint : l.studioPageReturnHint}',
          child: TextButton(
            key: const ValueKey('studio-return-toggle'),
            onPressed: toggle,
            style: TextButton.styleFrom(
              backgroundColor: scheme.primary.withValues(alpha: .08),
              minimumSize: const Size(32, 30),
              padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16),
                if (!compact) ...[const SizedBox(width: 5), Text(behavior)],
              ],
            ),
          ),
        ),
        const SizedBox(width: 7),
        Tooltip(
          message: details,
          child: FilledButton(
            key: const ValueKey('studio-generate'),
            onPressed: busy ? null : onGenerate,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 33),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      value: progress,
                      strokeWidth: 2,
                    ),
                  )
                else
                  const Icon(Icons.auto_awesome, size: 17),
                const SizedBox(width: 6),
                Text(
                  progress == null
                      ? l.generate
                      : '${(progress * 100).round()}%',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// Page routes are disposed on return to Create. Hold only the last location
// per canvas, never prompt text, controllers, undo queues or image data.
final _studioPositions = Provider((ref) => <String, _StudioBookmark>{});
typedef _PanePosition = ({double scroll, TextSelection selection});

double _offsetOf(ScrollController scroll) =>
    scroll.hasClients ? scroll.offset : 0;

void _restoreOffset(ScrollController scroll, double offset) {
  if (!scroll.hasClients || !scroll.position.hasContentDimensions) return;
  scroll.jumpTo(offset.clamp(0.0, scroll.position.maxScrollExtent));
}

class _StudioBookmark {
  _StudioBookmark.capture(_PromptStudioState s)
    : source = (charId: s.widget.charId, sectionId: s.widget.sectionId),
      target = s._target,
      block = s._block,
      positive = s._positive,
      layout = s._layout,
      split = s._splitFraction,
      outline = _offsetOf(s._outlineScroll),
      panes = {
        for (final entry in s._paneKeys.entries)
          if (entry.value.currentState case final pane?)
            entry.key: (
              scroll: _offsetOf(pane._scroll),
              selection: pane._controller.selection,
            ),
      };

  final _Target source, target;
  final String? block;
  final bool positive;
  final _StudioLayout layout;
  final double split, outline;
  final Map<bool, _PanePosition> panes;

  bool matches(_Target requested, String? fold, GenerateState gen) =>
      (requested == source || requested == target) &&
      (fold == null || fold == block) &&
      (target.charId == null ||
          gen.characters.any((c) => c.id == target.charId)) &&
      (target.sectionId == null ||
          gen.sections.any((s) => s.id == target.sectionId));

  void restore(_PromptStudioState s) {
    _restoreOffset(s._outlineScroll, outline);
    for (final entry in panes.entries) {
      final pane = s._paneKeys[entry.key]?.currentState;
      if (pane == null) continue;
      final text = pane._controller.text;
      final selection = entry.value.selection;
      if (selection.isValid && selection.end <= text.length) {
        pane._controller.selection = selection;
      }
      if (s._positive == entry.key &&
          selection.isValid &&
          !pane.widget.settings.chipMode) {
        pane._focus.requestFocus();
      }
      _restoreOffset(pane._scroll, entry.value.scroll);
    }
  }
}
