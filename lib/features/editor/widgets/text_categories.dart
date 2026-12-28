part of 'chip_flow_view.dart';

/// Each visible text area edits a range of the same source document.
/// Markers, separators and collapsed bodies stay in the original controller.
/// The editor continues to own undo, generation, completion and persistence.
class PromptTextField extends StatefulWidget {
  const PromptTextField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.categoryScope,
    required this.onEdit,
    required this.headerSize,
    required this.showTrans,
    required this.showWeightWash,
    required this.fontSize,
    this.onCursorDrag,
    this.onFoldTap,
    this.onFoldDoubleTap,
    this.scrollable = true,
    this.minLines,
    this.scrollController,
    this.padding = const EdgeInsets.fromLTRB(16, 2, 16, 24),
  });

  /// Null uses the original single field, including its normal Tab handling.
  final Object? categoryScope;
  final void Function(String, int) onEdit;
  final RichTagController controller;
  final FocusNode focusNode;
  final String hint;
  final bool showTrans, showWeightWash, scrollable;
  final double fontSize, headerSize;
  final ScrollController? scrollController;
  final int? minLines;
  final EdgeInsets padding;
  final ValueChanged<bool>? onCursorDrag;
  final void Function(String name, Rect anchor)? onFoldTap;
  final ValueChanged<String>? onFoldDoubleTap;

  @override
  State<PromptTextField> createState() => PromptTextFieldState();
}

/// Compact controls shared by the creation page and each studio column.
class TextCategoryMenu extends StatelessWidget {
  const TextCategoryMenu({super.key, required this.field});
  final GlobalKey<PromptTextFieldState> field;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 30,
    child: PopupMenuButton<VoidCallback>(
      key: const ValueKey('text-category-menu'),
      tooltip: context.l10n.textCategories,
      padding: EdgeInsets.zero,
      icon: const Icon(Icons.account_tree_outlined, size: 17),
      position: PopupMenuPosition.under,
      itemBuilder: (_) => field.currentState?._menuItems() ?? const [],
      onSelected: (run) => run(),
    ),
  );
}

typedef _GroupId = (String, int);
typedef _Slot = (_GroupId?, bool); // id and whether this is the group body
const _Slot _tail = (null, false);

TextSelection _shiftSelection(TextSelection sel, int offset, int length) =>
    sel.copyWith(
      baseOffset: (sel.baseOffset + offset).clamp(0, length),
      extentOffset: (sel.extentOffset + offset).clamp(0, length),
    );

TextRange _shiftComposition(TextRange r, int offset, int length) =>
    !r.isValid ||
        r.isCollapsed ||
        r.start + offset < 0 ||
        r.end + offset > length
    ? TextRange.empty
    : TextRange(start: r.start + offset, end: r.end + offset);

/// One live editable surface. Keep its controller through ordinary typing,
/// including an IME's provisional range and trailing commas/spaces.
class _TextSlice {
  _TextSlice(this.host, this.slot) {
    controller.addListener(_changed);
    focus.addListener(_focusChanged);
    DesktopTextRanges.of(controller).addListener(host._selectionChanged);
  }
  final PromptTextFieldState host;
  final _Slot slot;
  final key = GlobalKey<AnnotatedFieldState>();
  final controller = RichTagController();
  final focus = FocusNode();
  String? source;
  int start = 0, end = 0;
  String leading = '', trailing = '';
  bool syncing = false, append = false;

  void _changed() {
    if (!syncing && host._live(this)) host._edited(this);
  }

  void _focusChanged() {
    if (!host._live(this)) return;
    if (focus.hasFocus) {
      host._active = this;
      _changed();
    } else {
      append = false;
    }
  }

