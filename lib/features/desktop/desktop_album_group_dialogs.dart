part of 'desktop_album_groups.dart';

const _colors = [
  Color(0xffcf517c),
  Color(0xff397ee9),
  Color(0xff009c7c),
  Color(0xff9060db),
  Color(0xffe89116),
  Color(0xff00a9c1),
  Color(0xffdc534f),
  Color(0xffd25aae),
];

int _colorIndex(AlbumGroup group) =>
    (group.colorIndex ??
        group.id.codeUnits.fold<int>(0, (n, c) => (n * 31 + c) & 0xffff)) %
    _colors.length;

Widget _dot(AlbumGroup group) => Container(
  width: 9,
  height: 9,
  decoration: BoxDecoration(
    shape: BoxShape.circle,
    color: _colors[_colorIndex(group)],
  ),
);

const _groupNameLimit = 40;
typedef _GroupEdit = ({String name, int color});

String? _groupNameError(
  BuildContext context,
  AlbumsData data,
  String name, {
  String? except,
}) {
  final l = context.l10n;
  if (name.isEmpty || name.characters.length > _groupNameLimit) {
    return l.albumGroupNameInvalid;
  }
  if (data.groups.any((g) => g.id != except && g.name == name) ||
      [
        allPhotosName,
        favoritesName,
        trashName,
        l.ungroupedAlbums,
      ].contains(name)) {
    return l.albumGroupNameExists;
  }
  return null;
}

Future<String?> editAlbumGroup(
  BuildContext context, {
  AlbumGroup? group,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final value = await showDialog<_GroupEdit>(
    context: context,
    builder: (_) =>
        _EditGroupDialog(data: container.read(albumsProvider), group: group),
  );
  if (!context.mounted || value == null) return null;
  try {
    final notifier = container.read(albumsProvider.notifier);
    if (group == null) {
      return await notifier.createGroup(value.name, colorIndex: value.color);
    }
    await notifier.renameGroup(group.id, value.name, colorIndex: value.color);
    return group.id;
  } catch (error) {
    if (context.mounted) albumError(context, error);
    return null;
  }
}

class _EditGroupDialog extends StatefulWidget {
  const _EditGroupDialog({required this.data, required this.group});
  final AlbumsData data;
  final AlbumGroup? group;
  @override
  State<_EditGroupDialog> createState() => _EditGroupDialogState();
}

class _EditGroupDialogState extends State<_EditGroupDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  late int _color = widget.group == null
      ? widget.data.groups.length % _colors.length
      : _colorIndex(widget.group!);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_name.value.choosingCandidate || !_form.currentState!.validate()) {
      return;
    }
    Navigator.pop<_GroupEdit>(context, (
      name: _name.text.trim(),
      color: _color,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _name,
      builder: (context, value, _) => AlertDialog(
        constraints: const BoxConstraints.tightFor(width: 352),
        title: Text(
          widget.group == null ? l.newAlbumGroup : l.renameAlbumGroup,
        ),
        content: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 8),
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ImeNameField(
                  key: const ValueKey('album-group-name'),
                  controller: _name,
                  maxCharacters: _groupNameLimit,
                  autofocus: true,
                  decoration: galleryFieldDecoration(context).copyWith(
                    labelText: l.albumGroupName,
                    suffixText:
                        '${value.confirmedText.characters.length} / $_groupNameLimit',
                    suffixStyle: Theme.of(context).textTheme.labelSmall,
                  ),
                  validator: (text) => _groupNameError(
                    context,
                    widget.data,
                    text?.trim() ?? '',
                    except: widget.group?.id,
                  ),
                  onSubmit: _submit,
                ),
                const SizedBox(height: 14),
                Text(
                  l.albumGroupColor,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 5,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < _colors.length; i++)
                      Semantics(
                        selected: _color == i,
                        button: true,
                        label: '${l.albumGroupColor} ${i + 1}',
                        child: InkWell(
                          key: ValueKey('group-swatch-$i'),
                          customBorder: const CircleBorder(),
                          onTap: () => setState(() => _color = i),
                          child: CircleAvatar(
                            radius: 14,
                            backgroundColor: _colors[i],
                            child: _color == i
                                ? const Icon(
                                    Icons.check,
                                    color: Colors.white,
                                    size: 18,
                                  )
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: value.choosingCandidate ? null : _submit,
            child: Text(l.save),
          ),
        ],
      ),
    );
  }
}

// Recent targets are local to this app session. Resolve names from live data.
final _recentGroupIds = Provider<List<String>>((ref) => <String>[]);

