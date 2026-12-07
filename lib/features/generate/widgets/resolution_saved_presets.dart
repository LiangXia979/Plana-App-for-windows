part of 'resolution_sheet.dart';

enum _SizeFilter {
  all,
  portrait,
  landscape,
  square,
  free;

  bool matches(ResPreset p) => switch (this) {
    _SizeFilter.all => true,
    _SizeFilter.portrait => p.width < p.height,
    _SizeFilter.landscape => p.width > p.height,
    _SizeFilter.square => p.width == p.height,
    _SizeFilter.free => classifyPixels(p.width, p.height) == PixelTier.free,
  };

  String label(AppLocalizations l) => switch (this) {
    _SizeFilter.all => l.all,
    _SizeFilter.portrait => l.sizePortrait,
    _SizeFilter.landscape => l.sizeLandscape,
    _SizeFilter.square => l.sizeSquare,
    _SizeFilter.free => l.free,
  };
}

class _SizeFilterBar extends StatelessWidget {
  const _SizeFilterBar({
    required this.counts,
    required this.selected,
    required this.controller,
    required this.onChanged,
  });
  final Map<_SizeFilter, int> counts;
  final _SizeFilter selected;
  final ScrollController controller;
  final ValueChanged<_SizeFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return Listener(
      onPointerSignal: (event) =>
          scrollHorizontallyWithWheel(event, controller),
      child: HorizontalScrollStrip(
        controller: controller,
        showTrack: false,
        child: Row(
          spacing: 4,
          children: [
            for (final entry in counts.entries)
              Semantics(
                selected: entry.key == selected,
                child: TextButton(
                  key: ValueKey('resolution-filter-${entry.key.name}'),
                  onPressed: () => onChanged(entry.key),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 26),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    textStyle: context.texts.labelSmall,
                    backgroundColor: entry.key == selected
                        ? scheme.primaryContainer
                        : null,
                    foregroundColor: entry.key == selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                    side: BorderSide(
                      color: entry.key == selected
                          ? scheme.primary
                          : scheme.outlineVariant,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 3,
                    children: [
                      if (entry.key == _SizeFilter.free)
                        const Icon(
                          Icons.circle,
                          size: 5,
                          color: FixedSemantic.ok,
                        ),
                      Text('${entry.key.label(context.l10n)} ${entry.value}'),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RatioOutline extends StatelessWidget {
  const _RatioOutline({
    required this.width,
    required this.height,
    required this.size,
    required this.color,
  });
  final int width, height;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ratio = width / height;
    return SizedBox.square(
      dimension: size,
      child: Center(
        child: AnimatedContainer(
          duration: Motion.fast,
          width: ratio < 1 ? size * ratio : size,
          height: ratio > 1 ? size / ratio : size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size / 9),
            border: Border.all(color: color, width: size < 32 ? 1.5 : 2),
          ),
        ),
      ),
    );
  }
}

enum _PresetAction {
  rename,
  pin,
  delete;

  String label(AppLocalizations l, bool pinned) => switch (this) {
    _PresetAction.rename => l.rename,
    _PresetAction.pin => pinned ? l.unpinUi : l.pinUi,
    _PresetAction.delete => l.delete,
  };

  IconData icon(bool pinned) => switch (this) {
    _PresetAction.rename => Icons.edit_outlined,
    _PresetAction.pin => pinned ? Icons.push_pin : Icons.push_pin_outlined,
    _PresetAction.delete => Icons.delete_outline,
  };
}

class _SavedResolutionCard extends StatefulWidget {
  const _SavedResolutionCard({
    super.key,
    required this.preset,
    required this.selected,
    required this.compact,
    required this.desktop,
    required this.onApply,
    required this.onRename,
    required this.onPin,
    required this.onRemove,
  });
  final ResPreset preset;
  final bool selected, compact, desktop;
  final VoidCallback onApply, onPin, onRemove;
  final ValueChanged<String> onRename;

  @override
  State<_SavedResolutionCard> createState() => _SavedResolutionCardState();
}

class _SavedResolutionCardState extends State<_SavedResolutionCard> {
  bool _editing = false;
  bool _hovered = false;

  void _act(_PresetAction action) {
    switch (action) {
      case _PresetAction.rename:
        setState(() => _editing = true);
      case _PresetAction.pin:
        widget.onPin();
      case _PresetAction.delete:
        widget.onRemove();
    }
  }

  void _finishName(String? value) {
    setState(() => _editing = false);
    if (value != null) widget.onRename(value);
  }

  Future<void> _menu(Offset position) async {
    final pinned = widget.preset.pinned;
    final action = await showDesktopPointerMenu<_PresetAction>(
      context,
      position,
      items: [
        for (final action in _PresetAction.values)
          PopupMenuItem(
            value: action,
            child: Row(
              spacing: 10,
              children: [
                Icon(action.icon(pinned), size: 17),
                Text(action.label(context.l10n, pinned)),
              ],
            ),
          ),
      ],
    );
    if (mounted && action != null) _act(action);
  }

  Widget _title(BuildContext context) {
    final p = widget.preset;
    final autoName = resAutoName(p.width, p.height);
    final name = p.name == autoName
        ? _sizeLabel(context.l10n, autoName)
        : p.name;
    if (_editing) {
      return _PresetNameField(
        name: p.name == autoName ? '' : p.name,
        hint: _sizeLabel(context.l10n, autoName),
        onDone: _finishName,
      );
    }
    return Tooltip(
      message: name,
      child: Row(
        mainAxisAlignment: widget.compact
            ? MainAxisAlignment.start
            : MainAxisAlignment.center,
        children: [
          if (p.pinned)
            Icon(Icons.push_pin, size: 12, color: context.scheme.primary),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodySmall!.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _compactCard(BuildContext context) {
    final p = widget.preset;
    final scheme = context.scheme;
    final tier = classifyPixels(p.width, p.height);
    final (color, tierLabel) = switch (tier) {
      PixelTier.free => (FixedSemantic.ok, context.l10n.free),
      PixelTier.paid => (scheme.primary, context.l10n.createSizePaid),
      PixelTier.over => (scheme.error, context.l10n.createSizeOverLimit),
    };
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: widget.selected
            ? scheme.secondaryContainer
            : scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: widget.selected
              ? BorderSide(color: scheme.primary, width: 1.5)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            InkWell(
              onTap: _editing || tier == PixelTier.over ? null : widget.onApply,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Row(
                  spacing: 7,
                  children: [
                    _RatioOutline(
                      width: p.width,
                      height: p.height,
                      size: 22,
                      color: widget.selected ? scheme.primary : scheme.outline,
                    ),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _title(context),
                          const SizedBox(height: 2),
                          Row(
                            spacing: 3,
                            children: [
                              Tooltip(
                                message: tierLabel,
                                child: Icon(
                                  Icons.circle,
                                  size: 5,
                                  color: color,
                                ),
                              ),
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    '${formatAspectRatio(p.width, p.height)} · ${p.width}×${p.height}',
                                    maxLines: 1,
                                    style: mono(
                                      context,
                                      size: 10,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_hovered && !_editing)
              PositionedDirectional(
                top: 1,
                end: 1,
                child: Material(
                  color: scheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final action in [
                        _PresetAction.pin,
                        _PresetAction.rename,
                        _PresetAction.delete,
                      ])
                        IconButton(
                          tooltip: action.label(context.l10n, p.pinned),
                          constraints: const BoxConstraints.tightFor(
                            width: 24,
                            height: 24,
                          ),
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _act(action),
                          icon: Icon(action.icon(p.pinned), size: 15),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onSecondaryTapUp: _editing ? null : (event) => _menu(event.globalPosition),
    onLongPressStart: _editing
        ? null
        : (event) {
            if (widget.desktop) {
              _menu(event.globalPosition);
            } else {
              widget.onRemove();
            }
          },
    child: widget.compact
        ? _compactCard(context)
        : _PresetCard(
            preset: _asSize(widget.preset),
            selected: widget.selected,
            onTap: _editing ? null : widget.onApply,
            onRemove: widget.onRemove,
            title: _title(context),
          ),
  );
}

class _PresetNameField extends StatefulWidget {
  const _PresetNameField({
    required this.name,
    required this.hint,
    required this.onDone,
  });
  final String name, hint;
  final ValueChanged<String?> onDone;
  @override
  State<_PresetNameField> createState() => _PresetNameFieldState();
}

class _PresetNameFieldState extends State<_PresetNameField> {
  late final _controller = TextEditingController(text: widget.name);
  final _focus = FocusNode();
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (!_focus.hasFocus) _finish(_controller.text);
  }

  void _finish(String? value) {
    if (_finished) return;
    _finished = true;
    widget.onDone(value);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () => _finish(null),
    },
    child: TextField(
      key: const ValueKey('resolution-preset-name'),
      autofocus: true,
      focusNode: _focus,
      controller: _controller,
      style: context.texts.bodySmall,
      maxLines: 1,
      textInputAction: TextInputAction.done,
      onSubmitted: _finish,
      onTapOutside: (_) => _finish(_controller.text),
      decoration: InputDecoration(
        isDense: true,
        hintText: widget.hint,
        contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      ),
    ),
  );
}