  // Skip just the separator around a group. Internal punctuation is editable.
  void sync(String text, int left, int right) {
    final root = host.widget.controller;
    final raw = text.substring(left, right);
    if (source != text ||
        !raw.startsWith(leading) ||
        !raw.endsWith(trailing) ||
        raw.length < leading.length + trailing.length) {
      leading = left == 0 ? '' : RegExp(r'^[\s,，]+').firstMatch(raw)?[0] ?? '';
      trailing = right == text.length
          ? ''
          : RegExp(r'[\s,，]+$').firstMatch(raw.substring(leading.length))?[0] ??
                '';
      if (slot.$2 && leading == raw && raw.isNotEmpty) {
        final cut = raw.contains('\n')
            ? raw.indexOf('\n') + 1
            : (raw.length + 1) ~/ 2;
        leading = raw.substring(0, cut);
        trailing = raw.substring(cut);
      }
    }
    start = left + leading.length;
    end = right - trailing.length;
    source = text;
    controller
      ..showTrans = root.showTrans
      ..foldBodies = root.foldBodies
      ..foldIcons = root.foldIcons;
    final value = text.substring(start, end);
    final selection = root.selection;
    final inside =
        selection.isValid &&
        selection.extentOffset >= start &&
        selection.extentOffset <= end;
    final current = inside
        ? _shiftSelection(selection, -start, value.length)
        : TextSelection.collapsed(
            offset: controller.selection.extentOffset.clamp(0, value.length),
          );
    syncing = true;
    controller.value = TextEditingValue(
      text: value,
      selection: current,
      composing: inside
          ? _shiftComposition(root.value.composing, -start, value.length)
          : TextRange.empty,
    );
    syncing = false;
  }

  void dispose() {
    DesktopTextRanges.of(controller).removeListener(host._selectionChanged);
    controller.dispose();
    focus.dispose();
  }
}

class PromptTextFieldState extends State<PromptTextField> {
  final _plain = GlobalKey<AnnotatedFieldState>();
  final _slices = <_Slot, _TextSlice>{};
  final _collapsed = <_GroupId>{};
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  ({String source, _ChipCategory group})? _rename;
  _TextSlice? _active;
  bool _grouped = false;
  RichTagController get _root => widget.controller;
  bool get _composing =>
      _root.value.isComposingRangeValid && !_root.value.composing.isCollapsed;
  bool _live(_TextSlice part) => mounted && identical(_slices[part.slot], part);
  _TextSlice? get _atSelection {
    final caret = _root.selection.extentOffset;
    return _slices.values
            .where((s) => s.start <= caret && caret <= s.end)
            .firstOrNull ??
        _active;
  }

  // A same-line marker and its first/last word can be one tokenizer unit.
  // Never let the completion query or replacement cross a hidden marker.
  (int, int)? get completionBounds {
    if (!_grouped) return null;
    final part = _atSelection;
    if (part == null || !part.slot.$2 || part.source != _root.text) return null;
    return (part.start, part.end);
  }

  Rect? selectionAnchor() => _grouped
      ? _atSelection?.key.currentState?.selectionAnchor()
      : _plain.currentState?.selectionAnchor();
  Rect? tokenAnchor(Tok token) {
    if (!_grouped) return _plain.currentState?.tokenAnchor(token);
    final part = _atSelection;
    return part?.key.currentState?.tokenAnchor(token, offset: part.start);
  }

