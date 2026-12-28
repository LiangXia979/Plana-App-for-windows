part of 'image_annotation.dart';

const _colors = [
  Color(0xffe52c36),
  Color(0xffff8722),
  Color(0xffffcf25),
  Color(0xff079962),
  Color(0xff2077f0),
  Color(0xff8553e1),
  Color(0xff17151c),
  Colors.white,
];

/// Keep the toolbar within reach on resize and when moving between monitors.
class _ToolPosition extends SingleChildLayoutDelegate {
  _ToolPosition(this.offset) : super(relayout: offset);
  final ValueNotifier<Offset> offset;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.max(0, constraints.maxWidth - 16),
          math.max(0, constraints.maxHeight - 16),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = (size.width - childSize.width) / 2 + offset.value.dx;
    final top = size.height - childSize.height - 14 + offset.value.dy;
    return Offset(
      left.clamp(8.0, math.max(8.0, size.width - childSize.width - 8)),
      top.clamp(8.0, math.max(8.0, size.height - childSize.height - 8)),
    );
  }

  @override
  bool shouldRelayout(_ToolPosition oldDelegate) =>
      offset != oldDelegate.offset;
}

class _EraserIcon extends StatelessWidget {
  const _EraserIcon();

  @override
  Widget build(BuildContext context) {
    final color =
        IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    return Transform.rotate(
      angle: -math.pi / 4,
      child: Container(
        width: 19,
        height: 12,
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 1.8),
          borderRadius: BorderRadius.circular(3.5),
        ),
        alignment: const Alignment(-.25, 0),
        child: ColoredBox(
          color: color,
          child: const SizedBox(width: 1.7, height: 10),
        ),
      ),
    );
  }
}

extension _Toolbar on _EditorState {
  Widget _header(Size view, bool compact) {
    final l = context.l10n;
    final center = view.center(Offset.zero);
    final text = Theme.of(context).textTheme;
    Widget button(
      String name,
      String label,
      IconData icon,
      VoidCallback? action,
    ) => IconButton(
      key: ValueKey('annotation-$name'),
      onPressed: action,
      tooltip: label,
      color: Colors.white,
      disabledColor: Colors.white38,
      iconSize: 20,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon),
    );

