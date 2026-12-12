part of 'desktop_workspace.dart';

class _DesktopControls extends ConsumerStatefulWidget {
  const _DesktopControls({
    required this.canvasTabsKey,
    required this.collapseButton,
  });
  final GlobalKey<DesktopCanvasTabsState> canvasTabsKey;
  final Widget collapseButton;

  @override
  ConsumerState<_DesktopControls> createState() => _DesktopControlsState();
}

class _DesktopControlsState extends ConsumerState<_DesktopControls> {
  final _scroll = ScrollController(debugLabel: 'Desktop controls');
  final _parameters = GlobalKey<_DesktopParametersState>();
  final _prompt = GlobalKey();
  final _modules = {for (final module in GenModule.values) module: GlobalKey()};
  int? _scheduledImg2ImgReveal;

  void _reveal(GlobalKey key) {
    final target = key.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: Motion.medium,
        curve: Motion.standard,
      ),
    );
  }

  void _scheduleImg2ImgReveal(int request) {
    if (_scheduledImg2ImgReveal == request) return;
    _scheduledImg2ImgReveal = request;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _reveal(_modules[GenModule.img2img]!);
      ref.read(desktopImg2ImgRevealProvider.notifier).handled(request);
    });
  }

  Widget _jumpMenu(List<GenModule> modules, bool inpaint) {
    final l = context.l10n;
    PopupMenuItem<GlobalKey> item(GlobalKey key, IconData icon, String label) =>
        PopupMenuItem(
          value: key,
          height: 40,
          child: Row(
            children: [
              Icon(icon, size: 18, color: context.scheme.primary),
              const SizedBox(width: 10),
              Flexible(child: Text(label)),
            ],
          ),
        );

    return PopupMenuButton<GlobalKey>(
      key: const ValueKey('desktop-controls-jump'),
      tooltip: l.desktopJumpToModule,
      icon: const Icon(Icons.format_list_bulleted_rounded, size: 19),
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      onSelected: _reveal,
      itemBuilder: (_) => [
        item(_prompt, Icons.subject, l.prompt),
        for (final module in modules)
          item(
            _modules[module]!,
            module == GenModule.img2img && inpaint
                ? Icons.brush_outlined
                : genModuleDef(module).icon,
            switch (module) {
              GenModule.img2img when inpaint => l.inpaint,
              GenModule.character => l.characterPrompts,
              GenModule.animaNl ||
              GenModule.kreaPrompt => l.desktopNaturalLanguage,
              GenModule.kreaStyleRef => l.desktopStyleReference,
              GenModule.hires => l.redrawUpscale,
              _ => genModuleLabel(l, genModuleDef(module)),
            },
          ),
        item(_parameters, Icons.tune_rounded, l.generationSettings),
      ],
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (model, inpaint) = ref.watch(
      generateProvider.select((s) => (s.params.model, s.inpaint != null)),
    );
    final reveal = ref.watch(desktopImg2ImgRevealProvider);
    if (reveal != null) _scheduleImg2ImgReveal(reveal);
    final settings =
        ref.watch(genModulesProvider).value ?? const GenModuleSettings();
    final modules = settings.visibleFor(model);
    // Keep the desktop default, but never undo a custom module order.
    if (listEquals(
          settings.orderOf(GenProvider.nai),
          kDefaultOrderByProvider[GenProvider.nai],
        ) &&
        modules.remove(GenModule.img2img)) {
      modules.insert(
        modules.indexOf(GenModule.character) + 1,
        GenModule.img2img,
      );
    }
    return Material(
      color: context.scheme.surfaceContainerLow,
      child: Column(
        children: [
          DesktopCanvasTabs(
            key: widget.canvasTabsKey,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(width: 36, child: _jumpMenu(modules, inpaint)),
                widget.collapseButton,
              ],
            ),
          ),
          Divider(
            key: const ValueKey('desktop-canvas-bar-divider'),
            height: 1,
            thickness: 1,
            color: context.scheme.outlineVariant.withValues(alpha: .65),
          ),
          const GenerateTopBar(),
          Expanded(
            child: Scrollbar(
              key: const ValueKey('desktop-controls-scrollbar'),
              controller: _scroll,
              thumbVisibility: true,
              interactive: true,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                // There are only a handful of modules, but their heights differ
                // greatly. Lay them out together so thumb dragging never uses
                // a lazy list's changing estimate of the total content height.
                child: SingleChildScrollView(
                  key: const PageStorageKey('desktop-controls-scroll'),
                  controller: _scroll,
                  primary: false,
                  padding: const EdgeInsets.fromLTRB(12, 3, 12, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _DesktopPrompt(key: _prompt),
                      const SizedBox(height: 4),
                      for (final module in modules) ...[
                        KeyedSubtree(
                          key: ValueKey('desktop-module-${module.name}'),
                          child: KeyedSubtree(
                            key: _modules[module],
                            child: buildGenerateModuleCard(module, null),
                          ),
                        ),
                        const SizedBox(height: 4),
                      ],
                      const SizedBox(height: 4),
                      _DesktopParameters(key: _parameters),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          BottomActionBar(
            desktop: true,
            onSettingTap: (target) => _parameters.currentState?.reveal(target),
          ),
        ],
      ),
    );
  }
}