  void cancelMouseGesture() {
    _plain.currentState?.cancelMouseGesture();
    for (final part in _slices.values) {
      part.key.currentState?.cancelMouseGesture();
    }
  }

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_redirectFocus);
  }

  @override
  void didUpdateWidget(PromptTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_redirectFocus);
      widget.focusNode.addListener(_redirectFocus);
    }
    if (oldWidget.categoryScope != widget.categoryScope ||
        oldWidget.controller != widget.controller) {
      _collapsed.clear();
      _rename = null;
      _retire(const {});
    }
  }

  void _retire(Set<_Slot> visible) {
    final retired = [
      for (final slot in _slices.keys)
        if (!visible.contains(slot)) slot,
    ];
    for (final slot in retired) {
      final part = _slices.remove(slot)!;
      if (_active == part) _active = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        part.dispose();
      });
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_redirectFocus);
    _name.dispose();
    _nameFocus.dispose();
    for (final part in _slices.values) {
      part.dispose();
    }
    super.dispose();
  }

  void _redirectFocus() {
    // Existing completion and toolbar actions restore focus on the document.
    if (_grouped && widget.focusNode.hasPrimaryFocus) _focusAfterBuild();
  }

  void _focusAfterBuild({_Slot? slot, bool append = false}) {
    final scope = widget.categoryScope;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || scope != widget.categoryScope) return;
      if (!_grouped) {
        widget.focusNode.requestFocus();
        return;
      }
      final part = slot == null
          ? (_atSelection ?? _slices[_tail])
          : _slices[slot];
      if (part == null) return;
      _active = part;
      if (append) {
        final controller = part.controller;
        controller.selection = TextSelection.collapsed(
          offset: controller.text.length,
        );
        part.append = true;
      }
      part.focus.requestFocus();
    });
  }

  void _selectionChanged() {
    if (!mounted || !_grouped) return;
    DesktopTextRanges.of(_root).replace([
      for (final part in _slices.values)
        for (final r in DesktopTextRanges.of(part.controller).pinned)
          TextRange(start: r.start + part.start, end: r.end + part.start),
    ]);
  }

  void _edited(_TextSlice part) {
    final before = _root.text;
    final value = part.controller.value;
    if (part.source != before || !value.selection.isValid) return;
    final previous = before.substring(part.start, part.end);
    if (previous == value.text &&
        !part.focus.hasFocus &&
        !value.selection.isCollapsed) {
      // A mouse click can set a selection just before focus arrives.
      _active = part;
    }
    var start = part.start;
    var prefix = '', suffix = '';
    var word = value.text;
    if (word != previous) {
      if (part.append &&
          previous.isNotEmpty &&
          word.startsWith(previous) &&
          !RegExp(r'[\s,，]$').hasMatch(previous) &&
          !RegExp(r'^[\s,，]').hasMatch(word.substring(previous.length))) {
        word = word.replaceRange(previous.length, previous.length, ', ');
      }
      part.append = false;
      if (word.isNotEmpty && previous.isEmpty) {
        if (start > 0 && before[start - 1] == '>') {
          prefix = part.slot.$2 ? '\n' : '\n\n';
        }
        if (part.end < before.length && before[part.end] == '<') suffix = '\n';
      }
    } else if (!value.selection.isCollapsed ||
        value.selection.end != word.length) {
      part.append = false;
    }
    final next = word == previous
        ? before
        : before.replaceRange(start, part.end, '$prefix$word$suffix');
    if (before != next) {
      final delta = next.length - before.length;
      // A multi-selection replacement can edit several fields before the next frame.
      for (final other in _slices.values) {
        if (other == part || other.source != before) continue;
        other.source = next;
        if (other.start >= part.end) {
          other.start += delta;
          other.end += delta;
        }
      }
      start += prefix.length;
      part
        ..source = next
        ..start = start
        ..end = start + word.length
        ..leading += prefix
        ..trailing = suffix + part.trailing;
    }
    final offset = start + word.length - value.text.length;
    _root.value = TextEditingValue(
      text: next,
      selection: _shiftSelection(value.selection, offset, next.length),
      composing: _shiftComposition(value.composing, offset, next.length),
    );
  }

  List<_ChipCategory> _groups(String text, List<TopUnit> units) =>
      _chipCategories(text, units, unitGroups(text, units)).values.toList();

  void _toggle(_ChipCategory group) {
    if (_composing) return;
    setState(() {
      if (!_collapsed.remove(group.id)) {
        _collapsed.add(group.id);
        _slices[(group.id, true)]?.focus.unfocus();
      }
    });
  }

  void _beginRename(_ChipCategory group) {
    if (_composing) return;
    final value = group.marker.substring(1, group.marker.length - 1);
    _name.value = TextEditingValue(
      text: value,
      selection: TextSelection(baseOffset: 0, extentOffset: value.length),
    );
    setState(() => _rename = (source: _root.text, group: group));
    _nameFocus.requestFocus();
  }

  void _finishRename(_ChipCategory group, {bool cancel = false}) {
    if (!mounted || _rename?.group.id != group.id) return;
    final edit = _rename!;
    setState(() => _rename = null);
    if (cancel || edit.source != _root.text) return;
    _change(edit.group, rename: _name.text);
  }

  void _change(_ChipCategory group, {String? rename}) {
    if (_composing) return;
    final source = _root.text;
    final units = topLevelUnits(source, _root.foldBodies);
    final old = _groups(source, units);
    final target = old
        .where(
          (g) =>
              g.id == group.id && g.start == group.start && g.end == group.end,
        )
        .firstOrNull;
    if (target == null) return;
    final deleting = rename == null;
    if (deleting && !target.isEmpty) return;
    final next = deleting
        ? deleteUnits(source, _root.foldBodies, {target.start, target.end}).$1
        : _renameMarkers(source, units, target, rename);
    if (next == null || next == source) return;
    final result = _groups(next, topLevelUnits(next, _root.foldBodies));
    // Renaming an outer pair to an inner marker could silently shorten it.
    // Verify every pair and carry folding across changes in same-name ordinals.
    final moved = <_GroupId>{};
    final kept = old.where((g) => !deleting || g.id != target.id).toList();
    if (kept.length != result.length) return;
    for (final (i, g) in kept.indexed) {
      final shift = deleting && g.start > target.end
          ? target.end - target.start + 1
          : 0;
      if (g.start - shift != result[i].start ||
          g.end - shift != result[i].end) {
        return;
      }
      if (_collapsed.contains(g.id)) moved.add(result[i].id);
    }
    _collapsed
      ..clear()
      ..addAll(moved);
    widget.onEdit(next, units[target.start].start.clamp(0, next.length));
  }

  bool _outside(TextSelection sel) {
    if (!sel.isValid || _composing) return false;
    final units = topLevelUnits(_root.text, _root.foldBodies);
    return !_groups(_root.text, units).any(
      (g) => sel.start < units[g.end].end && sel.end > units[g.start].start,
    );
  }

  // Validate by parsing the complete result, just as the chip layout will.
  (String, int, _GroupId)? _wrap(TextRange range, String name, String body) {
    final marker = '<$name>';
    if (!_wholeMarker.hasMatch(marker)) return null;
    final text = _root.text;
    final lead = range.start > 0 && text[range.start - 1] != '\n' ? '\n\n' : '';
    final tail = range.end < text.length && text[range.end] != '\n'
        ? '\n\n'
        : '';
    final value = '$lead$marker\n$body\n$marker$tail';
    final next = text.replaceRange(range.start, range.end, value);
    final units = topLevelUnits(next, _root.foldBodies);
    final start = range.start + lead.length;
    for (final g in _groups(next, units)) {
      if (units[g.start].start == start &&
          units[g.end].end == range.start + value.length - tail.length) {
        return (next, start + marker.length + 1, g.id);
      }
    }
    return null;
  }

  void _insert((String, int, _GroupId) edit) {
    _collapsed.remove(edit.$3);
    widget.onEdit(edit.$1, edit.$2);
    _focusAfterBuild(slot: (edit.$3, true));
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.tab ||
        _rename != null ||
        _composing) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final sel = _root.selection;
    if (!sel.isCollapsed || !sel.isValid) return KeyEventResult.ignored;
    final left = _root.text.substring(0, sel.start);
    final marker = _closing
        .firstMatch(left.split(RegExp('[,，]')).last)
        ?.group(1);
    if (marker == null) return KeyEventResult.ignored;
    final range = TextSelection(
      baseOffset: sel.start - marker.length,
      extentOffset: sel.end,
    );
    if (!_outside(range)) return KeyEventResult.ignored;
    final result = _wrap(range, marker.substring(1, marker.length - 1), '');
    if (result == null) return KeyEventResult.ignored;
    _insert(result);
    return KeyEventResult.handled;
  }

  ContextMenuButtonItem? _wrapAction(EditableTextState field) {
    final sel = _root.selection;
    if (sel.isCollapsed ||
        !_outside(sel) ||
        sel.textInside(_root.text).trim().isEmpty) {
      return null;
    }
    return ContextMenuButtonItem(
      label: context.l10n.wrapTextCategory,
      onPressed: () {
        field.hideToolbar();
        if (mounted && sel == _root.selection && _outside(sel)) {
          _nameDialog(sel);
        }
      },
    );
  }

  List<PopupMenuEntry<VoidCallback>> _menuItems() {
    final l = context.l10n;
    final source = _root.text;
    final scope = widget.categoryScope;
    final hasOpen = _slices.keys.any((slot) => slot.$2);
    PopupMenuEntry<VoidCallback> entry(
      String label,
      IconData icon,
      VoidCallback action,
    ) => PopupMenuItem<VoidCallback>(
      enabled: !_composing && _rename == null,
      value: () {
        if (mounted &&
            scope == widget.categoryScope &&
            source == _root.text &&
            !_composing) {
          action();
        }
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 10),
          Text(label),
        ],
      ),
    );
    return [
      entry(l.newTextCategory, Icons.add, () {
        _nameDialog(TextSelection.collapsed(offset: source.length));
      }),
      if (_grouped)
        entry(
          hasOpen ? l.codexCollapseTree : l.expandTextCategories,
          hasOpen ? Icons.unfold_less : Icons.unfold_more,
          () {
            widget.focusNode.unfocus();
            setState(() {
              _collapsed.clear();
              if (hasOpen) {
                final units = topLevelUnits(source, _root.foldBodies);
                _collapsed.addAll(_groups(source, units).map((g) => g.id));
              }
            });
          },
        ),
      if (source.isNotEmpty)
        entry(l.copyTextSource, Icons.copy_outlined, () {
          Clipboard.setData(ClipboardData(text: source));
        }),
    ];
  }

  Future<void> _nameDialog(TextSelection sel) async {
    final source = _root.text;
    final scope = widget.categoryScope;
    String? error;
    var name = '';
    final edit = await showDialog<(String, int, _GroupId)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          void submit() {
            if (!mounted ||
                source != _root.text ||
                widget.categoryScope != scope) {
              Navigator.pop(context);
              return;
            }
            final clean = name.trim().replaceFirstMapped(
              RegExp(r'^<(.+)>$'),
              (m) => m[1]!,
            );
            final value = _wrap(sel, clean, sel.textInside(source));
            if (value == null) {
              refresh(() => error = context.l10n.invalidTextCategory);
              return;
            }
            Navigator.pop(context, value);
          }

          return AlertDialog(
            title: Text(
              sel.isCollapsed
                  ? context.l10n.newTextCategory
                  : context.l10n.wrapTextCategory,
            ),
            content: TextField(
              key: const ValueKey('text-category-wrap-name'),
              autofocus: true,
              decoration: InputDecoration(
                labelText: context.l10n.categoryName,
                border: const OutlineInputBorder(),
                prefixText: '<',
                suffixText: '>',
                errorText: error,
                errorMaxLines: 2,
              ),
              onChanged: (s) => name = s,
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.l10n.cancel),
              ),
              FilledButton(
                onPressed: submit,
                child: Text(context.l10n.confirm),
              ),
            ],
          );
        },
      ),
    );
    if (mounted &&
        edit != null &&
        widget.categoryScope == scope &&
        _root.text == source) {
      _insert(edit);
    }
  }

  Widget _field({_TextSlice? part, String? hint}) {
    final plain = part == null;
    return AnnotatedField(
      key: part?.key ?? _plain,
      controller: part?.controller ?? _root,
      focusNode: part?.focus ?? widget.focusNode,
      hint: hint ?? widget.hint,
      scrollController: plain ? widget.scrollController : null,
      showTrans: widget.showTrans,
      showWeightWash: widget.showWeightWash,
      fontSize: widget.fontSize,
      onCursorDrag: widget.onCursorDrag,
      onFoldTap: widget.onFoldTap,
      onFoldDoubleTap: widget.onFoldDoubleTap,
      scrollable: plain && widget.scrollable,
      minLines: plain ? widget.minLines : 1,
      padding: plain ? widget.padding : const EdgeInsets.symmetric(vertical: 3),
      selectionAction: widget.categoryScope != null && part?.slot.$2 != true
          ? _wrapAction
          : null,
    );
  }

  Widget _buildDocument(BuildContext context, Widget? plain) {
    final text = _root.text;
    final units = text.contains('<')
        ? topLevelUnits(text, _root.foldBodies)
        : const <TopUnit>[];
    final groups = _groups(text, units);
    if (!_grouped && _composing) return plain!;
    if (_grouped != groups.isNotEmpty) {
      final focused = widget.focusNode.hasFocus;
      _grouped = groups.isNotEmpty;
      if (focused) _focusAfterBuild();
    }
    if (!_grouped) {
      _retire(const {});
      _collapsed.clear();
      _rename = null;
      return plain!;
    }
    if (_rename?.source != text) _rename = null;
    _collapsed.retainAll(groups.map((g) => g.id).toSet());
    final visible = <_Slot>{};
    final children = <Widget>[];
    void field(_Slot slot, int start, int end, String label, String hint) {
      visible.add(slot);
      final part = _slices.putIfAbsent(slot, () => _TextSlice(this, slot));
      part.sync(text, start, end);
      children.add(
        KeyedSubtree(
          key: ValueKey(label),
          child: _field(part: part, hint: hint),
        ),
      );
    }

    var pos = 0;
    var previous = -2;
    for (final group in groups) {
      final i = group.start;
      final begin = units[i].start, end = units[group.end].end;
      if (i > previous + 1 && i > 0) {
        field(
          (group.id, false),
          pos,
          begin,
          'text-category-before-$i',
          widget.hint,
        );
      } else if (previous + 1 == i) {
        children.add(_categoryDivider(context, 'text', i));
      }
      final folded = _collapsed.contains(group.id);
      children.add(
        _CategoryHeader(
          mode: 'text',
          group: group,
          collapsed: folded,
          fontSize: widget.headerSize,
          translation: widget.showTrans && i < group.first
              ? units[i].tok?.trans
              : null,
          onTap: () => _toggle(group),
          onRename: () => _beginRename(group),
          onDelete: group.isEmpty ? () => _change(group) : null,
          onAdd: () {
            if (_composing) return;
            setState(() => _collapsed.remove(group.id));
            _focusAfterBuild(slot: (group.id, true), append: true);
          },
          editor: _rename?.group.id != group.id
              ? null
              : _nameBox(
                  context,
                  index: i,
                  keyLabel: 'text-category',
                  header: true,
                  controller: _name,
                  focusNode: _nameFocus,
                  fontSize: widget.headerSize * .8,
                  finish: ({bool cancel = false}) =>
                      _finishRename(group, cancel: cancel),
                ),
        ),
      );
      if (!folded) {
        field(
          (group.id, true),
          begin + group.marker.length,
          end - group.marker.length,
          'text-category-body-$i',
          context.l10n.enterPromptHint,
        );
      }
      previous = group.end;
      pos = end;
    }
    field(_tail, pos, text.length, 'text-category-tail', context.l10n.addMore);
    _retire(visible);
    return Focus(
      focusNode: widget.focusNode,
      skipTraversal: true,
      child: EditorBody(
        controller: widget.scrollController,
        scrollable: widget.scrollable,
        padding: widget.padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plain = _field();
    if (widget.categoryScope == null) {
      _grouped = false;
      return plain;
    }
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _key,
      child: ListenableBuilder(
        listenable: _root,
        builder: _buildDocument,
        child: plain,
      ),
    );
  }
}
