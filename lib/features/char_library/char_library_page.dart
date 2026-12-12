import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/platform/desktop.dart';
import '../../core/util/preview_cache.dart';
import '../desktop/library_controls.dart';
import '../desktop/library_samples.dart';
import '../gallery/widgets/gallery_drag_selection.dart';
import '../../core/ui/selection_bar.dart';
import '../../core/ui/image_drop.dart';
import '../../core/util/image_pick.dart';
import '../generate/canvas_state.dart';
import '../generate/generate_state.dart';
import '../generate/models.dart';
import '../generate/display_names.dart';
import '../generate/widgets/common.dart';
import '../../l10n/l10n.dart';
import 'char_library.dart';
import '../../core/util/haptics.dart';

/// 角色参考图库(仅「我的」本地库)。交互对齐 Vibe 管理器:
/// 点卡 = 加入/移出生成面板(勾选态),底栏「删除 / 清空 / 取消 / 确认选择」,
/// 卡片右上菜单 = 重命名 / 删除。生成页导入的参考图会自动收藏在此。
class CharLibraryPage extends ConsumerStatefulWidget {
  const CharLibraryPage({super.key});

  @override
  ConsumerState<CharLibraryPage> createState() => _CharLibraryPageState();
}

class _CharLibraryPageState extends ConsumerState<CharLibraryPage> {
  /// 进入页面时的角色参考快照(「取消」放弃本次全部增删还原它)。
  late final String _canvasId;

  late final List<CharRefItem> _snapshot;
  // 加入角色参考会因互斥停用 Vibe,快照一并保存,「取消」时连同还原。
  late final List<VibeItem> _vibesSnapshot;
  bool _showSamples = false;
  String _search = '';
  bool _busy = false;
  final _searchController = TextEditingController();
  final _scroll = ScrollController();
  final _pending = LibrarySelectionQueue();

  @override
  void dispose() {
    _pending.clear();
    _searchController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _canvasId = ref.read(canvasWorkspaceProvider).activeId;
    _snapshot = List.of(ref.read(generateProvider).charRefs);
    _vibesSnapshot = List.of(ref.read(generateProvider).vibes);
  }

  CharLibrary get _lib => ref.read(charLibraryProvider.notifier);

  // ---- 勾选语义:已加入生成面板(库条目 id 即图片内容哈希,与生成项 imageHash 对齐)----

  String? _activeItemId(CharRefEntry e) {
    for (final r in ref.read(generateProvider).charRefs) {
      if (r.imageHash == e.id) return r.id;
    }
    return null;
  }

  Future<void> _toggle(CharRefEntry e) async {
    if (ref.read(canvasWorkspaceProvider).activeId != _canvasId) return;
    if (_pending.contains(e.id)) {
      setState(() => _pending.remove(e.id));
      return;
    }
    final activeId = _activeItemId(e);
    if (activeId != null) {
      ref.read(generateProvider.notifier).removeCharRef(activeId);
      return;
    }
    final work = _pending.add(e.id, (current) => _add(e, current));
    setState(() {});
    try {
      await work;
    } finally {
      if (mounted) setState(() {});
    }
  }

  Future<void> _add(CharRefEntry e, bool Function() current) async {
    final bytes = await _lib.loadImageBytes(e);
    if (!mounted ||
        !current() ||
        ref.read(canvasWorkspaceProvider).activeId != _canvasId ||
        _activeItemId(e) != null) {
      return;
    }
    if (bytes == null) {
      hintSnack(context, context.l10n.cantReadRef, icon: Icons.error_outline);
      return;
    }
    if (ref.read(generateProvider).preciseRefsPausedByInpaint) {
      hintSnack(context, context.l10n.v5ReferenceInpaint);
      return;
    }
    Haptics.selection();
    final hadVibes = ref.read(generateProvider).enabledVibes > 0;
    ref
        .read(generateProvider.notifier)
        .addCharRef(image: bytes, name: e.name, imageHash: e.id);
    if (hadVibes) {
      hintSnack(
        context,
        context.l10n.refMutexVibePaused,
        icon: Icons.swap_horiz,
      );
    }
  }

  bool _selected(CharRefEntry e) =>
      _pending.contains(e.id) || _activeItemId(e) != null;

