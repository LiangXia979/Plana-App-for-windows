import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// The album grid owns its pan gesture (including reorder and edge scrolling).
/// Hit-test visible group targets so dragging outside never commits a reorder.
class AlbumGroupDrag extends ValueNotifier<String?> {
  AlbumGroupDrag({required this.expand, required this.move}) : super(null);
  final VoidCallback expand;
  final void Function(String albumId, String? groupId) move;
  static const overview = '@overview';
  static const ungrouped = '';
  Timer? _timer;

  // Even the search field and gaps in the floating panel cover grid slots.
  final panelKey = GlobalKey();

  bool overPanel(Offset global) {
    final box = panelKey.currentContext?.findRenderObject() as RenderBox?;
    return box != null && box.size.contains(box.globalToLocal(global));
  }

  void update(Offset position, int viewId) {
    final result = HitTestResult();
    GestureBinding.instance.hitTestInView(result, position, viewId);
    String? next;
    for (final entry in result.path) {
      final node = entry.target;
      if (node is! RenderMetaData) continue;
      if (node.metaData case _Target target) {
        if (target.owner == this) {
          next = target.id;
          break;
        }
      }
    }
    if (next == value) return;
    _timer?.cancel();
    value = next;
    if (next == overview) {
      _timer = Timer(const Duration(milliseconds: 400), expand);
    }
  }

  void drop(String albumId) {
    final target = value;
    clear();
    if (target == null) return;
    if (target != overview) move(albumId, target == ungrouped ? null : target);
  }

  void clear() {
    _timer?.cancel();
    value = null;
  }

  Widget target(String id, Widget child) => MetaData(
    metaData: _Target(this, id),
    behavior: HitTestBehavior.opaque,
    child: ValueListenableBuilder<String?>(
      valueListenable: this,
      child: child,
      builder: (context, hover, child) {
        final color = Theme.of(context).colorScheme.primary;
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            color: hover == id ? color.withValues(alpha: .12) : null,
            border: hover == id ? Border.all(color: color, width: 2) : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: child,
        );
      },
    ),
  );

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

class _Target {
  const _Target(this.owner, this.id);
  final AlbumGroupDrag owner;
  final String id;
}
