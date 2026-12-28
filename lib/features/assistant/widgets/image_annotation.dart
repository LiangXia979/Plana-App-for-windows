import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/util/image_pick.dart';
import '../../../l10n/l10n.dart';

part 'annotation_marks.dart';
part 'annotation_toolbar.dart';

/// Only a pending attachment keeps its editable marks. Existing send, queue
/// and history paths see the flattened image through PickedImage.bytes.
class AnnotatedAssistantImage extends PickedImage {
  AnnotatedAssistantImage._(this._original, this._marks, Uint8List png)
    : super('${_original.baseName}.png', png);

  final PickedImage _original;
  final List<_Mark> _marks;
}

Future<PickedImage?> showAssistantImageAnnotation(
  BuildContext context,
  PickedImage image, {
  bool asCopy = false,
}) => showDialog<PickedImage>(
  context: context,
  barrierDismissible: false,
  barrierColor: const Color(0xB818151B),
  requestFocus: true,
  builder: (_) => _Editor(image: image, asCopy: asCopy),
);

enum _ExitAction { discard, save }

class _Editor extends StatefulWidget {
  const _Editor({required this.image, required this.asCopy});
  final PickedImage image;
  final bool asCopy;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final PickedImage _original;
  late final List<_Mark> _initial;
  final _history = <List<_Mark>>[];
  int _index = 0;
  List<_Mark> get _saved => _history[_index];
  List<_Mark>? _preview;
  List<_Mark> get _marks => _preview ?? _saved;
  bool get _dirty => !listEquals(_saved, _initial);

  ui.Image? _image;
  bool _failed = false;
  bool _saving = false;
  bool _saveError = false;
  bool _closing = false;
  late final Size _source;
  _Tool _tool = _Tool.pen;
  _Tool _shape = _Tool.arrow;
  Color _color = _colors.first;
  double _weight = 1;
  double get _unit => math.max(
    .8,
    math.min(_source.shortestSide * .009, _source.longestSide * .0048),
  );
  double get _width => _unit * _weight;

  double _zoom = 1;
  Offset _pan = Offset.zero;
  double _pinchStart = 1;
  final _toolbarOffset = ValueNotifier(Offset.zero);

  int? _selected;
  int? _pointer;
  _Tool? _gesture;
  Offset _anchor = Offset.zero;
  Offset _last = Offset.zero;
  int? _lastClick;
  Offset? _lastClickPosition;
  Duration? _lastClickTime;
  bool get _busy => _saving || _pointer != null;

  @override
  void initState() {
    super.initState();
    final image = widget.image;
    _original = image is AnnotatedAssistantImage ? image._original : image;
    _initial = image is AnnotatedAssistantImage ? image._marks : const [];
    _history.add(_initial);
    _decode();
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(_original.bytes);
      try {
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        setState(() {
          _image = frame.image;
          _source = Size(
            frame.image.width.toDouble(),
            frame.image.height.toDouble(),
          );
        });
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _toolbarOffset.dispose();
    _image?.dispose();
    super.dispose();
  }

  void _commit(List<_Mark> next, {int? selected}) {
    _selected = selected;
    if (listEquals(_saved, next)) return;
    _history.removeRange(_index + 1, _history.length);
    _history.add(List.unmodifiable(next));
    if (_history.length > 101) _history.removeAt(0);
    _index = _history.length - 1;
    _saveError = false;
  }

  void _step(int delta) {
    if (_busy || _index + delta < 0 || _index + delta >= _history.length) {
      return;
    }
    setState(() {
      _index += delta;
      _selected = null;
      _saveError = false;
    });
  }

  void _choose(_Tool tool) {
    if (_busy) return;
    setState(() {
      _tool = tool;
      if (tool.shape) _shape = tool;
      _selected = null;
    });
  }

  void _style({Color? color, double? weight}) {
    setState(() {
      if (color != null) _color = color;
      if (weight != null) _weight = weight;
      if (_selected case final i?) {
        final m = _saved[i];
        if (m.color == _color && m.width == _width) return;
        _commit(
          [..._saved]..[i] = m.copyWith(color: _color, width: _width),
          selected: i,
        );
      }
    });
  }

  void _clearMarks() => setState(() => _commit(const []));

  void _delete() {
    if (_busy || _selected == null) return;
    setState(() => _commit([..._saved]..removeAt(_selected!)));
  }

  Future<void> _save() async {
    if (_busy || _image == null || !_dirty) return;
    if (_saved.isEmpty) {
      Navigator.pop(context, _original);
      return;
    }
    setState(() {
      _saving = true;
      _saveError = false;
    });
    try {
      final png = await _flatten(_image!, _saved);
      if (mounted) {
        Navigator.pop(
          context,
          AnnotatedAssistantImage._(_original, _saved, png),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveError = true;
        });
      }
    }
  }

