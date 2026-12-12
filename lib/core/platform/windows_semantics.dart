import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show RendererBinding;
import 'package:flutter/semantics.dart' show SemanticsNode, SemanticsOwner;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;

class PlanaWindowsBinding extends WidgetsFlutterBinding
    with WindowsSemanticsBinding {}

/// Flutter's Windows accessibility bridge assumes every submitted node belongs
/// to the root's traversal tree. Portals can emit detached nodes in the same
/// frame. Send only connected changes to that bridge (flutter/flutter#195144).
mixin WindowsSemanticsBinding on RendererBinding {
  final _trees = Expando<WindowsSemanticsTree>();

  @override
  SemanticsUpdateBuilder createSemanticsUpdateBuilder() {
    final delegate = super.createSemanticsUpdateBuilder();
    // The desktop app has one view. A new owner (e.g. after accessibility is
    // enabled again) needs a fresh copy of the tree that Windows has seen.
    final owner = renderViews.singleOrNull?.owner?.semanticsOwner;
    if (owner == null) return delegate;
    final tree = _trees[owner] ??= WindowsSemanticsTree();
    return _WindowsUpdate(delegate, tree, owner);
  }
}

typedef WindowsSemanticsNodeWriter =
    void Function(
      SemanticsUpdateBuilder builder,
      Int32List traversal,
      Int32List hitTest,
      Int32List actions,
    );
typedef _Node = ({
  Int32List traversal,
  Int32List hitTest,
  Int32List actions,
  WindowsSemanticsNodeWriter write,
});
typedef _Action = ({String? label, String? hint, int overrideId});

class WindowsSemanticsTree {
  final _nodes = <int, _Node>{};
  final _actions = <int, _Action>{};
  final _changedActions = <int>{};
  Map<int, int> _parents = {};
  Map<int, List<int>> _children = {};
  Map<int, Int32List> _hitChildren = {};
  final _changed = <int>{};

  void update(
    int id, {
    required Int32List traversal,
    required Int32List hitTest,
    required Int32List actions,
    required WindowsSemanticsNodeWriter write,
  }) {
    _nodes[id] = (
      traversal: traversal,
      hitTest: hitTest,
      actions: actions,
      write: write,
    );
    _changed.add(id);
  }

  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) {
    final definition = (label: label, hint: hint, overrideId: overrideId);
    if (_actions[id] != definition) {
      _actions[id] = definition;
      _changedActions.add(id);
    }
  }

  static Int32List _filterIds(Int32List ids, bool Function(int) keep) =>
      ids.every(keep) ? ids : Int32List.fromList(ids.where(keep).toList());

  void commit(SemanticsUpdateBuilder delegate, bool Function(int) attached) {
    _nodes.removeWhere((id, _) => !attached(id));
    final parents = <int, int>{};
    final children = <int, List<int>>{};

    void visit(int id, int parent, bool reattached) {
      final node = _nodes[id]!;
      parents[id] = parent;
      final rebuild = reattached || _parents[id] != parent;
      final connected = <int>[];
      for (final child in node.traversal) {
        if (!parents.containsKey(child) && _nodes.containsKey(child)) {
          connected.add(child);
          visit(child, id, rebuild);
        }
      }
      children[id] = connected;
      if (rebuild || !listEquals(connected, _children[id])) _changed.add(id);
    }

    if (_nodes.containsKey(0)) visit(0, -1, false);
    final hitChildren = <int, Int32List>{};
    final sentActions = <int>{};
    for (final entry in children.entries) {
      final id = entry.key;
      final node = _nodes[id]!;
      // A portal can paint under a different parent from its traversal parent.
      // Keep its physical order as long as the target is in the submitted tree.
      final hitTest = _filterIds(node.hitTest, parents.containsKey);
      hitChildren[id] = hitTest;
      if (!_changed.contains(id) &&
          listEquals(hitTest, _hitChildren[id]) &&
          !node.actions.any(_changedActions.contains)) {
        continue;
      }
      final actions = _filterIds(node.actions, _actions.containsKey);
      // Windows resolves custom action descriptions within this update. A
      // replayed node needs the definitions again, even if Flutter didn't
      // mark it dirty when it assembled this frame.
      for (final actionId in actions) {
        if (sentActions.add(actionId)) {
          final def = _actions[actionId]!;
          delegate.updateCustomAction(
            id: actionId,
            label: def.label,
            hint: def.hint,
            overrideId: def.overrideId,
          );
        }
      }
      node.write(delegate, Int32List.fromList(entry.value), hitTest, actions);
    }
    if (_actions.isNotEmpty) {
      // Retain definitions for attached portals that can reappear in a later frame.
      final retained = <int>{for (final node in _nodes.values) ...node.actions};
      _actions.removeWhere((id, _) => !retained.contains(id));
    }
    _parents = parents;
    _children = children;
    _hitChildren = hitChildren;
    _changed.clear();
    _changedActions.clear();
  }
}

