import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/ui_prefs.dart';
import '../../core/ui/horizontal_scroll_strip.dart';
import '../../l10n/l10n.dart';
import '../gallery/albums/album_models.dart';
import '../gallery/albums/album_state.dart';
import '../gallery/albums/album_ui.dart' show albumError;
import '../generate/widgets/common.dart' show confirmDialog, dragProxy;

Future<String?> editAlbumGroup(
  BuildContext context, {
  AlbumGroup? group,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final l = context.l10n;
  final form = GlobalKey<FormState>();
  var name = group?.name ?? '';
  final value = await showDialog<String>(
    context: context,
    builder: (dialog) {
      void submit() {
        if (form.currentState!.validate()) Navigator.pop(dialog, name.trim());
      }

      return AlertDialog(
        title: Text(group == null ? l.newAlbumGroup : l.renameAlbumGroup),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: name,
            autofocus: true,
            maxLength: 40,
            decoration: InputDecoration(labelText: l.albumGroupName),
            onChanged: (v) => name = v,
            validator: (v) {
              final text = v?.trim() ?? '';
              if (text.isEmpty) return l.albumGroupNameInvalid;
              if (container
                  .read(albumsProvider)
                  .groups
                  .any((g) => g.id != group?.id && g.name == text)) {
                return l.albumGroupNameExists;
              }
              return null;
            },
            onFieldSubmitted: (_) => submit(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l.cancel),
          ),
          FilledButton(onPressed: submit, child: Text(l.save)),
        ],
      );
    },
  );
  if (!context.mounted || value == null) return null;
  try {
    final notifier = container.read(albumsProvider.notifier);
    if (group == null) return await notifier.createGroup(value);
    await notifier.renameGroup(group.id, value);
    return group.id;
  } catch (error) {
    if (context.mounted) albumError(context, error);
    return null;
  }
}

Future<void> chooseAlbumGroup(BuildContext context, String albumId) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final data = c.read(albumsProvider);
  final album = data.album(albumId);
  if (album == null) return;
  final l = context.l10n;
  final picked = await showDialog<String>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: Text(l.moveToGroup),
      children: [
        for (final g in data.groups)
          ListTile(
            leading: Icon(
              g.id == album.groupId ? Icons.check : Icons.folder_outlined,
            ),
            title: Text(g.name),
            onTap: () => Navigator.pop(dialog, g.id),
          ),
        if (album.groupId != null)
          ListTile(
            leading: const Icon(Icons.folder_off_outlined),
            title: Text(l.removeFromGroup),
            onTap: () => Navigator.pop(dialog, ''),
          ),
        ListTile(
          leading: const Icon(Icons.create_new_folder_outlined),
          title: Text(l.newAlbumGroup),
          onTap: () => Navigator.pop(dialog, '+'),
        ),
      ],
    ),
  );
  if (picked == null || !context.mounted) return;
  final id = picked == '+' ? await editAlbumGroup(context) : picked;
  if (id == null || !context.mounted) return;
  await c.read(albumsProvider.notifier).setAlbumsGroup({
    albumId,
  }, id.isEmpty ? null : id);
  if (id.isNotEmpty && context.mounted) {
    c
        .read(uiPrefsProvider.notifier)
        .patch(
          (p) => p.copyWith(
            collapsedAlbumGroups: {...p.collapsedAlbumGroups}..remove(id),
          ),
        );
  }
}

enum _Action { rename, ungroup }

/// Hide members without reordering the underlying overview. Drag and undo
/// continue to operate on the visible slots only.
class DesktopAlbumGroups extends ConsumerStatefulWidget {
  const DesktopAlbumGroups({super.key, required this.data});
  final AlbumsData data;

  @override
  ConsumerState<DesktopAlbumGroups> createState() => _DesktopAlbumGroupsState();
}