    return Row(
      children: [
        Expanded(
          child: Text(
            compact
                ? l.assistantMarkupTitle
                : '${l.assistantMarkupTitle}    ·    ${_original.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.titleSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (view.width >= 850)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              l.assistantMarkupHint,
              style: text.bodySmall?.copyWith(color: Colors.white),
            ),
          ),
        if (_selected != null) ...[
          if (_marks[_selected!].tool.label)
            button(
              'edit',
              l.assistantMarkupEdit,
              Icons.edit_outlined,
              _editSelected,
            ),
          button('delete', l.delete, Icons.delete_outline_rounded, _delete),
        ],
        button(
          'restore',
          l.assistantMarkupReset,
          Icons.restart_alt_rounded,
          _saved.isEmpty || _busy ? null : _clearMarks,
        ),
        const SizedBox(width: 6),
        button(
          'out',
          l.assistantMarkupZoomOut,
          Icons.remove_rounded,
          _zoom <= 1 ? null : () => _zoomAt(view, center, _zoom / 1.25),
        ),
        SizedBox(
          width: 58,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${(_zoom * 100).round()}%',
              style: text.labelLarge?.copyWith(color: Colors.white),
            ),
          ),
        ),
        button(
          'in',
          l.assistantMarkupZoomIn,
          Icons.add_rounded,
          _zoom >= 16 ? null : () => _zoomAt(view, center, _zoom * 1.25),
        ),
        button(
          'fit',
          l.desktopFitToWindow,
          Icons.fit_screen_rounded,
          () => _zoomAt(view, center, 1),
        ),
      ],
    );
  }

  Widget _toolbar(bool compact) {
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final active = _image != null && !_busy;

    Widget button(
      String name,
      String label,
      Widget icon,
      VoidCallback? onTap, {
      bool selected = false,
    }) => SizedBox.square(
      dimension: 39,
      child: IconButton(
        key: ValueKey('annotation-$name'),
        tooltip: label,
        padding: EdgeInsets.zero,
        onPressed: onTap,
        style: IconButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          backgroundColor: selected ? colors.primaryContainer : null,
          foregroundColor: selected
              ? colors.onPrimaryContainer
              : colors.onSurface,
        ),
        isSelected: selected,
        iconSize: 21,
        icon: icon,
      ),
    );

    Widget tool(_Tool value, String label, Widget icon) => button(
      value.name,
      label,
      icon,
      active ? () => _choose(value) : null,
      selected: _tool == value,
    );

    final grip = Tooltip(
      message: l.assistantMarkupGrip,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: GestureDetector(
          key: const ValueKey('annotation-grip'),
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) {
            _toolbarOffset.value += d.delta;
          },
          child: SizedBox(
            width: 28,
            height: 38,
            child: Icon(
              Icons.drag_indicator_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
    final tools = [
      grip,
      tool(
        _Tool.select,
        l.assistantMarkupMove,
        const Icon(Icons.near_me_outlined),
      ),
      tool(_Tool.pen, l.draw, const Icon(Icons.gesture_rounded)),
      tool(_Tool.text, l.assistantMarkupText, const Icon(Icons.title_rounded)),
      _shapes(active),
      tool(
        _Tool.comment,
        l.assistantMarkupNote,
        const Icon(Icons.add_comment_outlined),
      ),
      _palette(active),
      tool(_Tool.eraser, l.assistantMarkupErase, const _EraserIcon()),
    ];
    final actions = [
      button(
        'undo',
        l.undo,
        const Icon(Icons.undo_rounded),
        active && _index > 0 ? () => _step(-1) : null,
      ),
      button(
        'redo',
        l.studioRedo,
        const Icon(Icons.redo_rounded),
        active && _index < _history.length - 1 ? () => _step(1) : null,
      ),
      const SizedBox(width: 6),
      FilledButton(
        key: const ValueKey('annotation-save'),
        onPressed: active && _dirty ? _save : null,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          minimumSize: const Size(64, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: _saving
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(widget.asCopy ? l.assistantMarkupNewCopy : l.save),
      ),
      const SizedBox(width: 3),
      button(
        'close',
        l.close,
        const Icon(Icons.close_rounded),
        _saving ? null : _close,
      ),
    ];
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Material(
        key: const ValueKey('annotation-toolbar'),
        color: colors.surfaceContainerLowest,
        elevation: 8,
        shadowColor: Colors.black54,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: colors.outlineVariant.withValues(alpha: .65)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 6, 6),
          child: compact
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(mainAxisSize: MainAxisSize.min, children: tools),
                    const SizedBox(height: 5),
                    Row(mainAxisSize: MainAxisSize.min, children: actions),
                  ],
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ...tools,
                    SizedBox(
                      width: 16,
                      height: 24,
                      child: VerticalDivider(color: colors.outlineVariant),
                    ),
                    ...actions,
                  ],
                ),
        ),
      ),
    );
  }

  Widget _shapes(bool enabled) {
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final options = {
      _Tool.arrow: (l.assistantMarkupArrow, Icons.north_east_rounded),
      _Tool.rectangle: (l.assistantMarkupRectangle, Icons.crop_square_rounded),
      _Tool.ellipse: (l.assistantMarkupOval, Icons.circle_outlined),
      _Tool.line: (l.assistantMarkupLine, Icons.remove_rounded),
    };
    return MenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        for (final MapEntry(key: kind, value: (name, icon)) in options.entries)
          MenuItemButton(
            key: ValueKey('annotation-${kind.name}'),
            leadingIcon: Icon(icon, size: 20),
            trailingIcon: _tool == kind
                ? const Icon(Icons.check, size: 17)
                : null,
            onPressed: () => _choose(kind),
            child: Text(name),
          ),
      ],
      builder: (_, controller, _) => SizedBox.square(
        dimension: 39,
        child: IconButton(
          key: const ValueKey('annotation-shapes'),
          tooltip: l.assistantMarkupShapes,
          style: IconButton.styleFrom(
            padding: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
            backgroundColor: _tool.shape ? colors.primaryContainer : null,
            foregroundColor: _tool.shape
                ? colors.onPrimaryContainer
                : colors.onSurface,
          ),
          onPressed: enabled
              ? () => controller.isOpen ? controller.close() : controller.open()
              : null,
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(
                _tool.shape ? options[_shape]!.$2 : Icons.category_outlined,
                size: 21,
              ),
              const Positioned(
                right: -6,
                bottom: -4,
                child: Icon(Icons.arrow_drop_down, size: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _palette(bool enabled) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return MenuAnchor(
      consumeOutsideTap: true,
      style: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
        backgroundColor: WidgetStatePropertyAll(colors.surfaceContainerLowest),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
      menuChildren: [
        Text(l.censorColorShort, style: theme.textTheme.labelMedium),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, color) in _colors.indexed)
              SizedBox.square(
                dimension: 32,
                child: IconButton(
                  key: ValueKey('annotation-color-$i'),
                  onPressed: () => _style(color: color),
                  padding: EdgeInsets.zero,
                  icon: DecoratedBox(
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.black12),
                    ),
                    child: SizedBox.square(
                      dimension: 23,
                      child: color == _color
                          ? Icon(
                              Icons.check_rounded,
                              size: 17,
                              color: color.computeLuminance() > .32
                                  ? Colors.black
                                  : Colors.white,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(l.penSize, style: theme.textTheme.labelMedium),
        const SizedBox(height: 5),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, weight) in const [.6, 1.0, 1.6, 2.5].indexed)
              SizedBox(
                width: 64,
                height: 34,
                child: IconButton(
                  key: ValueKey('annotation-width-$i'),
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                    backgroundColor: (_weight - weight).abs() < .01
                        ? colors.primaryContainer
                        : null,
                  ),
                  onPressed: () => _style(weight: weight),
                  icon: Container(
                    width: 46,
                    height: weight * 3.6,
                    decoration: BoxDecoration(
                      color: colors.onSurface,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
      builder: (_, controller, _) => SizedBox.square(
        dimension: 39,
        child: IconButton(
          key: const ValueKey('annotation-palette'),
          tooltip: '${l.censorColorShort} · ${l.penSize}',
          onPressed: enabled
              ? () => controller.isOpen ? controller.close() : controller.open()
              : null,
          icon: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: _color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.black12),
            ),
          ),
        ),
      ),
    );
  }
}