class _WindowsUpdate implements SemanticsUpdateBuilder {
  _WindowsUpdate(this.delegate, this.tree, this.owner);

  final SemanticsUpdateBuilder delegate;
  final WindowsSemanticsTree tree;
  final SemanticsOwner owner;

  @override
  SemanticsUpdate build() {
    // 3.44 exposes the physical tree through visitChildren. A portal can
    // remain attached here while temporarily absent from traversal order.
    final root = owner.rootSemanticsNode;
    if (root != null) {
      final attached = <int>{};
      bool collect(SemanticsNode node) {
        attached.add(node.id);
        node.visitChildren(collect);
        return true;
      }

      collect(root);
      tree.commit(delegate, attached.contains);
    }
    return delegate.build();
  }

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) => tree.updateCustomAction(
    id: id,
    label: label,
    hint: hint,
    overrideId: overrideId,
  );

  @override
  void updateNode({
    required int id,
    required SemanticsFlags flags,
    required int actions,
    required int maxValueLength,
    required int currentValueLength,
    required int textSelectionBase,
    required int textSelectionExtent,
    required int platformViewId,
    required int scrollChildren,
    required int scrollIndex,
    required int traversalParent,
    required double scrollPosition,
    required double scrollExtentMax,
    required double scrollExtentMin,
    required Rect rect,
    required String identifier,
    required String label,
    required List<StringAttribute> labelAttributes,
    required String value,
    required List<StringAttribute> valueAttributes,
    required String increasedValue,
    required List<StringAttribute> increasedValueAttributes,
    required String decreasedValue,
    required List<StringAttribute> decreasedValueAttributes,
    required String hint,
    required List<StringAttribute> hintAttributes,
    required String tooltip,
    required TextDirection? textDirection,
    required Float64List transform,
    required Float64List hitTestTransform,
    required Int32List childrenInTraversalOrder,
    required Int32List childrenInHitTestOrder,
    required Int32List additionalActions,
    int headingLevel = 0,
    String linkUrl = '',
    SemanticsRole role = SemanticsRole.none,
    required List<String>? controlsNodes,
    SemanticsValidationResult validationResult = SemanticsValidationResult.none,
    SemanticsHitTestBehavior hitTestBehavior = SemanticsHitTestBehavior.defer,
    required SemanticsInputType inputType,
    required Locale? locale,
    required String minValue,
    required String maxValue,
  }) {
    tree.update(
      id,
      traversal: childrenInTraversalOrder,
      hitTest: childrenInHitTestOrder,
      actions: additionalActions,
      write: (builder, traversal, hitTest, validActions) => builder.updateNode(
        id: id,
        flags: flags,
        actions: validActions.isEmpty
            ? actions & ~SemanticsAction.customAction.index
            : actions,
        maxValueLength: maxValueLength,
        currentValueLength: currentValueLength,
        textSelectionBase: textSelectionBase,
        textSelectionExtent: textSelectionExtent,
        platformViewId: platformViewId,
        scrollChildren: scrollChildren,
        scrollIndex: scrollIndex,
        traversalParent: traversalParent,
        scrollPosition: scrollPosition,
        scrollExtentMax: scrollExtentMax,
        scrollExtentMin: scrollExtentMin,
        rect: rect,
        identifier: identifier,
        label: label,
        labelAttributes: labelAttributes,
        value: value,
        valueAttributes: valueAttributes,
        increasedValue: increasedValue,
        increasedValueAttributes: increasedValueAttributes,
        decreasedValue: decreasedValue,
        decreasedValueAttributes: decreasedValueAttributes,
        hint: hint,
        hintAttributes: hintAttributes,
        tooltip: tooltip,
        textDirection: textDirection,
        transform: transform,
        hitTestTransform: hitTestTransform,
        childrenInTraversalOrder: traversal,
        childrenInHitTestOrder: hitTest,
        additionalActions: validActions,
        headingLevel: headingLevel,
        linkUrl: linkUrl,
        role: role,
        controlsNodes: controlsNodes,
        validationResult: validationResult,
        hitTestBehavior: hitTestBehavior,
        inputType: inputType,
        locale: locale,
        minValue: minValue,
        maxValue: maxValue,
      ),
    );
  }
}
