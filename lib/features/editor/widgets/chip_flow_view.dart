import 'package:flutter/foundation.dart' show setEquals;
import 'fold_icon.dart';
import '../../../core/theme/app_skin.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/editor_theme.dart';
import '../../../core/widgets/primary_mouse_drag.dart';
import '../editor_models.dart';
import '../chrome_scroll.dart';
import 'rich_tag_controller.dart';
import 'annotated_field.dart';
import '../../../core/ui/desktop_text_selection.dart';
import 'editor_body.dart';
import 'immediate_fold_tap.dart';
import '../../../core/util/haptics.dart';
import '../../../l10n/l10n.dart';

part 'chip_categories.dart';
part 'text_categories.dart';

/// 尾部输入框的定宽(有词条时)。约五个汉字宽,够看清正在打的词,
/// 又不至于自己独占一行把芯片流顶开。
const double _kInputWidth = 168;

/// 尾部输入框里常驻的**零宽占位符**。
///
/// 为什么要塞一个看不见的字符:Android 上输入框真空时,输入法的退格走的是
/// `deleteSurroundingText`,删无可删就什么都不发 —— app 这头收不到任何信号,
/// 「空框退格删掉上一枚标签」这个芯片输入的常规操作根本接不上。走键盘事件
/// 那条路也不保准:各家输入法对 KEYCODE_DEL 的转发口径不一,中文输入法尤其。
///
/// 框里永远留一个零宽空格,退格就**必定**产生一次真实删除;占位符被删掉即
/// 「在空框上按了退格」(见 editor_page 的 `_onInputChanged`)。零宽空格不占
/// 宽度、不参与断行,光标看着就贴在框首。
///
/// 代价是这个框对 TextField 而言永远非空,自带的 hintText 不会出现 ——
/// 占位提示改由本视图自己画(见 [_inputBox])。
const String kChipInputPad = '\u200b';

/// 去掉占位符后的**有效**文本。页面与本视图共用一处,免得两边各写各的。
String chipInputBody(String raw) => raw.replaceAll(kChipInputPad, '');

/// 把选中的这批搬到间隙 [g] 之后顺序完全没变 → 这个落点是空操作。
/// 直接按 moveUnits 的换算跑一遍新序,与原序比对,省得逐种情况讨论。
bool _noOpGap(Set<int> sel, int g, int n) {
  var at = 0;
  for (var i = 0; i < g && i < n; i++) {
    if (!sel.contains(i)) at++;
  }
  final sorted = sel.toList()..sort();
  final next = [
    for (var i = 0; i < n; i++)
      if (!sel.contains(i)) i,
  ]..insertAll(at.clamp(0, n - sel.length), sorted);
  for (var i = 0; i < n; i++) {
    if (next[i] != i) return false;
  }
  return true;
}

/// 哪些间隙是**有意义**的落点(纯下标运算,不依赖布局)。
///
/// ⊕ 画在哪儿、以及面板上那颗「移动」要不要能点,读的都是这一份 ——
/// 两处各写各的判据,迟早出现「按钮亮着但一个 ⊕ 都没有」。
Set<int> chipValidGaps(Set<int> sel, int n) {
  if (sel.isEmpty || n == 0 || sel.length >= n) return const {};
  final out = <int>{};
  for (var g = 0; g <= n; g++) {
    // 落点等于原位就没意义:间隙两侧都被选中(搬过去还是那儿),或者
    // 紧贴选中块的两端。判据 —— 间隙左右各自是不是选中项。
    final leftSel = g > 0 && sel.contains(g - 1);
    final rightSel = g < n && sel.contains(g);
    if (leftSel && rightSel) continue;
    if (_noOpGap(sel, g, n)) continue;
    out.add(g);
  }
  return out;
}

/// 译文相对正文的字号差与行高倍数(chip 内两行的排版基准)。
/// 行高显式给死是**故意**的:译文是异步到货的,这一行的高度必须在译文来之前
/// 就能算出来,才好预留(见 [_TagChip] 里的占位)。
const double _kTransDrop = 4;
const double _kTransLine = 1.25;

/// 译文行占的高度(含与正文之间的 1px 间隙)。
double _transRowHeight(double fontSize) =>
    (fontSize - _kTransDrop) * _kTransLine + 1;

/// 芯片流视图(web 移动端 FullscreenEditor 芯片模式的形态):整体替换注音
/// 富文本,每个**顶层单元**一颗 chip —— 散标签是普通词条 chip(英文+译文双行,
/// 带权重角标/禁用删除线),折叠段是一颗 `#名字` chip(和普通标签同款外观,
/// 只多个折叠符号与主色边)。
///
/// 桌面:鼠标按住 200ms 后拖动，落点显示虚线预览，松手提交；多选按原顺序移动。
/// 移动端交互分两个阶段:
///  1. 选:点 chip 加选/取消(可多选)。这个阶段点什么都不会移动东西。
///     **长按**则一步到位 —— 直接把它(或已选那一批)拿起来进落位阶段。
///  2. 放:在底部面板点「移动」进入([placing])。⊕ 只在这个阶段出现,点它落位。
///     这个阶段**照样能点芯片加减选中** —— 搬到一半发现漏了一个,不必退出来
///     重选;选空或选到没落点时由外层自动退回选择阶段。
///
/// 折叠 chip 和散标签一视同仁,选中即整块移动(moveUnits 保证记号跟随不卷入)。
/// 单选折叠块打开检视器，连续双击才解散；多选及拖动仍把块作为整体。
///
/// 末尾跟一个输入框:芯片模式下这是唯一的打字入口,补全照常吸在键盘上。
/// 没选中时点空白 = 聚焦它(直接接着打字,不用瞄准那个小框)。
class ChipFlowView extends StatefulWidget {
  const ChipFlowView({
    super.key,
    required this.controller,
    required this.foldBodies,
    required this.selection,
    required this.onSelectionChanged,
    required this.onMove,
    required this.onLongPressChip,
    required this.input,
    required this.inputFocus,
    required this.onInputChanged,
    required this.onInputSubmitted,
    required this.onTextEdited,
    required this.translating,
    this.placing = false,
    this.showInput = true,
    this.showTrans = true,
    this.fontSize = 16,
    this.primaryFontScale = 1,
    this.scrollable = true,
    this.scrollController,
    this.onChipTap,
    this.onFoldDoubleTap,
    this.desktopDrag = false,
    this.categoryScope,
    this.onDragChanged,
    this.padding = const EdgeInsets.fromLTRB(16, 6, 16, 24),
  });

  final RichTagController controller;
  final bool scrollable;
  final ScrollController? scrollController;
  final EdgeInsets padding;
  final ValueChanged<int>? onChipTap;
  final ValueChanged<int>? onFoldDoubleTap;
  final bool desktopDrag;

  /// 同一个控制器切换画布、分区或正负栏时，类别的收起状态互不影响。
  final Object? categoryScope;
  final ValueChanged<bool>? onDragChanged;

  /// 折叠表(名字 -> 折叠体):识别占位符 + 数成员。
  final Map<String, String> foldBodies;

  /// 已选顶层单元下标。**状态提在页面上** —— 底部批量操作条要读它,
  /// 而且改完文本后要由页面决定清不清选中。
  final Set<int> selection;
  final ValueChanged<Set<int>> onSelectionChanged;

  /// 把已选单元整批移到间隙 [to](原序下标)。
  final void Function(int to) onMove;

  /// **落位阶段**:⊕ 只在这个阶段出现,芯片则暂时不响应点击。
  ///
  /// 为什么要分这么一个阶段:⊕ 是浮在芯片上的,两件事共用同一片区域就必然
  /// 互相误触 —— 想点芯片改选中,结果压到 ⊕ 上把整批搬走了。分开之后,
  /// 选择阶段根本没有 ⊕ 可点,落位阶段点芯片也不会改选中。
  ///
  /// 靶子仍是 ⊕ 本身,**没有**放大成整片区域:大靶子换来的是另一种误触
  /// (随手一点就搬走),而选择阶段已经不会被 ⊕ 干扰,不需要再拿命中率换。
  final bool placing, showInput;

  /// 长按某颗芯片:直接进落位阶段(见外层 `_chipLongPress`)。
  final void Function(int index) onLongPressChip;

