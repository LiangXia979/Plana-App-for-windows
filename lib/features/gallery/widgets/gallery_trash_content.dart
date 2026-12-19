import '../../../l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/store/ui_prefs.dart';
import '../gallery_dates.dart';
import '../gallery_state.dart';
import '../models.dart';
import 'gallery_drag_selection.dart';
import 'gallery_image_tile.dart';
import 'gallery_trash_actions.dart';
import 'justified_grid.dart';
import 'result_thumb.dart';

Future<void> showGalleryTrash(BuildContext context) => showDialog<void>(
  context: context,
  builder: (dialogContext) => Dialog(
    insetPadding: const EdgeInsets.all(24),
    child: SizedBox(
      width: 1000,
      height: 720,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: GalleryTrashContent(onBack: () => Navigator.pop(dialogContext)),
      ),
    ),
  ),
);

class GalleryTrashContent extends ConsumerStatefulWidget {
  const GalleryTrashContent({super.key, required this.onBack});
  final VoidCallback onBack;
  @override
  ConsumerState<GalleryTrashContent> createState() =>
      _GalleryTrashContentState();
}

class _GalleryTrashContentState extends ConsumerState<GalleryTrashContent> {
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _drag = GlobalKey<GalleryDragSelectionState>();
  final _picked = <String>{};
  bool _selecting = false, _busy = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(galleryProvider.notifier).purgeExpiredTrash());
      }
    });
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      unawaited(ref.read(galleryProvider.notifier).purgeExpiredTrash());
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _exitSelection() {
    _drag.currentState?.cancel();
    setState(() {
      _selecting = false;
      _picked.clear();
    });
  }

  Future<void> _act(Iterable<String> ids, {required bool restore}) async {
    if (_busy) return;
    final snapshot = ids.toList();
    setState(() => _busy = true);
    if (restore) {
      await restoreGalleryTrash(context, snapshot);
    } else {
      await purgeGalleryTrash(context, snapshot);
    }
    if (mounted) {
      setState(() => _busy = false);
      _exitSelection();
    }
  }

  Future<void> _preview(ResultImage image) async {
    if (_busy) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10nNow.desktopTrashPreview),
        content: SizedBox(
          width: math.min(560, MediaQuery.sizeOf(dialogContext).width * .7),
          height: math.min(480, MediaQuery.sizeOf(dialogContext).height * .55),
          child: Consumer(
            builder: (_, ref, _) {
              final bytes =
                  image.bytes ??
                  ref.watch(galleryImageProvider(image.id)).value;
              return bytes == null
                  ? ResultThumb(
                      result: image,
                      width: 360,
                      height: 400,
                      fit: BoxFit.contain,
                    )
                  : Image.memory(bytes, fit: BoxFit.contain);
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l10nNow.close),
          ),
          TextButton(
            onPressed: () async {
              await _act([image.id], restore: false);
              if (dialogContext.mounted &&
                  ModalRoute.of(dialogContext)?.isCurrent == true) {
                Navigator.pop(dialogContext);
              }
            },
            child: Text(l10nNow.deleteForever),
          ),
          FilledButton.icon(
            onPressed: () async {
              await _act([image.id], restore: true);
              if (dialogContext.mounted &&
                  ModalRoute.of(dialogContext)?.isCurrent == true) {
                Navigator.pop(dialogContext);
              }
            },
            icon: const Icon(Icons.restore),
            label: Text(l10nNow.restore),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trash = ref.watch(galleryProvider.select((s) => s.trash));
    final ids = trash.map((t) => t.image.id).toList();
    _picked.retainAll(ids);
    final now = DateTime.now();
    final retention = ref.watch(
      uiPrefsProvider.select((p) => p.galleryTrashKeepDays),
    );
    final groups = <int, List<TrashedImage>>{};
    for (final t in trash) {
      groups.putIfAbsent(galleryDayKey(t.deletedAt), () => []).add(t);
    }
    final days = groups.keys.toList()..sort((a, b) => b.compareTo(a));
    final order = [
      for (final day in days)
        for (final t in groups[day]!) t.image.id,
    ];
    return Focus(
      autofocus: true,
      focusNode: _focus,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          if (_selecting) {
            _exitSelection();
          } else if (!_busy) {
            widget.onBack();
          }
          return KeyEventResult.handled;
        }
        if (!_busy &&
            HardwareKeyboard.instance.isControlPressed &&
            event.logicalKey == LogicalKeyboardKey.keyA) {
          setState(() {
            _selecting = true;
            _picked.addAll(ids);
          });
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Column(
        key: const ValueKey('gallery-trash-content'),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: l10nNow.desktopBackToGallery,
                onPressed: _busy ? null : widget.onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              Expanded(
                child: Text(
                  l10nNow.trashName,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
              ),
              Text(context.l10n.desktopImageCount(trash.length)),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: 16,
              overflowSpacing: 6,
              children: [
                Text(
                  retention == 0
                      ? context.l10n.neverAutoClean
                      : context.l10n.galleryTrashRetention(retention),
                  style: TextStyle(color: context.scheme.outline),
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('trash-select'),
                      onPressed: _busy || trash.isEmpty
                          ? null
                          : () {
                              if (_selecting) {
                                _exitSelection();
                              } else {
                                setState(() => _selecting = true);
                              }
                            },
                      icon: const Icon(Icons.checklist),
                      label: Text(
                        _selecting
                            ? context.l10n.clearSelection
                            : context.l10n.multiSelect,
                      ),
                    ),
                    if (_selecting)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _picked.addAll(ids)),
                        child: Text(l10nNow.selectAll),
                      ),
                    FilledButton.tonalIcon(
                      key: const ValueKey('trash-restore'),
                      onPressed:
                          _busy ||
                              (_selecting ? _picked.isEmpty : trash.isEmpty)
                          ? null
                          : () =>
                                _act(_selecting ? _picked : ids, restore: true),
                      icon: const Icon(Icons.restore),
                      label: Text(
                        _selecting
                            ? '${context.l10n.restore} (${_picked.length})'
                            : context.l10n.restoreAll,
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('trash-purge'),
                      onPressed:
                          _busy ||
                              (_selecting ? _picked.isEmpty : trash.isEmpty)
                          ? null
                          : () => _act(
                              _selecting ? _picked : ids,
                              restore: false,
                            ),
                      icon: const Icon(Icons.delete_forever_outlined),
                      label: Text(
                        _selecting
                            ? '${context.l10n.deleteForever} (${_picked.length})'
                            : context.l10n.emptyTrash,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: trash.isEmpty
                ? Center(child: Text(l10nNow.desktopTrashIsEmpty))
                : LayoutBuilder(
                    builder: (_, size) {
                      final cols = (size.maxWidth / 190).floor().clamp(1, 6);
                      return GalleryDragSelection(
                        key: _drag,
                        enabled: _selecting && !_busy,
                        handleEscape: false,
                        scrollController: _scroll,
                        order: order,
                        selected: _picked,
                        onChanged: (picked) => setState(() {
                          _picked
                            ..clear()
                            ..addAll(picked);
                        }),
                        child: CustomScrollView(
                          controller: _scroll,
                          slivers: [
                            for (final day in days) ...[
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    16,
                                    12,
                                    8,
                                  ),
                                  child: Text(
                                    switch (galleryDaysRemaining(
                                      groups[day]!.first.deletedAt,
                                      retention,
                                      now,
                                    )) {
                                      final left? =>
                                        context.l10n.galleryTrashDay(
                                          galleryDayLabel(day, now),
                                          left,
                                        ),
                                      null => galleryDayLabel(day, now),
                                    },
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              SliverPadding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                sliver: SliverGrid(
                                  gridDelegate: JustifiedGridDelegate(
                                    [for (final t in groups[day]!) t.image],
                                    cols: cols,
                                    gap: 6,
                                    inset: 10,
                                  ),
                                  delegate: SliverChildBuilderDelegate((
                                    _,
                                    index,
                                  ) {
                                    final image = groups[day]![index].image;
                                    return MetaData(
                                      metaData: image.id,
                                      child: GalleryImageTile(
                                        key: ValueKey(
                                          'trash-image-${image.id}',
                                        ),
                                        result: image,
                                        fit: BoxFit.contain,
                                        showTime: false,
                                        selecting: _selecting,
                                        picked: _picked.contains(image.id),
                                        mouseDragSelect: true,
                                        onTap: () {
                                          if (_busy) return;
                                          if (_selecting) {
                                            setState(() {
                                              if (!_picked.remove(image.id)) {
                                                _picked.add(image.id);
                                              }
                                            });
                                          } else {
                                            unawaited(_preview(image));
                                          }
                                        },
                                        onSecondaryTap: (_) => _preview(image),
                                        longPressDuration: gallerySelectionHold,
                                        onLongPress: (_) {
                                          if (_busy) return;
                                          _focus.requestFocus();
                                          setState(() => _selecting = true);
                                          if (!(_drag.currentState?.beginHold(
                                                image.id,
                                              ) ??
                                              false)) {
                                            setState(
                                              () => _picked.add(image.id),
                                            );
                                          }
                                        },
                                      ),
                                    );
                                  }, childCount: groups[day]!.length),
                                ),
                              ),
                            ],
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 12),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