class _DesktopAlbumGroupsState extends ConsumerState<DesktopAlbumGroups> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // onReorderItem supplies the destination after removal, as in the canvas tabs.
  Future<void> _reorder(int from, int to) async {
    final ids = [for (final group in widget.data.groups) group.id];
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= ids.length ||
        to >= ids.length) {
      return;
    }
    ids.insert(to, ids.removeAt(from));
    try {
      await ref.read(albumsProvider.notifier).reorderGroups(ids);
    } catch (error) {
      if (mounted) albumError(context, error);
    }
  }

  Future<void> _menu(AlbumGroup group, Offset position) async {
    final l = context.l10n;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final point = overlay.globalToLocal(position);
    final action = await showMenu<_Action>(
      context: context,
      position: RelativeRect.fromRect(
        point & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(value: _Action.rename, child: Text(l.renameAlbumGroup)),
        PopupMenuItem(value: _Action.ungroup, child: Text(l.ungroupAction)),
      ],
    );
    if (!mounted || action == null) return;
    final current = widget.data.groups
        .where((g) => g.id == group.id)
        .firstOrNull;
    if (current != null) await _manage(context, ref, current, action);
  }

  Future<void> _manage(
    BuildContext context,
    WidgetRef ref,
    AlbumGroup g,
    _Action action,
  ) async {
    final l = context.l10n;
    final notifier = ref.read(albumsProvider.notifier);
    try {
      switch (action) {
        case _Action.rename:
          await editAlbumGroup(context, group: g);
        case _Action.ungroup:
          if (await confirmDialog(
                context,
                title: l.ungroupQ(g.name),
                message: l.ungroupBody,
                confirmLabel: l.ungroupAction,
              ) &&
              context.mounted) {
            await notifier.deleteGroup(g.id);
          }
      }
    } catch (error) {
      if (context.mounted) albumError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final collapsed = ref.watch(
      uiPrefsProvider.select((p) => p.collapsedAlbumGroups),
    );
    final counts = <String?, int>{};
    for (final a in data.albums) {
      counts.update(a.groupId, (n) => n + 1, ifAbsent: () => 1);
    }
    Widget chip(AlbumGroup group, {bool preview = false}) {
      final hidden = collapsed.contains(group.id);
      return InputChip(
        key: preview ? null : ValueKey('album-group-${group.id}'),
        avatar: Icon(
          hidden ? Icons.folder_outlined : Icons.folder_open,
          size: 17,
        ),
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: Text(
            '${group.name} · ${counts[group.id] ?? 0}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        selected: !hidden,
        showCheckmark: false,
        onSelected: (visible) => ref
            .read(uiPrefsProvider.notifier)
            .patch(
              (p) => p.copyWith(
                collapsedAlbumGroups: visible
                    ? ({...p.collapsedAlbumGroups}..remove(group.id))
                    : {...p.collapsedAlbumGroups, group.id},
              ),
            ),
      );
    }

    return SizedBox(
      height: 52,
      child: Listener(
        onPointerSignal: (event) => scrollHorizontallyWithWheel(event, _scroll),
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: Scrollbar(
            controller: _scroll,
            thickness: 3,
            thumbVisibility: true,
            scrollbarOrientation: ScrollbarOrientation.bottom,
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              scrollController: _scroll,
              buildDefaultDragHandles: false,
              itemCount: data.groups.length,
              onReorderItem: _reorder,
              onReorderStart: (_) => Tooltip.dismissAllToolTips(),
              proxyDecorator: (_, i, animation) => dragProxy(
                IgnorePointer(
                  key: const ValueKey("album-group-drag-preview"),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Center(child: chip(data.groups[i], preview: true)),
                  ),
                ),
                i,
                animation,
              ),
              itemBuilder: (context, i) {
                final group = data.groups[i];
                return Padding(
                  key: ValueKey(group.id),
                  padding: const EdgeInsets.only(right: 8, bottom: 4),
                  child: Center(
                    child: GestureDetector(
                      onSecondaryTapUp: (d) => _menu(group, d.globalPosition),
                      child: ReorderableDragStartListener(
                        index: i,
                        enabled: data.groups.length > 1,
                        child: Tooltip(message: group.name, child: chip(group)),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