  /// 尾部输入框(页面持有:补全管线要读它的文本)。
  final ChipInputController input;
  final ValueChanged<String> onTextEdited;
  final FocusNode inputFocus;

  /// 每次输入:页面据此跑补全,并在遇到逗号时把前半截落成标签。
  final ValueChanged<String> onInputChanged;

  /// 回车/完成:整条落成标签。
  final ValueChanged<String> onInputSubmitted;

  /// 译文行开关(编辑器设置的注音开关):关=chip 收成单行。
  final bool showTrans;

  /// 这枚标签的译文是否还在路上(排队/在问)。离线补全模式恒 false ——
  /// 那边没人去问,挂着加载动画等于骗人。
  final bool Function(String name) translating;

  /// 正文字号(编辑器设置 14/16/18):chip 整体大小跟着走,和注音富文本同一档。
  final double fontSize;

  /// Scale names and input text independently of translations and weight badges.
  final double primaryFontScale;

  @override
  State<ChipFlowView> createState() => ChipFlowViewState();
}

class ChipFlowViewState extends State<ChipFlowView>
    with TickerProviderStateMixin {
  double get _primaryFontSize => widget.fontSize * widget.primaryFontScale;

  late TextEditingValue _lastInputValue;
  final _collapsed = <(String, int)>{};
  final _inputKey = GlobalKey();
  final _nameController = TextEditingController();
  final _nameFocus = FocusNode();
  ({String source, int index, int start, int end, _ChipCategory? category})?
  _rename;
  final _hidden = <int>{};
  Map<int, _ChipCategory> _categories = const {};

  @override
  void initState() {
    super.initState();
    widget.input._view = this;
    _lastInputValue = widget.input.value;
    widget.input.addListener(_onInputValue);
  }

  @override
  void didUpdateWidget(ChipFlowView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.categoryScope != widget.categoryScope) {
      _collapsed.clear();
      widget.input.resetTarget();
      _rename = null;
    }
    if (oldWidget.input != widget.input) {
      if (oldWidget.input._view == this) oldWidget.input._view = null;
      widget.input._view = this;
      _rename = null;
      oldWidget.input.removeListener(_onInputValue);
      _lastInputValue = widget.input.value;
      widget.input.addListener(_onInputValue);
    }
  }

  void _onInputValue() {
    final input = widget.input;
    final value = input.value;
    final previous = _lastInputValue;
    _lastInputValue = value;
    // TextField.onChanged skips a commit that only clears the IME range.
    // Finish any deferred comma after EditableText completes its batch edit.
    if (previous.composing.isCollapsed ||
        !value.composing.isCollapsed ||
        previous.text != value.text ||
        !value.text.contains(RegExp(r'[,，\n]'))) {
      return;
    }
    scheduleMicrotask(() {
      if (mounted &&
          widget.showInput &&
          widget.input == input &&
          widget.inputFocus.hasFocus &&
          input.value.composing.isCollapsed &&
          input.text == value.text) {
        widget.onInputChanged(input.text);
      }
    });
  }

  final GlobalKey _stackKey = GlobalKey();
  final List<GlobalKey> _chipKeys = [];
  final Map<int, GlobalKey> _bandKeys = {}; // 组首成员下标 → 组框
  final _dragPortal = OverlayPortalController();
  List<int>? _dragIndices;
  Offset? _dragPoint;
  Offset? _dragOrigin;
  String? _dragText;
  int? _dropGap;
  bool _dragMoved = false;
  Timer? _dragScroll;
  int? _mousePointer;
  bool _addOnDrag = false;
  int? _selectionAnchor;
  Set<int> _selectionBeforeDrag = const {};
  Set<int> _lastDragSelection = const {};
  bool _mouseInterrupted = false;

  void _watchMouse(PointerDownEvent event) {
    if (!widget.desktopDrag ||
        event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryButton) {
      return;
    }
    if (_mousePointer != null) {
      _interruptMouse();
      return;
    }
    _mousePointer = event.pointer;
    _addOnDrag = HardwareKeyboard.instance.isControlPressed;
    _mouseInterrupted = false;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_mouseEvent);
    HardwareKeyboard.instance.addHandler(_mouseKey);
  }

  void _mouseEvent(PointerEvent event) {
    if (event is PointerSignalEvent ||
        event is PointerPanZoomStartEvent ||
        (event is PointerDownEvent && event.pointer != _mousePointer)) {
      _interruptMouse();
    }
  }

  bool _mouseKey(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _interruptMouse();
    }
    return false;
  }

  void _interruptMouse() {
    _mouseInterrupted = true;
    cancelDrag();
  }

  void _releaseMouse(PointerEvent event) {
    if (event.pointer != _mousePointer) return;
    if (event is PointerCancelEvent) _interruptMouse();
    _stopWatchingMouse();
  }

  void _stopWatchingMouse() {
    if (_mousePointer == null) return;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_mouseEvent);
    HardwareKeyboard.instance.removeHandler(_mouseKey);
    _mousePointer = null;
  }

  void _startDrag(int index, Offset point) {
    if (_mouseInterrupted) return;
    if (_addOnDrag) {
      _selectionAnchor = index;
      _selectionBeforeDrag = {...widget.selection};
      _lastDragSelection = _selectionBeforeDrag;
      _dragPoint = _dragOrigin = point;
      _dragText = widget.controller.text;
      widget.onDragChanged?.call(true);
      _selectThrough(index);
      _dragScroll = Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _scrollAtEdge(),
      );
      return;
    }
    final units = topLevelUnits(widget.controller.text, widget.foldBodies);
    final selected = _sel.contains(index) ? {..._sel} : {index};
    if (chipValidGaps(selected, units.length).isEmpty) return;
    widget.onChipTap?.call(index);
    widget.onDragChanged?.call(true);
    widget.onSelectionChanged(selected);
    _moveAnim.value = 1;
    setState(() {
      _startOffsets = const {};
      _dragIndices = selected.toList()..sort();
      _dragText = widget.controller.text;
      _dragPoint = _dragOrigin = point;
      _dragMoved = false;
      _dropGap = index;
    });
    _dragPortal.show();
    _dragScroll = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _scrollAtEdge(),
    );
  }

  Rect? _dragViewport() {
    final scroll = Scrollable.maybeOf(context);
    final box = scroll?.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  int? _gapAt(Offset point) {
    final stack = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stack == null || !stack.hasSize) return null;
    final bounds = stack.localToGlobal(Offset.zero) & stack.size;
    final viewport = _dragViewport();
    if (!bounds.contains(point) ||
        (viewport != null && !viewport.contains(point))) {
      return null;
    }
    // Keep the current slot while the pointer is over its placeholder. This
    // prevents the reflowed neighbours from pushing the target back and forth.
    for (final i in _dragIndices!) {
      if (chipAnchor(i)?.contains(point) ?? false) return _dropGap;
    }
    final count = topLevelUnits(
      widget.controller.text,
      widget.foldBodies,
    ).length;
    double nearest = double.infinity;
    int? gap;
    for (var i = 0; i < count; i++) {
      if (_dragIndices!.contains(i)) continue;
      final rect = chipAnchor(i);
      if (rect == null) continue;
      final before = point.dx < rect.center.dx;
      final dx = point.dx - (before ? rect.left : rect.right);
      final dy = point.dy - point.dy.clamp(rect.top, rect.bottom);
      final distance = dx * dx + dy * dy * 4;
      if (distance < nearest) {
        nearest = distance;
        final category = _categories[i];
        gap = before
            ? i
            : category != null && _collapsed.contains(category.id)
            ? category.end + 1
            : i + 1;
      }
    }
    return gap;
  }

  void _selectThrough(int index) {
    final anchor = _selectionAnchor!;
    final next = {
      ..._selectionBeforeDrag,
      for (var i = math.min(index, anchor); i <= math.max(index, anchor); i++)
        if (!_hidden.contains(i)) i,
    };
    if (!setEquals(next, _lastDragSelection)) {
      _lastDragSelection = next;
      widget.onSelectionChanged(next);
    }
  }

  void _updateDrag(Offset point) {
    if (_selectionAnchor != null) {
      if (_dragText != widget.controller.text) {
        _finishDrag();
        return;
      }
      _dragPoint = point;
      for (var i = 0; i < _chipKeys.length; i++) {
        if (!_hidden.contains(i) && (chipAnchor(i)?.contains(point) ?? false)) {
          _selectThrough(i);
          break;
        }
      }
      return;
    }
    if (_dragIndices == null) return;
    if (widget.controller.text != _dragText) {
      cancelDrag();
      return;
    }
    final gap = _gapAt(point);
    setState(() {
      _dragMoved |= (point - _dragOrigin!).distance > 3;
      _dragPoint = point;
      _dropGap = gap;
    });
  }

  void _scrollAtEdge() {
    final point = _dragPoint;
    final viewport = _dragViewport();
    final scroll = Scrollable.maybeOf(context);
    if (point == null ||
        viewport == null ||
        scroll == null ||
        point.dx < viewport.left ||
        point.dx > viewport.right) {
      return;
    }
    final dy = point.dy - _dragOrigin!.dy;
    final selecting = _selectionAnchor != null;
    final edge = selecting && !widget.scrollable ? 8.0 : 40.0;
    final amount = (!selecting || dy < -4) && point.dy < viewport.top + edge
        ? -(1 - (point.dy - viewport.top) / edge).clamp(0.0, 1.0) * 12
        : (!selecting || dy > 4) && point.dy > viewport.bottom - edge
        ? (1 - (viewport.bottom - point.dy) / edge).clamp(0.0, 1.0) * 12
        : 0.0;
    final position = scroll.position;
    final target = (position.pixels + amount).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;
    position.jumpTo(target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _dragPoint != null) _updateDrag(_dragPoint!);
    });
  }

  void _finishDrag({bool commit = false}) {
    if (_selectionAnchor != null) {
      _selectionAnchor = null;
      _dragScroll?.cancel();
      _dragScroll = null;
      _dragPoint = _dragOrigin = null;
      if (!commit && _dragText == widget.controller.text) {
        widget.onSelectionChanged(_selectionBeforeDrag);
      }
      _dragText = null;
      widget.onDragChanged?.call(false);
      return;
    }
    if (_dragIndices == null) return;
    final gap = _dropGap;
    final canMove =
        commit &&
        _dragMoved &&
        gap != null &&
        _dragText == widget.controller.text;
    _dragScroll?.cancel();
    _dragScroll = null;
    _dragPortal.hide();
    setState(() {
      _dragIndices = null;
      _dragPoint = _dragOrigin = null;
      _dropGap = null;
      _dragText = null;
    });
    if (canMove) _insert(gap);
    widget.onDragChanged?.call(false);
  }

  void cancelDrag() => _finishDrag();

  Widget _dragOverlay(BuildContext context, OverlayChildLayoutInfo info) {
    if (_dragIndices == null ||
        _dragPoint == null ||
        _dragText != widget.controller.text) {
      return const SizedBox.shrink();
    }
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final units = topLevelUnits(widget.controller.text, widget.foldBodies);
    return IgnorePointer(
      child: CustomSingleChildLayout(
        delegate: _ChipFeedbackLayout(overlay.globalToLocal(_dragPoint!)),
        child: Material(
          key: const ValueKey('desktop-chip-drag-feedback'),
          elevation: 6,
          borderRadius: BorderRadius.circular(10),
          color: context.scheme.surfaceContainerLow,
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final i in _dragIndices!.take(8))
                  if (i < units.length)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 6,
                        ),
                        child: Text(
                          units[i].isFold
                              ? '#${units[i].fold!.name}'
                              : units[i].tok!.name,
                          style: TextStyle(
                            fontSize: _primaryFontSize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                if (_dragIndices!.length > 8)
                  Text(context.l10n.itemsCount(_dragIndices!.length)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Rect? chipRows() {
    // 结束标记和收起的成员没有渲染框，末尾也可能留有已删除词条的 key。
    final visible = _chipKeys.indexed.where((e) => e.$2.currentContext != null);
    final first = visible.firstOrNull;
    if (first == null) return null;
    final a = chipAnchor(first.$1);
    final b = chipAnchor(visible.last.$1);
    return a == null || b == null ? null : a.expandToInclude(b);
  }

  Rect? chipAnchor(int index) {
    if (index < 0 || index >= _chipKeys.length) return null;
    final box =
        _chipKeys[index].currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  List<(int, Offset)> _anchors = const []; // (gap, 加号中心) 内容坐标

  // FLIP 插入动画:每颗 chip 从旧槽位滑到新槽位(不闪跳)。
  late final AnimationController _moveAnim =
      AnimationController(vsync: this, duration: Motion.medium)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed &&
              mounted &&
              _startOffsets.isNotEmpty) {
            setState(() => _startOffsets = const {});
          }
        });
  Map<int, Offset> _startOffsets = const {}; // 单元下标 → 起始位移(内容坐标)

  /// 译文加载态的脉动:整片 chip 共用一个 ticker,且只在**真有词在等**时才转
  /// (没人等还空转 = 白烧一整屏的帧)。
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 820),
  );
  bool _pulsing = false;

  @override
  void dispose() {
    if (widget.input._view == this) widget.input._view = null;
    _nameController.dispose();
    _nameFocus.dispose();
    widget.input.removeListener(_onInputValue);
    _dragScroll?.cancel();
    _stopWatchingMouse();
    _moveAnim.dispose();
    _pulse.dispose();
    super.dispose();
  }

  /// 起停脉动。**必须挪到帧后**:repeat/stop 会同步 notifyListeners,
  /// build 期间通知已经挂上的 AnimatedBuilder 会撞 markNeedsBuild 断言。
  void _syncPulse(bool on) {
    if (on == _pulsing) return;
    _pulsing = on;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pulsing) {
        _pulse.repeat(reverse: true);
      } else {
        _pulse.stop();
      }
    });
  }

  Set<int> get _sel => widget.selection;

  final _keep = KeepInViewTracker();
  int? _focusChip;

  void _focusOn(int i) {
    _focusChip = i;
    _keep.arm();
  }

  void _revealFocusChip() {
    final i = _focusChip;
    if (i == null || !_sel.contains(i) || i >= _chipKeys.length) return;
    final box = _chipKeys[i].currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    box.showOnScreen(
      rect: const EdgeInsets.all(12).inflateRect(Offset.zero & box.size),
    );
  }

  void _tapChip(int i) {
    widget.onChipTap?.call(i);
    Haptics.selection();
    // 在途滑动先归位并清位移,保证下次插入量到干净布局
    if (_startOffsets.isNotEmpty) {
      _moveAnim.value = 1;
      _startOffsets = const {};
    }
    final next = {...widget.selection};
    if (!next.remove(i)) {
      next.add(i);
      _focusOn(i);
    }
    widget.onSelectionChanged(next);
  }

  /// 量各 chip 相对 Stack 的矩形(未布局返回 null)。
  List<Rect>? _measureRects(int count) {
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null) return null;
    final rects = <Rect>[];
    for (var i = 0; i < count; i++) {
      final b = _chipKeys[i].currentContext?.findRenderObject() as RenderBox?;
      if (b == null || !b.hasSize) return null;
      final tl = b.localToGlobal(Offset.zero, ancestor: stackBox);
      rects.add(tl & b.size);
    }
    return rects;
  }

  void _insert(int gap) {
    final sel = _sel.toList()..sort();
    if (sel.isEmpty) return;
    Haptics.medium();
    final n = topLevelUnits(widget.controller.text, widget.foldBodies).length;
    // 收前先把在途动画归位(value=1 → 现有 Transform 位移为 0,量到干净布局)
    _moveAnim.value = 1;
    final oldRects = _measureRects(n);
    widget.onMove(gap); // 改文本 + 清选中 → 触发重建(chip 跳到新槽)
    if (oldRects == null) return; // 量不到就不动画,内容已更新

    // 新下标 j 处的 chip 来自旧下标 order[j] —— 与 moveUnits 同一套换算
    var at = 0;
    for (var i = 0; i < gap && i < n; i++) {
      if (!_selWas(sel, i)) at++;
    }
    final order = [
      for (var i = 0; i < n; i++)
        if (!_selWas(sel, i)) i,
    ]..insertAll(at.clamp(0, n - sel.length), sel);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final newRects = _measureRects(n);
      if (newRects == null) return;
      final starts = <int, Offset>{};
      for (var j = 0; j < n; j++) {
        final delta = oldRects[order[j]].topLeft - newRects[j].topLeft;
        if (delta.distance > 0.5) starts[j] = delta;
      }
      if (starts.isEmpty) return;
      setState(() => _startOffsets = starts);
      _moveAnim.forward(from: 0);
    });
  }

  static bool _selWas(List<int> sorted, int i) => sorted.contains(i);

  /// 布局后按 chip 实际位置计算间隙加号锚点(浮层,不占 Wrap 位——
  /// 加号出现/消失时 chip 一动不动)。结果收敛才 setState,防循环。
  void _scheduleAnchors(int count, List<UnitGroup> groups) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final sel = _sel;
      // 落位阶段的 ⊕ 跟着选中实时重算:加减选中之后能落的位置本来就变了。
      final gaps = widget.placing ? chipValidGaps(sel, count) : const <int>{};
      if (gaps.isEmpty) {
        if (_anchors.isNotEmpty) setState(() => _anchors = const []);
        return;
      }
      final stackBox =
          _stackKey.currentContext?.findRenderObject() as RenderBox?;
      if (stackBox == null) return;
      final rects = <Rect>[];
      for (final k in _chipKeys.take(count)) {
        final b = k.currentContext?.findRenderObject() as RenderBox?;
        if (b == null || !b.hasSize) return;
        final tl = b.localToGlobal(Offset.zero, ancestor: stackBox);
        rects.add(tl & b.size);
      }
      Rect? bandRect(UnitGroup b) {
        final box =
            _bandKeys[b.first]?.currentContext?.findRenderObject()
                as RenderBox?;
        if (box == null || !box.hasSize) return null;
        return box.localToGlobal(Offset.zero, ancestor: stackBox) & box.size;
      }

      final next = <(int, Offset)>[];
      for (var g = 0; g <= rects.length; g++) {
        if (!gaps.contains(g)) continue;
        Offset pos;
        if (g == rects.length) {
          final r = rects.last;
          pos = Offset(r.right + 4, r.center.dy);
        } else {
          final r = rects[g];
          pos = Offset(r.left - 4, r.center.dy);
        }
        // 组框边上的 ⊕ 按落下后在框内还是框外摆
        Offset? edge;
        for (final b in groups) {
          if (g == b.last + 1 &&
              joinsGroupOnMove(b.first, b.last, sel, g, count)) {
            final r = rects[b.last];
            edge = Offset(r.right + 4, r.center.dy);
          }
        }
        if (edge == null) {
          for (final b in groups) {
            final atFirst = g == b.first;
            if (!atFirst && !(g == count && g == b.last + 1)) continue;
            if (atFirst && joinsGroupOnMove(b.first, b.last, sel, g, count)) {
              continue;
            }
            final band = bandRect(b);
            if (band == null) continue;
            edge = atFirst
                ? Offset(band.left - 4, rects[g].center.dy)
                : Offset(band.right + 4, rects[b.last].center.dy);
          }
        }
        pos = edge ?? pos;
        next.add((g, Offset(pos.dx.clamp(12.0, double.maxFinite), pos.dy)));
      }
      if (!_sameAnchors(next)) setState(() => _anchors = next);
    });
  }

  bool _sameAnchors(List<(int, Offset)> next) {
    if (next.length != _anchors.length) return false;
    for (var i = 0; i < next.length; i++) {
      if (next[i] != _anchors[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<Notification>(
      onNotification: (n) {
        if (widget.scrollable && _keep.update(n)) _revealFocusChip();
        return false;
      },
      child: OverlayPortal.overlayChildLayoutBuilder(
        controller: _dragPortal,
        overlayChildBuilder: _dragOverlay,
        child: Listener(
          onPointerDown: _watchMouse,
          onPointerMove: (event) {
            if (event.pointer == _mousePointer &&
                event.buttons != kPrimaryButton) {
              _interruptMouse();
            }
          },
          onPointerUp: _releaseMouse,
          onPointerCancel: _releaseMouse,
          child: AnimatedBuilder(
            animation: Listenable.merge([widget.controller, _moveAnim]),
            builder: (context, _) {
              final text = widget.controller.text;
              if (_dragIndices != null && _dragText != text) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) cancelDrag();
                });
              }
              final units = topLevelUnits(text, widget.foldBodies);
              final sel = {
                for (final i in _sel)
                  if (i < units.length) i,
              };
              while (_chipKeys.length < units.length) {
                _chipKeys.add(GlobalKey());
              }
              final groups = unitGroups(text, units);
              _categories = widget.desktopDrag
                  ? _chipCategories(text, units, groups)
                  : const {};
              if (_rename?.source != text) _rename = null;
              if (_collapsed.isNotEmpty || widget.input.inCategory) {
                final current = _categories.values.map((c) => c.id).toSet();
                _collapsed.retainAll(current);
                if (!current.contains(widget.input._target)) {
                  widget.input.resetTarget();
                }
              }
              _scheduleAnchors(units.length, groups);
              bool pendingOf(TopUnit u) =>
                  widget.showTrans &&
                  !u.isFold &&
                  u.tok!.trans == null &&
                  widget.translating(u.tok!.name);
              _syncPulse(units.any(pendingOf));
              final t = Curves.easeOutCubic.transform(_moveAnim.value);
              return GestureDetector(
                // 没选中时点空白 = 聚焦输入框:芯片之间的缝隙本来什么也不是,
                // 让它接管「我要接着打字」这个最高频的意图。
                // 选中着东西时它什么也不做 —— 理由见 [_tapBlank]。
                behavior: HitTestBehavior.opaque,
                onTap: _tapBlank,
                child: EditorBody(
                  // 一屏放得下也照样接拖动:编辑页滚动收起顶栏后,靠「顶上往下拽」
                  // 放出来(见 ChromeScrollTracker)
                  scrollable: widget.scrollable,
                  controller: widget.scrollController,
                  padding: widget.padding,
                  child: Stack(
                    key: _stackKey,
                    clipBehavior: Clip.none,
                    children: [
                      Align(
                        alignment: Alignment.topLeft,
                        child: Wrap(
                          // 缝只要够把两颗分开就行:chip 自带底色和边框,靠不上
                          // 留白来断句。横向比纵向再紧一档 —— 一行里缝出现的次数
                          // 多得多,同样的数看着就更松。
                          spacing: 6,
                          runSpacing: widget.desktopDrag ? 6 : 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ..._rows(text, units, groups, sel, pendingOf, t),
                            if (widget.showInput)
                              widget.input.inCategory
                                  ? _inputHere(null)
                                  : _inputBox(units.isEmpty),
                          ],
                        ),
                      ),
                      if (sel.isNotEmpty)
                        for (final (g, pos) in _anchors)
                          Positioned(
                            left: pos.dx - 15,
                            top: pos.dy - 15,
                            child: _PlusDot(onTap: () => _insert(g)),
                          ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// 点空白。**选中着东西时什么都不做** —— 这是有意的。
  ///
  /// 插入点 ⊕ 只有 30px,浮在缝隙上;而缝隙以外的一切都是这块空白。原来这里
  /// 会清空选中,于是「⊕ 点歪几个像素」的代价是**辛苦选的一批全没了**,
  /// 收益和代价完全不对称 —— 拖动那套点歪最多是落错位置(还有撤销),
  /// 所以用户宁可要拖动。把代价拉平比换手势更要紧。
  ///
  /// 取消选中改走显式入口:面板右上的 ✕、返回键(见 editor_page 的 PopScope)、
  /// 或者再点一次那几枚芯片。选中态下也不抢焦点:那会弹起键盘挡住底部面板。
  void _tapBlank() {
    if (_sel.isNotEmpty) return;
    widget.inputFocus.requestFocus();
  }

  /// 尾部输入框。Wrap 里的孩子拿不到「本行剩余宽度」,所以给定宽:空正文时
  /// 占满一行(那时它就是整个编辑区),有词条时 [_kInputWidth] 跟在最后一颗
  /// chip 后面,放不下自动换行。文本超出宽度由 TextField 自己横向滚。
  Future<void> _pasteInput() async {
    final input = widget.input;
    final before = input.value;
    final target = input._target;
    final promptBefore = widget.controller.value;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    // A tab/focus change while the clipboard is being read must not submit into
    // another prompt. Ordinary typing and IME composition keep their old behavior.
    if (!mounted ||
        widget.input != input ||
        input.value != before ||
        input._target != target ||
        widget.controller.value != promptBefore ||
        !widget.inputFocus.hasFocus ||
        data?.text == null ||
        data!.text!.isEmpty) {
      return;
    }
    final selection = before.selection;
    final start = selection.isValid ? selection.start : before.text.length;
    final end = selection.isValid ? selection.end : before.text.length;
    final body = chipInputBody(
      before.text.replaceRange(start, end, data.text!),
    );
    input.value = TextEditingValue(
      text: '$kChipInputPad$body',
      selection: TextSelection.collapsed(
        offset: body.length + kChipInputPad.length,
      ),
    );
    // Submit the whole batch once, so commas inside weighted groups stay intact
    // and the paste can be undone in one step.
    widget.onInputSubmitted(body);
    widget.inputFocus.requestFocus();
  }

  Widget _inputBox(bool empty) {
    final scheme = context.scheme;
    final fs = _primaryFontSize;
    const pad = EdgeInsets.symmetric(vertical: 7);
    final hintStyle = TextStyle(fontSize: fs, color: scheme.outline);
    return SizedBox(
      key: _inputKey,
      width: empty ? double.infinity : _kInputWidth,
      child: Stack(
        children: [
          // 占位提示自己画:框里常驻 [kChipInputPad],TextField 眼里永远非空,
          // 自带的 hintText 一次都不会出现。跟着 input 重建 —— 打第一个字就得
          // 让位,而页面不保证每次击键都 setState。
          AnimatedBuilder(
            animation: widget.input,
            builder: (_, _) => chipInputBody(widget.input.text).isEmpty
                ? Padding(
                    padding: pad,
                    child: Text(
                      empty
                          ? context.l10n.chipInputHint
                          : widget.input.inCategory
                          ? context.l10n.enterPromptHint
                          : context.l10n.addMore,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: hintStyle,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Actions(
            actions: {
              PasteTextIntent: CallbackAction<PasteTextIntent>(
                onInvoke: (_) {
                  unawaited(_pasteInput());
                  return null;
                },
              ),
            },
            child: TextField(
              controller: widget.input,
              focusNode: widget.inputFocus,
              onChanged: widget.onInputChanged,
              onSubmitted: (v) {
                widget.onInputSubmitted(chipInputBody(v));
                widget.inputFocus.requestFocus(); // 落一枚接着打下一枚
              },
              textInputAction: TextInputAction.done,
              contextMenuBuilder: (context, state) =>
                  AdaptiveTextSelectionToolbar.buttonItems(
                    anchors: state.contextMenuAnchors,
                    buttonItems: [
                      for (final item in state.contextMenuButtonItems)
                        item.type == ContextMenuButtonType.paste
                            ? ContextMenuButtonItem(
                                type: item.type,
                                onPressed: () {
                                  state.hideToolbar();
                                  unawaited(_pasteInput());
                                },
                              )
                            : item,
                    ],
                  ),
              style: TextStyle(fontSize: fs, color: scheme.onSurface),
              cursorColor: scheme.primary,
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: pad,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chipFor(
    String text,
    TopUnit u,
    int i,
    Set<int> sel,
    bool translating,
    double band,
    _ChipCategory? category,
  ) {
    final Key? chipKey = widget.desktopDrag ? null : _chipKeys[i];
    final VoidCallback? longPress = widget.desktopDrag
        ? null
        : () {
            widget.onChipTap?.call(i);
            _focusOn(i);
            widget.onLongPressChip(i);
          };
    final Widget chip;
    if (u.isFold) {
      final members = parseToks(widget.foldBodies[u.fold!.name] ?? '');
      chip = _FoldChip(
        key: chipKey,
        name: u.fold!.name,
        icon: widget.controller.foldIcons[u.fold!.name],
        count: members.length,
        disabled: allFoldMembersDisabled(members),
        onDoubleTap: widget.onFoldDoubleTap == null
            ? null
            : () => widget.onFoldDoubleTap!(i),
        fontSize: widget.fontSize,
        primaryFontSize: _primaryFontSize,
        selected: sel.contains(i),
        onTap: () => _tapChip(i),
        onLongPress: longPress,
      );
    } else {
      final tok = u.tok!;
      if (_rename?.index == i && _rename?.category == null) {
        return _renameBox(i);
      }
      chip = _TagChip(
        key: chipKey,
        onSecondaryTap: widget.desktopDrag
            ? () => _beginRename(i, tok, category)
            : null,
        tok: tok,
        desktop: widget.desktopDrag,
        label: category?.displayName(i, tok.name) ?? tok.name,
        sd: isSdWeightSeg(text.substring(tok.segStart, tok.segEnd)),
        showTrans: widget.showTrans,
        translating: translating,
        pulse: _pulse,
        fontSize: widget.fontSize,
        primaryFontSize: _primaryFontSize,
        band: band,
        selected: sel.contains(i),
        onTap: () => _tapChip(i),
        onLongPress: longPress,
      );
    }
    if (!widget.desktopDrag) return chip;
    final moving = _dragIndices?.contains(i) ?? false;
    return RawGestureDetector(
      key: _chipKeys[i],
      gestures: {
        PrimaryMouseDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<
              PrimaryMouseDragGestureRecognizer
            >(PrimaryMouseDragGestureRecognizer.new, (gesture) {
              gesture.onStart = (details) =>
                  _startDrag(i, details.globalPosition);
              gesture.onUpdate = (details) =>
                  _updateDrag(details.globalPosition);
              gesture.onEnd = (_) => _finishDrag(commit: true);
              gesture.onCancel = cancelDrag;
            }),
      },
      child: MouseRegion(
        cursor: moving ? SystemMouseCursors.grabbing : SystemMouseCursors.click,
        child: CustomPaint(
          key: moving ? ValueKey('desktop-chip-drop-preview-$i') : null,
          foregroundPainter: moving
              ? _ChipDropOutline(context.scheme.primary)
              : null,
          child: Opacity(opacity: moving ? .35 : 1, child: chip),
        ),
      ),
    );
  }

  void _beginRename(int index, Tok tok, _ChipCategory? category) {
    if (_dragIndices != null || widget.input.composing) return;
    widget.onChipTap?.call(index);
    if (_sel.isNotEmpty) widget.onSelectionChanged({});
    final name = category?.displayName(index, tok.name) ?? tok.name;
    // 只选中可见的词。保留同一逗号段内的类别标记、artist: 前缀和外层权重。
    var end = tok.nameEnd;
    if (category != null &&
        index == category.end &&
        tok.name.endsWith(category.marker)) {
      end =
          tok.nameStart +
          tok.name
              .substring(0, tok.name.length - category.marker.length)
              .trimRight()
              .length;
    }
    _startNameInput(index, name, end);
  }

  void _beginCategoryRename(_ChipCategory category) {
    if (_dragIndices != null || widget.input.composing) return;
    widget.onChipTap?.call(category.start);
    if (_sel.isNotEmpty) widget.onSelectionChanged({});
    final name = category.marker.substring(1, category.marker.length - 1);
    _startNameInput(category.start, name, name.length, category: category);
  }

  void _startNameInput(
    int index,
    String name,
    int end, {
    _ChipCategory? category,
  }) {
    _nameController.value = TextEditingValue(
      text: name,
      selection: TextSelection(baseOffset: 0, extentOffset: name.length),
    );
    setState(
      () => _rename = (
        source: widget.controller.text,
        index: index,
        start: end - name.length,
        end: end,
        category: category,
      ),
    );
    _nameFocus.requestFocus();
  }

  void _deleteEmpty(_ChipCategory category) {
    if (!category.isEmpty || _dragIndices != null || widget.input.composing) {
      return;
    }
    if (widget.input._target == category.id &&
        chipInputBody(widget.input.text).trim().isNotEmpty) {
      widget.inputFocus.requestFocus();
      return;
    }
    final source = widget.controller.text;
    final units = topLevelUnits(source, widget.foldBodies);
    final current = _chipCategories(
      source,
      units,
      unitGroups(source, units),
    )[category.start];
    if (current == null || !current.isEmpty || current.id != category.id) {
      return;
    }
    final next = deleteUnits(source, widget.foldBodies, {
      current.start,
      current.end,
    }).$1;
    widget.onChipTap?.call(current.start);
    if (_sel.isNotEmpty) widget.onSelectionChanged({});
    _changeCategory(next, current, deleting: true);
  }

  // 改名、删除都会影响同名组序号。按原来的位置迁移折叠状态和组内输入目标。
  void _changeCategory(
    String next,
    _ChipCategory edited, {
    bool deleting = false,
  }) {
    final units = topLevelUnits(next, widget.foldBodies);
    final groups = _chipCategories(next, units, unitGroups(next, units));
    final collapsed = <(String, int)>{};
    (String, int)? target;
    for (final old in _categories.values) {
      if (deleting && old.start == edited.start) continue;
      final shift = deleting && old.start > edited.end
          ? edited.end - edited.start + 1
          : 0;
      final group = groups[old.start - shift];
      // 新名字与组内普通标记相撞时，不把原组截成两半。
      if (group == null || group.end != old.end - shift) return;
      if (_collapsed.contains(old.id)) collapsed.add(group.id);
      if (widget.input._target == old.id) target = group.id;
    }
    _collapsed
      ..clear()
      ..addAll(collapsed);
    widget.input._target = target;
    widget.onTextEdited(next);
  }

  void _finishRename({bool cancel = false}) {
    final edit = _rename;
    if (edit == null) return;
    setState(() => _rename = null);
    var name = _nameController.text.trim();
    if (cancel || name.isEmpty || edit.source != widget.controller.text) return;
    if (edit.category case final category?) {
      final next = _renameMarkers(
        edit.source,
        topLevelUnits(edit.source, widget.foldBodies),
        category,
        name,
      );
      if (next != null) _changeCategory(next, category);
      return;
    }
    if (edit.source.substring(0, edit.start).trimRight().endsWith('artist:') &&
        name.startsWith('artist:')) {
      name = name.substring('artist:'.length).trimLeft();
    }
    if (name.isEmpty) return;
    final next = edit.source.replaceRange(edit.start, edit.end, name);
    if (next != edit.source) widget.onTextEdited(next);
  }

  Widget _renameBox(int i, {bool header = false}) => _nameBox(
    context,
    index: i,
    keyLabel: header ? 'chip-category' : 'chip',
    header: header,
    controller: _nameController,
    focusNode: _nameFocus,
    fontSize: _primaryFontSize,
    controlKey: header ? null : _chipKeys[i],
    finish: ({bool cancel = false}) {
      if (mounted && _rename?.index == i) _finishRename(cancel: cancel);
    },
  );

  void _chooseTarget(_ChipCategory? group, {bool focus = true}) {
    final input = widget.input;
    if (input.composing) return;
    if (input._target != group?.id &&
        chipInputBody(input.text).trim().isNotEmpty) {
      widget.onInputSubmitted(input.text);
    }
    if (_sel.isNotEmpty) widget.onSelectionChanged({});
    setState(() {
      input._target = group?.id;
      if (group != null) _collapsed.remove(group.id);
    });
    if (!focus) {
      widget.inputFocus.unfocus();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || input != widget.input || input._target != group?.id) {
        return;
      }
      widget.inputFocus.requestFocus();
      final box = _inputKey.currentContext;
      if (box != null) {
        Scrollable.ensureVisible(
          box,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  Widget _inputHere(_ChipCategory? group) {
    final scheme = context.scheme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: ValueKey(
          group == null
              ? 'chip-input-tail'
              : 'chip-category-empty-${group.start}',
        ),
        onTap: () => _chooseTarget(group),
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
          child: Text(
            group == null ? context.l10n.addMore : context.l10n.enterPromptHint,
            style: TextStyle(color: scheme.outline, fontSize: _primaryFontSize),
          ),
        ),
      ),
    );
  }

  void _toggleCategory(_ChipCategory category) {
    if (_dragIndices != null || _selectionAnchor != null) return;
    final closing = !_collapsed.contains(category.id);
    if (closing && widget.input._target == category.id) {
      if (widget.input.composing) return;
      _chooseTarget(null, focus: false);
    }
    setState(() {
      if (closing) {
        _collapsed.add(category.id);
      } else {
        _collapsed.remove(category.id);
      }
    });
    if (closing && _sel.isNotEmpty) {
      final remaining = {..._sel}
        ..removeWhere((i) => i >= category.start && i <= category.end);
      if (remaining.length != _sel.length) widget.onSelectionChanged(remaining);
    }
  }

  /// 落位阶段里被选中的那几枚是**搬运物**:淡出读作「已拿起」,好让用户一眼
  /// 分清「要搬的」和「可以落在哪儿」。点击本身由 [_tapChip] 挡掉。
  /// 铺 Wrap 的孩子:被同一个权重罩着的连续几枚收进一只 [_GroupBand],
  /// 其余原样单颗上。**下标不变** —— 组只是套了层框,`_chipKeys[i]`、选中集、
  /// 落点 ⊕ 那一套照旧按顶层单元下标算,框里框外一视同仁。
  List<Widget> _rows(
    String text,
    List<TopUnit> units,
    List<UnitGroup> groups,
    Set<int> sel,
    bool Function(TopUnit u) pendingOf,
    double t,
  ) {
    final members = <int, _ChipCategory>{};
    _hidden.clear();
    for (final c in _categories.values) {
      final collapsed = _collapsed.contains(c.id);
      for (var k = c.start; k <= c.end; k++) {
        if (collapsed || k < c.first || k > c.last) {
          _hidden.add(k);
        } else {
          members[k] = c;
        }
      }
    }
    List<int>? order;
    if (_dragIndices != null && _dragText == text) {
      final moving = _dragIndices!.where((i) => i < units.length).toList();
      order = [
        for (var i = 0; i < units.length; i++)
          if (!moving.contains(i)) i,
      ];
      final gap = _dropGap ?? moving.first;
      final at = order.where((i) => i < gap).length;
      order.insertAll(at, moving);
    }
    // own=false:这颗的选中态归外面那只框管,高亮和落位半透明都别再来一遍。
    Widget one(int i, double band, {bool own = true}) {
      final mine = own ? sel : const <int>{};
      return _slide(
        i,
        t,
        _place(
          i,
          mine,
          _chipFor(
            text,
            units[i],
            i,
            mine,
            pendingOf(units[i]),
            band,
            members[i],
          ),
        ),
      );
    }

    final out = <Widget>[];
    var categoryEnd = -2;
    _ChipCategory? open;
    void finishGroup() {
      final group = open;
      open = null;
      if (group == null || !widget.showInput || _collapsed.contains(group.id)) {
        return;
      }
      if (widget.input._target == group.id) {
        out.add(_inputBox(false));
      } else if (group.isEmpty) {
        out.add(_inputHere(group));
      }
    }

    for (var slot = 0; slot < units.length; slot++) {
      final i = order?[slot] ?? slot;
      final category = _categories[i];
      if (category != null || i > categoryEnd && open != null) finishGroup();
      if (category != null) {
        open = category;
        if (categoryEnd == i - 1) {
          out.add(_categoryDivider(context, 'chip', i));
        }
        categoryEnd = category.end;
        out.add(
          _CategoryHeader(
            key: _hidden.contains(i) ? _chipKeys[i] : null,
            group: category,
            translation: widget.showTrans && i < category.first
                ? units[i].tok?.trans
                : null,
            fontSize: widget.fontSize,
            collapsed: _collapsed.contains(category.id),
            onTap: () => _toggleCategory(category),
            onAdd: widget.showInput ? () => _chooseTarget(category) : null,
            onRename: () => _beginCategoryRename(category),
            onDelete: category.isEmpty && widget.showInput
                ? () => _deleteEmpty(category)
                : null,
            editor: _rename?.category?.id == category.id
                ? _renameBox(i, header: true)
                : null,
          ),
        );
      }
      if (_hidden.contains(i)) continue;
      if (order != null) {
        out.add(
          _chipFor(
            text,
            units[i],
            i,
            const {},
            pendingOf(units[i]),
            1,
            members[i],
          ),
        );
        continue;
      }
      // 正文里的换行在这儿断行:芯片模式**不新增**排版能力,只是把注音模式
      // 已经存在的分段照着显示出来 —— 否则用户粘进来的多段提示词在这边糊成
      // 一片,一切回去又变回三段,同一份文本两种样子。
      //
      // 分隔符本来就一直留在原文里(topLevelUnits 只圈标签本身,不碰缝隙),
      // 所以这里只是读,不写。
      if (i == categoryEnd + 1) {
        out.add(const _LineBreak());
      } else if (i != members[i]?.first) {
        final gap = _newlinesBefore(text, units, i);
        if (gap > 0) out.add(_LineBreak(blank: gap > 1));
      }

      final g = groups.where((r) => r.first == i).firstOrNull;
      if (g == null) {
        out.add(one(i, 1));
        continue;
      }
      // 「选中整组」把成员一次收齐 —— 那时选中的是**这只框**,里头几颗回到
      // 常态。每颗各自再高亮一遍既吵,也说不清选中的到底是框还是某一颗。
      final whole = g.coversExactly(sel.toList()..sort());
      final band = _GroupBand(
        mult: g.mult,
        desktop: widget.desktopDrag,
        fontSize: widget.fontSize,
        selected: whole,
        children: [
          for (var k = g.first; k <= g.last; k++) one(k, g.mult, own: !whole),
        ],
      );
      // 整只被拿起来时整只压暗 —— 和单颗芯片落位时一个待遇
      out.add(
        KeyedSubtree(
          key: _bandKeys.putIfAbsent(g.first, GlobalKey.new),
          child: widget.placing && whole
              ? Opacity(opacity: .45, child: band)
              : band,
        ),
      );
      slot = g.last;
    }
    finishGroup();
    if (categoryEnd == units.length - 1 && widget.showInput) {
      out.add(const _LineBreak());
    }
    return out;
  }

  /// 第 [i] 枚之前的缝里有几个换行(0 = 不断行)。
  ///
  /// 只看**紧邻的**上一枚到这一枚之间那段原文;第 0 枚看的是正文开头到它之前
  /// (粘贴进来常带一个前导空行,那也是用户的排版)。
  int _newlinesBefore(String text, List<TopUnit> units, int i) {
    final from = i == 0 ? 0 : units[i - 1].end;
    final gap = text.substring(from, units[i].start);
    var n = 0;
    for (var k = 0; k < gap.length; k++) {
      if (gap[k] == '\n') n++;
    }
    return n;
  }

  Widget _place(int i, Set<int> sel, Widget chip) =>
      widget.placing && sel.contains(i)
      ? Opacity(opacity: .45, child: chip)
      : chip;

  /// FLIP:动画中把第 [i] 颗 chip 从起始位移滑回 0(paint-time,不改布局)。
  Widget _slide(int i, double t, Widget child) {
    final start = _startOffsets[i];
    if (start == null || t >= 1) return child;
    return Transform.translate(offset: start * (1 - t), child: child);
  }
}

/// Keep the mouse feedback inside the window without intercepting input.
class _ChipFeedbackLayout extends SingleChildLayoutDelegate {
  _ChipFeedbackLayout(this.pointer);
  final Offset pointer;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.min(360, math.max(0, constraints.maxWidth - 16)),
        maxHeight: math.min(220, math.max(0, constraints.maxHeight - 16)),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (pointer.dx + 14).clamp(
      8.0,
      math.max(8.0, size.width - childSize.width - 8),
    ),
    (pointer.dy + 14).clamp(
      8.0,
      math.max(8.0, size.height - childSize.height - 8),
    ),
  );

  @override
  bool shouldRelayout(_ChipFeedbackLayout oldDelegate) =>
      oldDelegate.pointer != pointer;
}

class _ChipDropOutline extends CustomPainter {
  _ChipDropOutline(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(8),
        ),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final metric in path.computeMetrics()) {
      for (var offset = 0.0; offset < metric.length; offset += 9) {
        canvas.drawPath(
          metric.extractPath(offset, math.min(offset + 5, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ChipDropOutline oldDelegate) =>
      oldDelegate.color != color;
}

/// Wrap 里的强制断行，blank 为段间空行。
class _LineBreak extends StatelessWidget {
  const _LineBreak({this.blank = false});

  final bool blank;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: double.infinity, height: blank ? 10 : 0.01);
}

/// 单词和共享权重的外框沿用同一条强度曲线，桌面端使用较浅的色带。
Color _desktopChipFill(BuildContext context, Color? wash) {
  final base = Theme.of(context).brightness == Brightness.dark
      ? context.scheme.surfaceContainerHigh
      : context.scheme.surfaceContainerLowest;
  return wash == null
      ? base
      : Color.alphaBlend(wash.withValues(alpha: wash.a * .4), base);
}

Widget _desktopWeight(
  BuildContext context,
  double mult,
  double fontSize, {
  bool muted = false,
}) {
  final palette = context.editor;
  final color = muted
      ? context.scheme.onSurfaceVariant
      : mult > 1
      ? palette.weightUpWash
      : palette.weightDown;
  return Container(
    padding: const EdgeInsets.only(right: 8),
    margin: const EdgeInsets.only(right: 8),
    decoration: BoxDecoration(
      border: Border(right: BorderSide(color: color.withValues(alpha: .35))),
    ),
    child: Text(
      '${fmtMult(mult)}×',
      style: TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: fontSize - _kTransDrop,
        color: color,
      ),
    ),
  );
}

/// 共享倍率只在框头显示一次。各成员仍可独立点选、拖动和调整权重。
class _GroupBand extends StatelessWidget {
  final bool desktop;

  const _GroupBand({
    required this.desktop,
    required this.mult,
    required this.fontSize,
    required this.selected,
    required this.children,
  });

  final double mult;
  final double fontSize;

  /// 成员被一次选齐(词条栏的「选中整组」)= 选中的是整只框。
  /// 这时它接管高亮,搬动也带着记号一起走(见 [moveUnits])。
  final bool selected;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final pal = context.editor;
    final scheme = context.scheme;
    final up = mult > 1;
    final i = pal.weightIntensity(mult);
    final line = up ? pal.weightUpBorder : pal.weightDownBorder;
    // 组与单标签使用相同强度，不能把组额外淡化。
    final wash = pal.weightWash(mult);
    final pad = desktop ? 1.0 : fontSize * 0.3;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected
            ? scheme.primaryContainer
            : desktop
            ? _desktopChipFill(context, wash)
            : wash == null
            ? null
            : Color.alphaBlend(wash, scheme.surfaceContainerHigh),
        border: Border.all(
          color: selected
              ? scheme.primary
              : line.withValues(alpha: .35 + i * .3),
          width: selected ? 2 : 1,
        ),
        borderRadius: BorderRadius.circular(fontSize * 0.7),
      ),
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: Wrap(
          spacing: desktop ? 0 : 6,
          runSpacing: desktop ? 2 : 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (desktop)
              Padding(
                padding: const EdgeInsets.only(left: 7),
                child: _desktopWeight(context, mult, fontSize, muted: selected),
              )
            else
              Padding(
                // 读数贴着左边那道框,和第一颗芯片之间留出与缝同宽的距离
                padding: EdgeInsets.only(left: pad * 0.5),
                child: Text(
                  '${fmtMult(mult)}×',
                  style: TextStyle(
                    fontSize: fontSize - _kTransDrop,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurface,
                  ),
                ),
              ),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// 折叠 chip:和普通标签同款外观(单行,主色系),前缀 `#` 折叠符号 + 成员数。
/// 单击检视、连续双击解散；仍支持作为整体拖动与多选。
class _FoldChip extends StatefulWidget {
  const _FoldChip({
    super.key,
    required this.name,
    required this.icon,
    required this.count,
    required this.disabled,
    required this.fontSize,
    required this.primaryFontSize,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    this.onDoubleTap,
  });

  final String name;
  final IconData? icon;
  final int count;
  final bool disabled;
  final double fontSize;
  final double primaryFontSize;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;

  @override
  State<_FoldChip> createState() => _FoldChipState();
}

class _FoldChipState extends State<_FoldChip> {
  final _tap = ImmediateFoldTap();

  @override
  void dispose() {
    _tap.reset();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final name = widget.name;
    final count = widget.count;
    final fontSize = widget.fontSize;
    final primaryFontSize = widget.primaryFontSize;
    final selected = widget.selected;
    final tint = widget.disabled ? scheme.outline : scheme.primary;
    final strike = widget.disabled ? TextDecoration.lineThrough : null;
    return Material(
      color: widget.disabled
          ? scheme.onSurface.withValues(alpha: .12)
          : selected
          ? scheme.primaryContainer
          : scheme.primary.withValues(alpha: .10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(
          color: selected ? scheme.primary : tint.withValues(alpha: .45),
          width: selected ? 1.6 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _tap.activate(widget.onTap),
        onTapUp: (details) => _tap(
          target: name,
          details: details,
          inspect: widget.onTap,
          unfold: widget.onDoubleTap,
        ),
        onTapCancel: _tap.reset,
        onLongPress: widget.onLongPress,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: fontSize * 0.7,
            vertical: 6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '#',
                style: TextStyle(
                  fontSize: primaryFontSize,
                  fontWeight: FontWeight.w700,
                  color: tint,
                  decoration: strike,
                ),
              ),
              const SizedBox(width: 3),
              Flexible(
                child: Text.rich(
                  foldLabelSpan(name, widget.icon),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: primaryFontSize,
                    fontWeight: FontWeight.w600,
                    color: widget.disabled ? tint : scheme.onSurface,
                    decoration: strike,
                    decorationColor: tint,
                    decorationThickness: 2,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: mono(
                  context,
                  size: fontSize - _kTransDrop,
                  weight: FontWeight.w700,
                ).copyWith(color: tint.withValues(alpha: .8)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  final bool desktop;
  final String label;
  const _TagChip({
    required this.desktop,
    required this.label,
    super.key,
    required this.tok,
    required this.showTrans,
    required this.translating,
    required this.pulse,
    required this.fontSize,
    required this.primaryFontSize,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    this.onSecondaryTap,
    this.band = 1,
    this.sd = false,
  });

  final Tok tok;
  final VoidCallback? onSecondaryTap;

  /// 桌面芯片只在已有译文或等待翻译时显示第二行。
  final bool showTrans;

  /// 译文还在路上:那一行画一条脉动占位条,而不是空着。
  final bool translating;

  /// 加载态共用的脉动(整片 chip 一个 ticker,不是一颗一个)。
  final Animation<double> pulse;

  final double fontSize;
  final double primaryFontSize;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// 外面那只 [_GroupBand] 已经替本颗报掉的组倍率(不在组里=1)。
  /// 角标只报告扣掉组倍率后的本标签权重，底色仍按最终有效权重绘制。
  final double band;

  /// SD 权重语法 `(tag:1.2)`:tertiary 底提示可转换。
  final bool sd;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final pal = context.editor;
    final mult = band == 0 ? tok.effMult : tok.effMult / band;
    final weightColor = mult > 1.0001
        ? pal.weightUp
        : mult < 0.9999
        ? pal.weightDown
        : null;
    final effectiveWash = pal.weightWash(tok.effMult);
    // 标签底色包含所在组的权重，角标仍只报告本标签独有的倍率。
    // 浮卡样式:芯片用卡片色(深色再提亮一档),禁用的沉到页面底色。
    final float = context.skin.float;
    final base = desktop
        ? _desktopChipFill(context, null)
        : !float
        ? scheme.surfaceContainerHigh
        : Theme.of(context).brightness == Brightness.dark
        ? Color.alphaBlend(
            scheme.onSurface.withValues(alpha: .06),
            scheme.surfaceContainerLow,
          )
        : scheme.surfaceContainerLow;
    var chipBg = base;
    var chipBorder = scheme.outlineVariant;
    if (tok.disabled) {
      // 禁用要一眼看得出来。原先只是「正常 chip + 灰字 + 一道细划线」,
      // 底和边框和旁边的普通 chip 一模一样,扫过去根本分不出来(实测反馈)。
      // 改成往下沉一档的底 + 淡到几乎没有的边:整颗 chip 从这一片里退出去。
      chipBg = float ? scheme.surface : scheme.surfaceContainerLowest;
      chipBorder = scheme.outlineVariant.withValues(alpha: .4);
    } else if (sd && !tok.disabled) {
      chipBg = Color.alphaBlend(scheme.tertiary.withValues(alpha: .14), base);
      chipBorder = scheme.tertiary.withValues(alpha: .55);
    } else if (effectiveWash != null && !tok.disabled) {
      // 与正文色带同源:EditorPalette.weightWash 统一色相与强度曲线
      final up = tok.effMult > 1;
      final i = pal.weightIntensity(tok.effMult);
      chipBg = desktop
          ? _desktopChipFill(context, effectiveWash)
          : Color.alphaBlend(effectiveWash, base);
      chipBorder = desktop
          ? (up ? pal.weightUpWash : pal.weightDownWash).withValues(
              alpha: .28 + i * .12,
            )
          : (up ? pal.weightUpBorder : pal.weightDownBorder).withValues(
              alpha: .45 + i * .35,
            );
    }
    final blended =
        desktop && band != 1 && !tok.disabled && !sd && weightColor == null;
    if (desktop && effectiveWash == null && !tok.disabled && !sd) {
      chipBorder = chipBorder.withValues(alpha: .65);
    }
    final word = Text(
      label,
      style: TextStyle(
        fontSize: primaryFontSize,
        fontWeight: FontWeight.w600,
        color: tok.disabled ? scheme.outline : scheme.onSurface,
        decoration: tok.disabled ? TextDecoration.lineThrough : null,
        decorationColor: scheme.outline,
        decorationThickness: 2,
      ),
    );
    final translation =
        showTrans &&
            (!desktop || translating || (tok.trans?.trim().isNotEmpty ?? false))
        ? SizedBox(
            height: _transRowHeight(fontSize),
            child: Align(
              alignment: Alignment.bottomLeft,
              // widthFactor 必须给。不给 = Align 撑满可用宽度,
              // Column 跟着变满宽,整颗 chip 独占一整行(真机反馈修复)。
              widthFactor: 1,
              child: tok.trans != null
                  ? Text(
                      tok.trans!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: fontSize - _kTransDrop,
                        height: _kTransLine,
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  : translating
                  ? _TransPulse(pulse: pulse, fontSize: fontSize)
                  : null,
            ),
          )
        : null;
    return Material(
      color: selected ? scheme.primaryContainer : chipBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(desktop ? 7 : 9),
        side: BorderSide(
          color: selected
              ? scheme.primary
              : blended
              ? Colors.transparent
              : chipBorder,
          width: selected ? 1.6 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onSecondaryTap: onSecondaryTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: desktop ? (blended ? 6 : 8) : fontSize * 0.7,
            vertical: desktop ? 5 : 6,
          ),
          child: desktop
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (weightColor != null)
                      _desktopWeight(
                        context,
                        mult,
                        fontSize,
                        muted: tok.disabled || selected,
                      ),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [word, ?translation],
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (weightColor != null) ...[
                          Text(
                            '${fmtMult(mult)}×',
                            style: TextStyle(
                              fontSize: fontSize - _kTransDrop,
                              fontWeight: FontWeight.w700,
                              color: tok.disabled
                                  ? scheme.outline
                                  : scheme.onSurface,
                            ),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(child: word),
                      ],
                    ),
                    ?translation,
                  ],
                ),
        ),
      ),
    );
  }
}

/// 译文加载中的占位条。那一行本来就留着(见 [_transRowHeight]),与其空着,
/// 不如让它自己说明「在路上」—— 否则用户分不清是没译文还是还没到。
/// 只画一条脉动的小色块:文字版(「翻译中…」)比多数译文还长,一到货整行宽度
/// 就跳一下,反倒把预留高度省下的那点安定感又赔进去。
class _TransPulse extends StatelessWidget {
  const _TransPulse({required this.pulse, required this.fontSize});

  final Animation<double> pulse;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final c = context.scheme.onSurfaceVariant;
    return AnimatedBuilder(
      animation: pulse,
      builder: (_, _) => Container(
        width: fontSize * 2.4,
        height: (fontSize - _kTransDrop) * 0.66,
        decoration: BoxDecoration(
          color: c.withValues(alpha: .10 + .16 * pulse.value),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

/// chip 间的插入加号(选中词条后浮现)。
class _PlusDot extends StatelessWidget {
  const _PlusDot({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return Material(
      color: scheme.primaryContainer,
      shape: CircleBorder(
        side: BorderSide(color: scheme.primary.withValues(alpha: .5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(Icons.add, size: 18, color: scheme.primary),
        ),
      ),
    );
  }
}