  // ---- 底部批量操作(作用于已勾选 = 已加入生成的库条目)----

  List<CharRefEntry> _checkedEntries(List<CharRefEntry> all) => [
    for (final e in all)
      if (_activeItemId(e) != null) e,
  ];

  Future<void> _deleteChecked(List<CharRefEntry> checked) async {
    final ok = await confirmDialog(
      context,
      title: context.l10n.deleteRefImage,
      message: context.l10n.deleteRefsBody(checked.length),
      confirmLabel: context.l10n.delete,
    );
    if (!ok || !mounted) return;
    for (final e in checked) {
      final activeId = _activeItemId(e);
      if (activeId != null) {
        ref.read(generateProvider.notifier).removeCharRef(activeId);
      }
      await _lib.delete(e.id);
    }
    if (mounted) setState(() {});
  }

  void _clearActive() {
    _pending.clear();
    final notifier = ref.read(generateProvider.notifier);
    for (final r in [...ref.read(generateProvider).charRefs]) {
      notifier.removeCharRef(r.id);
    }
    setState(() {});
  }

  /// 返回键的动作:还原进入页面时的快照(放弃本次全部勾选增删,含被互斥停用的
  /// Vibe),回生成页。底栏那个键是「取消选择」——只清空,不退页,两回事。
  void _cancel() {
    _pending.clear();
    ref
        .read(canvasWorkspaceProvider.notifier)
        .updatePrompts(
          _canvasId,
          (p) => p.copyWith(charRefs: _snapshot, vibes: _vibesSnapshot),
        );
    Navigator.of(context).pop();
  }

  /// 确认选择:点卡时已实时加入生成面板,这里直接返回。
  void _confirm() => Navigator.of(context).pop();

  // ---- 单卡菜单 ----