Future<void> _moveAlbum(
  BuildContext context,
  String albumId,
  String? groupId, {
  String? newName,
}) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final album = c.read(albumsProvider).album(albumId);
  if (album == null || newName == null && album.groupId == groupId) return;
  final notifier = c.read(albumsProvider.notifier);
  try {
    if (newName != null) {
      groupId = await notifier.createGroup(newName, moveAlbumId: albumId);
    } else if (await notifier.setAlbumsGroup({albumId}, groupId) == 0) {
      return;
    }
    if (!context.mounted) return;
    final group = c.read(albumsProvider).group(groupId);
    if (group != null) {
      final ids = c.read(_recentGroupIds);
      ids.remove(group.id);
      ids.insert(0, group.id);
      if (ids.length > 4) ids.removeLast();
    }
    hintSnack(
      context,
      group == null
          ? context.l10n.albumGroupRemoved(album.name)
          : context.l10n.albumGroupMoved(album.name, group.name),
      atBottom: true,
    );
  } catch (error) {
    if (context.mounted) albumError(context, error);
  }
}

Future<void> chooseAlbumGroup(BuildContext context, String albumId) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final data = c.read(albumsProvider);
  final album = data.album(albumId);
  if (album == null) return;
  final quick = <String>{
    ...c.read(_recentGroupIds),
    for (final g in data.groups)
      if (g.pinned) g.id,
  };
  final picked = await showDialog<({String? id, String? create})>(
    context: context,
    builder: (_) => _MoveDialog(
      data: data,
      album: album,
      quick: [for (final id in quick) ?data.group(id)].take(4).toList(),
    ),
  );
  if (picked != null && context.mounted) {
    await _moveAlbum(context, albumId, picked.id, newName: picked.create);
  }
}

class _MoveDialog extends StatefulWidget {
  const _MoveDialog({
    required this.album,
    required this.data,
    required this.quick,
  });
  final GalleryAlbum album;
  final AlbumsData data;
  final List<AlbumGroup> quick;
  @override
  State<_MoveDialog> createState() => _MoveDialogState();
}