  Future<void> _close() async {
    if (_saving || _closing || ModalRoute.isCurrentOf(context) == false) return;
    if (_pointer != null) {
      _end(_pointer!, cancel: true);
      return;
    }
    if (!_dirty) {
      Navigator.pop(context);
      return;
    }
    _closing = true;
    final l = context.l10n;
    final action = await showDialog<_ExitAction>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const ValueKey('annotation-exit'),
        title: Text(l.assistantMarkupClose),
        actions: [
          FilledButton(
            key: const ValueKey('annotation-exit-save'),
            onPressed: () => Navigator.pop(dialog, _ExitAction.save),
            child: Text(widget.asCopy ? l.assistantMarkupNewCopy : l.save),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, _ExitAction.discard),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialog).colorScheme.error,
            ),
            child: Text(l.discardAction),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l.cancel),
          ),
        ],
      ),
    );
    _closing = false;
    if (!mounted || action == null) return;
    if (action == _ExitAction.save) {
      await _save();
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> _label(Offset point, {int? edit}) async {
    final existing = edit == null ? null : _saved[edit];
    final tool = existing?.tool ?? _tool;
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _LabelDialog(tool: tool, initial: existing?.text),
    );
    if (value == null || !mounted || value == existing?.text) return;
    setState(() {
      if (existing == null) {
        _commit([
          ..._saved,
          _Mark(tool, [point], _color, _width, text: value),
        ]);
      } else {
        _commit(
          [..._saved]..[edit!] = existing.copyWith(text: value),
          selected: edit,
        );
      }
    });
  }

  void _editSelected() {
    if (_busy || _selected == null) return;
    final mark = _saved[_selected!];
    if (mark.tool.label) _label(mark.points.first, edit: _selected);
  }

  double _scale(Size view) =>
      _zoom *
      math.min(view.width / _source.width, view.height / _source.height);

  Offset _constrain(Offset pan, Size view) {
    final scaled = _source * _scale(view);
    final x = math.max(0.0, (scaled.width - view.width) / 2);
    final y = math.max(0.0, (scaled.height - view.height) / 2);
    return Offset(pan.dx.clamp(-x, x), pan.dy.clamp(-y, y));
  }

  void _zoomAt(Size view, Offset center, double zoom) {
    if (_busy || _image == null) return;
    setState(() {
      final before = _zoom;
      final pan = _constrain(_pan, view);
      _zoom = zoom.clamp(1.0, 16.0);
      final anchor = center - view.center(Offset.zero);
      _pan = _constrain(anchor - (anchor - pan) * (_zoom / before), view);
    });
  }

  Offset _point(Offset local, Size view) {
    final delta = local - view.center(Offset.zero) - _constrain(_pan, view);
    return _source.center(Offset.zero) + delta / _scale(view);
  }

  int _hit(Offset point, Size view) => _marks.lastIndexWhere(
    (mark) => mark.hit(point, 6 / _scale(view), _source),
  );

  void _erase(Offset point, Size view) {
    final i = _hit(point, view);
    if (i >= 0) _preview = [..._marks]..removeAt(i);
  }

  void _down(PointerDownEvent e, Size view) {
    if (_busy || _closing) return;
    final pan =
        e.buttons == kMiddleMouseButton ||
        HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.space);
    if (!pan && e.buttons != kPrimaryButton) return;
    final point = _point(e.localPosition, view);
    final inside = (Offset.zero & _source).contains(point);
    final tool = pan ? null : _tool;
    if (!inside && tool != null && tool != _Tool.select) return;
    if (tool != null && tool.label) {
      _label(point);
      return;
    }
    final hit = tool == _Tool.select && inside ? _hit(point, view) : -1;
    if (hit >= 0 &&
        _saved[hit].tool.label &&
        _lastClick == hit &&
        _lastClickTime != null &&
        (e.localPosition - _lastClickPosition!).distance <= kDoubleTapSlop &&
        e.timeStamp - _lastClickTime! <= kDoubleTapTimeout) {
      _lastClick = null;
      _label(point, edit: hit);
      return;
    }
    setState(() {
      _lastClick = hit;
      _lastClickPosition = e.localPosition;
      _lastClickTime = e.timeStamp;
      _pointer = e.pointer;
      _last = e.localPosition;
      _anchor = point;
      _gesture = tool;
      if (tool == _Tool.select) {
        _selected = hit < 0 ? null : hit;
        if (hit < 0) {
          _gesture = null;
        } else {
          _color = _saved[hit].color;
          _weight = _saved[hit].width / _unit;
        }
      } else if (tool == _Tool.eraser) {
        _erase(point, view);
      } else if (tool != null) {
        _preview = [
          ..._saved,
          _Mark(tool, [point, if (tool.shape) point], _color, _width),
        ];
      }
    });
  }

  void _move(PointerEvent e, Size view) {
    if (e.pointer != _pointer || e.localPosition == _last) return;
    final pos = _point(e.localPosition, view);
    final point = Offset(
      pos.dx.clamp(0, _source.width),
      pos.dy.clamp(0, _source.height),
    );
    final tool = _gesture;
    setState(() {
      final delta = e.localPosition - _last;
      _last = e.localPosition;
      if (tool == null) {
        _pan = _constrain(_pan + delta, view);
      } else if (tool == _Tool.select) {
        final index = _selected!;
        _preview = [..._saved]
          ..[index] = _saved[index].move(_anchor, pos - _anchor, _source);
      } else if (tool == _Tool.eraser) {
        // A fast pointer can cross a thin line between two move events.
        final steps = (delta.distance / 5).ceil().clamp(1, 100);
        for (var i = 0; i < steps; i++) {
          _erase(pos - delta * (i / steps) / _scale(view), view);
        }
      } else {
        final mark = _marks.last;
        if (tool == _Tool.pen) {
          if ((mark.points.last - point).distance * _scale(view) < .45) return;
          mark.points.add(point);
          _preview = [..._saved, mark];
        } else {
          _preview = [
            ..._saved,
            mark.copyWith(points: [_anchor, point]),
          ];
        }
      }
    });
  }

  void _end(int pointer, {bool cancel = false}) {
    if (pointer != _pointer) return;
    setState(() {
      if (!cancel && _preview != null) {
        final shape = _gesture?.shape ?? false;
        final tooSmall =
            shape && (_marks.last.points.last - _anchor).distance < _width / 2;
        if (!tooSmall) _commit(_marks, selected: _selected);
      }
      _preview = null;
      _pointer = null;
      _gesture = null;
    });
  }

  Widget _canvas(Size view) {
    final scale = _scale(view);
    final rect = Alignment.center
        .inscribe(_source * scale, Offset.zero & view)
        .shift(_constrain(_pan, view));
    final cursor = _gesture == null && _pointer != null
        ? SystemMouseCursors.grabbing
        : switch (_tool) {
            _Tool.select => SystemMouseCursors.move,
            _Tool.text => SystemMouseCursors.text,
            _Tool.eraser => SystemMouseCursors.precise,
            _ => SystemMouseCursors.precise,
          };
    return MouseRegion(
      cursor: cursor,
      hitTestBehavior: HitTestBehavior.deferToChild,
      child: Listener(
        key: const ValueKey('annotation-canvas'),
        // Keep scroll and pan on the margins, but let the background receive
        // taps there. The image itself consumes hits, even on transparent pixels.
        behavior: HitTestBehavior.translucent,
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent) return;
          GestureBinding.instance.pointerSignalResolver.register(event, (_) {
            _zoomAt(
              view,
              event.localPosition,
              _zoom * math.exp(-event.scrollDelta.dy * .002),
            );
          });
        },
        onPointerPanZoomStart: (_) => _pinchStart = _zoom,
        onPointerPanZoomUpdate: (e) {
          if (_busy) return;
          _zoomAt(view, e.localPosition, _pinchStart * e.scale);
          _pan = _constrain(_pan + e.panDelta, view);
        },
        onPointerDown: (e) => _down(e, view),
        onPointerMove: (e) => _move(e, view),
        onPointerUp: (e) {
          _move(e, view);
          _end(e.pointer);
        },
        onPointerCancel: (e) => _end(e.pointer, cancel: true),
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fromRect(
                rect: rect,
                child: CustomPaint(
                  key: const ValueKey('annotation-image'),
                  foregroundPainter: _AnnotationPainter(
                    _marks,
                    _source,
                    scale,
                    _selected,
                  ),
                  child: RepaintBoundary(
                    child: RawImage(
                      image: _image,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PopScope<PickedImage>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _close,
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
              _step(-1),
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): () =>
              _step(1),
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): () =>
              _step(1),
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.delete): _delete,
          const SingleActivator(LogicalKeyboardKey.backspace): _delete,
          const SingleActivator(LogicalKeyboardKey.enter): _editSelected,
          // Space is the temporary hand tool, including after a toolbar click.
          const SingleActivator(LogicalKeyboardKey.space): () {},
        },
        child: Focus(
          autofocus: true,
          child: Material(
            type: MaterialType.transparency,
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = constraints.biggest;
                  final compact = size.width < 590;
                  final top = size.height < 310 ? 0.0 : 56.0;
                  final bottom = compact ? 118.0 : 80.0;
                  final view = Size(
                    math.max(1, size.width - 24),
                    math.max(1, size.height - top - bottom),
                  );
                  return Stack(
                    key: const ValueKey('assistant-annotation'),
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          key: const ValueKey('annotation-background'),
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTap: () {
                            if (!_busy &&
                                !HardwareKeyboard.instance.isLogicalKeyPressed(
                                  LogicalKeyboardKey.space,
                                )) {
                              _close();
                            }
                          },
                        ),
                      ),
                      Positioned(
                        top: top,
                        left: 12,
                        width: view.width,
                        height: view.height,
                        child: _image != null
                            ? _canvas(view)
                            : Center(
                                child: Text(
                                  _failed
                                      ? l.createRefReadError
                                      : l.desktopLoadingImage,
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                      ),
                      if (top > 0)
                        Positioned(
                          left: 16,
                          right: 16,
                          top: 6,
                          height: 44,
                          child: Listener(
                            behavior: HitTestBehavior.opaque,
                            child: _header(view, compact),
                          ),
                        ),
                      if (_saveError)
                        Align(
                          alignment: Alignment.topCenter,
                          child: Material(
                            color: Theme.of(context).colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(l.assistantMarkupSaveError),
                            ),
                          ),
                        ),
                      Positioned.fill(
                        child: CustomSingleChildLayout(
                          delegate: _ToolPosition(_toolbarOffset),
                          child: Listener(
                            behavior: HitTestBehavior.opaque,
                            child: _toolbar(compact),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LabelDialog extends StatefulWidget {
  const _LabelDialog({required this.tool, required this.initial});
  final _Tool tool;
  final String? initial;

  @override
  State<_LabelDialog> createState() => _LabelDialogState();
}

class _LabelDialogState extends State<_LabelDialog> {
  late final _input = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(
        widget.initial != null
            ? l.assistantMarkupEdit
            : widget.tool == _Tool.text
            ? l.assistantMarkupText
            : l.assistantMarkupNote,
      ),
      content: SizedBox(
        width: 360,
        child: TextField(
          key: const ValueKey('annotation-label'),
          controller: _input,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
          minLines: 2,
          maxLines: 5,
          maxLength: 160,
          maxLengthEnforcement:
              MaxLengthEnforcement.truncateAfterCompositionEnds,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        ValueListenableBuilder(
          valueListenable: _input,
          builder: (context, value, _) {
            final text = value.text.trim();
            return FilledButton(
              key: const ValueKey('annotation-confirm'),
              onPressed:
                  text.isEmpty ||
                      (value.isComposingRangeValid &&
                          !value.composing.isCollapsed)
                  ? null
                  : () => Navigator.pop(context, text),
              child: Text(l.confirm),
            );
          },
        ),
      ],
    );
  }
}