  Future<void> _rename(CharRefEntry e) async {
    final l = context.l10n;
    var draft = refDisplayName(l, e.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.rename),
        content: TextFormField(
          initialValue: draft,
          onChanged: (value) => draft = value,
          autofocus: true,
          decoration: InputDecoration(isDense: true, hintText: l.refImageName),
          onFieldSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft),
            child: Text(l.save),
          ),
        ],
      ),
    );
    if (name != null &&
        name.trim().isNotEmpty &&
        name.trim() != refDisplayName(l, e.name)) {
      await _lib.rename(e.id, name);
    }
  }

  Future<void> _deleteOne(CharRefEntry e) async {
    final ok = await confirmDialog(
      context,
      title: context.l10n.deleteRefImage,
      message: context.l10n.deleteRefBody(refDisplayName(context.l10n, e.name)),
      confirmLabel: context.l10n.delete,
    );
    if (!ok || !mounted) return;
    _pending.remove(e.id);
    final activeId = _activeItemId(e);
    if (activeId != null) {
      ref.read(generateProvider.notifier).removeCharRef(activeId);
    }
    await _lib.delete(e.id);
    if (mounted) setState(() {});
  }

  // ---- 导入(右上角 +)----

  Future<void> _importImages() async {
    final files = await pickImageFiles(context);
    if (files.isEmpty || !mounted) return;
    await _importPickedImages(files);
  }

  Future<void> _importPickedImages(List<PickedImage> files) async {
    if (_busy || !mounted || files.isEmpty) return;
    setState(() => _busy = true);
    var n = 0;
    final library = _lib;
    for (final f in files) {
      if (!mounted) break;
      try {
        await library.importImageBytes(f.bytes, f.baseName);
        n++;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _busy = false);
    hintSnack(
      context,
      context.l10n.refsAdded(n),
      icon: Icons.check_circle_outline,
    );
  }

  // ---- 列表数据 ----

  List<CharRefEntry> _visible(List<CharRefEntry> all) {
    final q = _search.trim().toLowerCase();
    final list = [
      for (final e in all)
        if (q.isEmpty || e.name.toLowerCase().contains(q)) e,
    ];
    list.sort((a, b) => b.recency.compareTo(a.recency));
    return list;
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final all = ref.watch(charLibraryProvider).value;
    final refs = ref.watch(generateProvider).charRefs;
    final checked = all == null ? const <CharRefEntry>[] : _checkedEntries(all);

    return PopScope(
      // 返回 = 放弃本次全部增删(还原进入时的快照)。「确认选择」走的是
      // Navigator.pop,不经 maybePop,不会被这里拦下。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _cancel();
      },
      child: _scaffold(scheme, all, refs, checked),
    );
  }

  Widget _scaffold(
    ColorScheme scheme,
    List<CharRefEntry>? all,
    List<CharRefItem> refs,
    List<CharRefEntry> checked,
  ) {
    if (ref.watch(desktopModeProvider)) {
      return ImageDropRegion(
        key: const ValueKey('char-library-image-drop'),
        label: l10nNow.desktopImportCharacterReferenceImages,
        enabled: !_busy,
        multiple: true,
        onDrop: (images, _) async {
          await _importPickedImages(images);
          if (mounted) setState(() => _showSamples = false);
        },
        child: _desktopScaffold(scheme, all, refs, checked),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.charRefLibrary),
        actions: [
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(right: 14),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            IconButton(
              tooltip: context.l10n.importImage,
              icon: const Icon(Icons.add),
              onPressed: _importImages,
            ),
        ],
      ),
      body: Column(
        children: [
          // 搜索
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
            child: TextField(
              onChanged: (v) => setState(() => _search = v),
              decoration: InputDecoration(
                isDense: true,
                hintText: context.l10n.searchName,
                prefixIcon: const Icon(Icons.search, size: 20),
                filled: true,
                fillColor: scheme.surfaceContainerHigh,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
            ),
          ),
          Expanded(
            child: all == null
                ? const Center(child: CircularProgressIndicator())
                : _grid(_visible(all)),
          ),
        ],
      ),
      bottomNavigationBar: _bottomBar(scheme, checked, refs),
    );
  }

  Widget _grid(List<CharRefEntry> list, {double bottomInset = 0}) {
    final scheme = context.scheme;
    if (list.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.face_retouching_natural,
              size: 44,
              color: scheme.outlineVariant,
            ),
            const SizedBox(height: 10),
            Text(
              _search.isEmpty
                  ? context.l10n.noCharRefs
                  : context.l10n.noMatchingRefs,
              style: context.texts.bodySmall!.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (_search.isEmpty) ...[
              const SizedBox(height: 4),
              Text(
                context.l10n.charRefLibraryHint,
                style: context.texts.labelSmall!.copyWith(
                  color: scheme.outline,
                ),
              ),
            ],
          ],
        ),
      );
    }
    final desktop = ref.watch(desktopModeProvider);
    final grid = GridView.builder(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(12, 8, 12, 12 + bottomInset),
      gridDelegate: desktop
          ? const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisExtent: 246,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
            )
          : const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.82,
            ),
      itemCount: list.length,
      itemBuilder: (context, i) {
        final e = list[i];
        return MetaData(
          key: ValueKey('reference-card-${e.id}'),
          metaData: e.id,
          child: _CharCard(
            entry: e,
            checked: _selected(e),
            thumb: desktop ? _lib.fileOf(e) : _lib.thumbOf(e),
            onTap: () => _toggle(e),
            onRename: () => _rename(e),
            onDelete: () => _deleteOne(e),
          ),
        );
      },
    );
    if (!desktop) return grid;
    return GalleryDragSelection(
      enabled: true,
      mouseOnly: true,
      scrollController: _scroll,
      order: [for (final e in list) e.id],
      selected: {
        for (final e in list)
          if (_selected(e)) e.id,
      },
      onChanged: (next) {
        for (final e in list) {
          if (next.contains(e.id) != _selected(e)) unawaited(_toggle(e));
        }
      },
      child: grid,
    );
  }

  Widget _desktopScaffold(
    ColorScheme scheme,
    List<CharRefEntry>? all,
    List<CharRefItem> refs,
    List<CharRefEntry> checked,
  ) {
    final wide =
        MediaQuery.sizeOf(context).width >=
        780 * MediaQuery.textScalerOf(context).scale(1);
    final search = LibrarySearchField(
      controller: _searchController,
      hint: context.l10n.searchName,
      onChanged: (v) => setState(() => _search = v),
    );
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 56,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            Flexible(
              flex: wide ? 0 : 1,
              child: Text(
                context.l10n.charRefLibrary,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            CountBadge('${all?.length ?? 0}'),
            if (wide) ...[
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  context.l10n.desktopSelectImagesToAddAsCharacterReferences,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.bodySmall,
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (wide && !_showSamples) ...[
            SizedBox(width: 244, child: search),
            const SizedBox(width: 12),
          ],
          TextButton.icon(
            onPressed: () => setState(() => _showSamples = !_showSamples),
            icon: const Icon(Icons.auto_awesome_mosaic_outlined, size: 18),
            label: Text(
              _showSamples
                  ? context.l10n.materialLibraryMyAssets
                  : context.l10n.materialLibrarySamples,
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _importImages,
            icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
            label: Text(context.l10n.importImage),
          ),
          const SizedBox(width: 16),
        ],
      ),
      extendBody: true,
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          children: [
            if (!wide && !_showSamples)
              Align(
                alignment: Alignment.centerRight,
                child: SizedBox(width: 244, child: search),
              ),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child:
                  _showSamples || all != null && all.isEmpty && _search.isEmpty
                  ? const LibrarySamples()
                  : all == null
                  ? const Center(child: CircularProgressIndicator())
                  : Builder(
                      builder: (context) => _grid(
                        _visible(all),
                        bottomInset: MediaQuery.paddingOf(context).bottom,
                      ),
                    ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _showSamples
          ? null
          : _bottomBar(scheme, checked, refs, desktop: true),
    );
  }

  Widget _bottomBar(
    ColorScheme scheme,
    List<CharRefEntry> checked,
    List<CharRefItem> refs, {
    bool desktop = false,
  }) {
    final n = refs.length + _pending.length;
    final visible = n > 0 || _changedFromSnapshot(refs);
    final clear = n == 0 ? null : _clearActive;
    final remove = checked.isEmpty
        ? null
        : SelectionPill(
            rounded: desktop,
            icon: Icons.delete_outline,
            label: context.l10n.delete,
            color: scheme.error,
            onTap: () => _deleteChecked(checked),
          );
    final confirm = FilledButton.icon(
      onPressed: _pending.isEmpty ? _confirm : null,
      style: desktop ? null : selectionPrimaryStyle(),
      icon: const Icon(Icons.check, size: 18),
      label: Text(
        n > 0
            ? context.l10n.confirmSelectionN(n)
            : context.l10n.confirmSelection,
      ),
    );
    return SelectionBar(
      visible: visible,
      floatingCount: desktop ? n : null,
      onClear: clear,
      destructive: remove,
      primary: confirm,
    );
  }

  /// 相对进入页面时是否有增删(顺序也算)。
  bool _changedFromSnapshot(List<CharRefItem> now) {
    if (now.length != _snapshot.length) return true;
    for (var i = 0; i < now.length; i++) {
      if (now[i].id != _snapshot[i].id) return true;
    }
    return false;
  }
}

/// 本地卡片:点卡 = 加入/移出生成;右上菜单 = 重命名 / 删除。外观对齐 Vibe 卡。
class _CharCard extends ConsumerWidget {
  const _CharCard({
    required this.entry,
    required this.checked,
    required this.thumb,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  final CharRefEntry entry;
  final bool checked;
  final File thumb;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = context.scheme;
    final desktop = ref.watch(desktopModeProvider);
    return LibraryCardMenu<String>(
      items: [
        PopupMenuItem(
          value: 'rename',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.drive_file_rename_outline, size: 19),
            title: Text(context.l10n.rename),
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.delete_outline, size: 19, color: scheme.error),
            title: Text(
              context.l10n.delete,
              style: TextStyle(color: scheme.error),
            ),
          ),
        ),
      ],
      onSelected: (v) => v == 'rename' ? onRename() : onDelete(),
      builder: (more) => LibraryCardSurface(
        selected: checked,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 缩略图区(占卡片上部剩余空间)
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (desktop)
                      FittedFilePreview(thumb)
                    else
                      Image.file(
                        thumb,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => ColoredBox(
                          color: scheme.surfaceContainerHigh,
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: scheme.outline,
                          ),
                        ),
                      ),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: LibrarySelectionMark(selected: checked),
                    ),
                  ],
                ),
              ),
              // 卡片体:名称 + 右侧更多菜单
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 6, 9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.bodyMedium!.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    more,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