class _MoveDialogState extends State<_MoveDialog> {
  String _filter = '';
  final _name = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(String? groupId) => Navigator.pop<({String? id, String? create})>(
    context,
    (id: groupId, create: null),
  );
  void _create() {
    if (_name.value.choosingCandidate) return;
    final name = _name.text.trim();
    final error = _groupNameError(context, widget.data, name);
    if (error != null) {
      setState(() => _error = error);
    } else {
      Navigator.pop<({String? id, String? create})>(context, (
        id: null,
        create: name,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final data = widget.data;
    final current = widget.album.groupId;
    final groups = _matchingGroups(data, _filter);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Dialog(
      key: const ValueKey('album-move-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      backgroundColor: c.surfaceContainerLow,
      child: SizedBox(
        width: 586,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final rowHeight = math.max(42.0, scale * 24 + 16);
              final columns = bounds.maxWidth < 390 * scale ? 1 : 2;
              final compact = bounds.maxHeight < 430 * scale;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.drive_file_move_outlined, color: c.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${l.moveToGroup} · ${widget.album.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      if (!compact && bounds.maxWidth > 440)
                        Text(
                          l.albumGroupTotal(data.groups.length),
                          style: theme.textTheme.bodySmall,
                        ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        tooltip: l.close,
                        icon: const Icon(Icons.close, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _FilterField(
                    key: const ValueKey('move-group-search'),
                    hint: l.albumGroupMoveHint,
                    autofocus: true,
                    onChanged: (v) => setState(() => _filter = v),
                    onSubmit: () {
                      if (groups.isNotEmpty) _pick(groups.first.id);
                    },
                  ),
                  if (!compact &&
                      data.groups.length >= 6 &&
                      widget.quick.isNotEmpty &&
                      _filter.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Text(
                            l.albumGroupQuick,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: c.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final g in widget.quick)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ActionChip(
                                        key: ValueKey('move-recent-${g.id}'),
                                        avatar: g.pinned
                                            ? Icon(
                                                Icons.star_rounded,
                                                color: Colors.amber.shade800,
                                                size: 17,
                                              )
                                            : Center(child: _dot(g)),
                                        label: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 116,
                                          ),
                                          child: Text(
                                            g.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        onPressed: () => _pick(g.id),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SizedBox(
                      height:
                          (rowHeight + 6) *
                              math.min(
                                7,
                                math.max(
                                  2,
                                  (data.groups.length / columns).ceil(),
                                ),
                              ) -
                          6,
                      child: groups.isEmpty
                          ? Center(
                              child: Text(
                                l.albumGroupNoMatch,
                                style: theme.textTheme.bodyMedium,
                              ),
                            )
                          : GridView.builder(
                              key: ValueKey(('move-group-grid', _filter)),
                              primary: false,
                              padding: const EdgeInsets.only(right: 6),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    mainAxisExtent: rowHeight,
                                    crossAxisSpacing: 8,
                                    mainAxisSpacing: 6,
                                  ),
                              itemCount: groups.length,
                              itemBuilder: (context, index) {
                                final g = groups[index];
                                final active = current == g.id;
                                return _GroupOption(
                                  key: ValueKey('move-option-${g.id}'),
                                  group: g,
                                  count: data.groupCounts[g.id] ?? 0,
                                  selected: active,
                                  showPin: true,
                                  onTap: () => _pick(g.id),
                                  trailing: active
                                      ? Icon(
                                          Icons.check,
                                          size: 17,
                                          color: c.primary,
                                        )
                                      : null,
                                );
                              },
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ImeNameField(
                          key: const ValueKey('move-group-new'),
                          controller: _name,
                          autofocus: false,
                          maxCharacters: _groupNameLimit,
                          decoration: galleryFieldDecoration(context).copyWith(
                            hintText: l.newAlbumGroup,
                            errorText: _error,
                            errorMaxLines: 2,
                          ),
                          onChanged: (_) {
                            if (_error != null) setState(() => _error = null);
                          },
                          onSubmit: _create,
                        ),
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _name,
                        builder: (context, value, _) {
                          final create = value.choosingCandidate
                              ? null
                              : _create;
                          if (bounds.maxWidth < 380 * scale) {
                            return IconButton.filled(
                              onPressed: create,
                              tooltip: l.albumGroupCreateMove,
                              icon: const Icon(Icons.add),
                            );
                          }
                          return FilledButton.icon(
                            onPressed: create,
                            icon: const Icon(Icons.add, size: 17),
                            label: Text(l.albumGroupCreateMove),
                          );
                        },
                      ),
                    ],
                  ),
                  if (current != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        key: const ValueKey('move-group-remove'),
                        onPressed: () => _pick(null),
                        icon: const Icon(Icons.folder_off_outlined, size: 18),
                        label: Text(l.removeFromGroup),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

Future<void> manageAlbumGroupMembers(
  BuildContext context,
  AlbumGroup group,
  AlbumsData data,
) async {
  final notifier = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(albumsProvider.notifier);
  final initial = data.albumsInGroup(group.id).map((a) => a.id).toSet();
  final selected = {...initial};
  final l = context.l10n;
  var query = '';
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, refresh) {
        final theme = Theme.of(context);
        final visible = data.albums
            .where(
              (a) =>
                  a.name.toLowerCase().contains(query) ||
                  data.groupName(a.groupId).toLowerCase().contains(query),
            )
            .toList();
        return Dialog(
          insetPadding: const EdgeInsets.all(16),
          backgroundColor: theme.colorScheme.surface,
          child: SizedBox(
            width: 520,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      _dot(group),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${l.albumGroupMembers} · ${group.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Text('${selected.length} / ${data.albums.length}'),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l.albumGroupMemberHint,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  _FilterField(
                    hint: l.desktopSearchGalleries,
                    onChanged: (v) =>
                        refresh(() => query = v.trim().toLowerCase()),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: SizedBox(
                      height: 360,
                      child: visible.isEmpty
                          ? Center(child: Text(l.desktopNoMatchingGalleries))
                          : ListView.builder(
                              primary: false,
                              itemCount: visible.length,
                              itemBuilder: (context, i) {
                                final a = visible[i];
                                return CheckboxListTile(
                                  key: ValueKey('group-member-${a.id}'),
                                  dense: true,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  value: selected.contains(a.id),
                                  title: Text(
                                    a.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    data.groupName(a.groupId),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onChanged: (add) => refresh(() {
                                    if (add == true) {
                                      selected.add(a.id);
                                    } else {
                                      selected.remove(a.id);
                                    }
                                  }),
                                );
                              },
                            ),
                    ),
                  ),
                  const Divider(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(l.cancel),
                      ),
                      const SizedBox(width: 10),
                      FilledButton(
                        key: const ValueKey('group-members-save'),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(l.save),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
  if (saved != true || !context.mounted) return;
  try {
    await notifier.editGroupMembers(
      group.id,
      add: selected.difference(initial),
      remove: initial.difference(selected),
    );
  } catch (error) {
    if (context.mounted) albumError(context, error);
  }
}
