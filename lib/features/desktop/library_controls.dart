import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// The sidebar and asset libraries use the same neutral surface and selection outline.
class LibraryCardSurface extends StatelessWidget {
  const LibraryCardSurface({
    super.key,
    required this.selected,
    required this.child,
  });

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLowest,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: child,
    );
  }
}

class LibrarySelectionMark extends StatelessWidget {
  const LibrarySelectionMark({super.key, required this.selected, this.number});

  final bool selected;
  final int? number;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? scheme.primary : scheme.scrim.withValues(alpha: .30),
        border: Border.all(
          color: scheme.surfaceContainerLowest.withValues(alpha: .9),
          width: 1.5,
        ),
      ),
      child: !selected
          ? null
          : number == null
          ? Icon(Icons.check_rounded, size: 16, color: scheme.onPrimary)
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Text(
                  '$number',
                  style: Theme.of(context).textTheme.labelMedium!.copyWith(
                    color: scheme.onPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
    );
  }
}

/// Both entry points dispatch the same action for this card.
class LibraryCardMenu<T> extends StatelessWidget {
  const LibraryCardMenu({
    super.key,
    required this.items,
    required this.onSelected,
    required this.builder,
  });

  final List<PopupMenuEntry<T>> items;
  final ValueChanged<T> onSelected;
  final Widget Function(Widget more) builder;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onSecondaryTapUp: (event) async {
      final box =
          Navigator.of(context).overlay!.context.findRenderObject()!
              as RenderBox;
      final point = box.globalToLocal(event.globalPosition);
      final action = await showMenu<T>(
        context: context,
        position: RelativeRect.fromSize(point & Size.zero, box.size),
        items: items,
      );
      if (context.mounted && action != null) onSelected(action);
    },
    child: builder(
      SizedBox(
        width: 30,
        height: 26,
        child: PopupMenuButton<T>(
          tooltip: context.l10n.more,
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.more_vert, size: 19),
          onSelected: onSelected,
          itemBuilder: (_) => items,
        ),
      ),
    ),
  );
}

class LibrarySearchField extends StatelessWidget {
  const LibrarySearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    onChanged: onChanged,
    style: Theme.of(context).textTheme.bodySmall,
    decoration: InputDecoration(
      hintText: hint,
      prefixIcon: const Icon(Icons.search, size: 18),
      isDense: true,
      filled: true,
      fillColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      border: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(24)),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      constraints: const BoxConstraints(maxHeight: 38),
    ),
  );
}

/// Keep selection order while reading large assets one at a time. A reversed
/// sweep or a closed picker invalidates even a read that is already in flight.
class LibrarySelectionQueue {
  final _requests = <String, Object>{};
  Future<void> _tail = Future.value();

  bool contains(String id) => _requests.containsKey(id);
  int get length => _requests.length;
  bool get isEmpty => _requests.isEmpty;
  void remove(String id) => _requests.remove(id);
  void clear() => _requests.clear();

  Future<void> add(
    String id,
    Future<void> Function(bool Function() current) load,
  ) {
    final request = Object();
    _requests[id] = request;
    bool current() => identical(_requests[id], request);
    final work = _tail.then((_) async {
      if (!current()) return;
      try {
        await load(current);
      } finally {
        if (current()) _requests.remove(id);
      }
    });
    // Each caller receives its own error. Later selections can still proceed.
    _tail = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }
}
