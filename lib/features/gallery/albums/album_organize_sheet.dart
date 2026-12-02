import '../../../l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../gallery_state.dart';
import 'album_models.dart';
import 'album_state.dart';
import 'album_ui.dart';

Future<AlbumChange?> showAlbumOrganize(
  BuildContext context,
  Set<String> images, {
  String? sourceAlbum,
}) => showModalBottomSheet<AlbumChange>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => FractionallySizedBox(
    heightFactor: .82,
    child: _Organize(images: Set.of(images), sourceAlbum: sourceAlbum),
  ),
);

enum _Action { move, add, remove }

class _Organize extends ConsumerStatefulWidget {
  const _Organize({required this.images, this.sourceAlbum});
  final Set<String> images;
  final String? sourceAlbum;
  @override
  ConsumerState<_Organize> createState() => _OrganizeState();
}

class _OrganizeState extends ConsumerState<_Organize> {
  late _Action _action = widget.sourceAlbum == null
      ? _Action.add
      : _Action.move;
  late final _sources = <String>{
    if (widget.sourceAlbum != null) widget.sourceAlbum!,
  };
  final _targets = <String>{};
  bool _busy = false;
  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      final change = await ref
          .read(albumsProvider.notifier)
          .organize(
            widget.images,
            _action == _Action.remove ? {} : Set.of(_targets),
            sources: _action == _Action.add ? null : Set.of(_sources),
          );
      if (mounted) Navigator.pop(context, change);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        albumError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(albumsProvider);
    final live = ref
        .watch(galleryProvider)
        .results
        .map((r) => r.id)
        .toSet()
        .intersection(widget.images);
    final sourceIds = <String>{for (final id in live) ...data.ofImage(id)};
    final sources = _sources.where(data.exists).toSet();
    final targets = _targets.where(data.exists).toSet();
    final count = _action == _Action.add
        ? live.length
        : live
              .where((id) => data.ofImage(id).intersection(sources).isNotEmpty)
              .length;
    final canSubmit =
        !_busy &&
        count > 0 &&
        (_action == _Action.remove || targets.isNotEmpty) &&
        (_action == _Action.add ||
            (sources.isNotEmpty && sources.intersection(targets).isEmpty));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(
            children: [
              Expanded(child: Text(l10nNow.desktopOrganizeIntoGalleries, style: context.texts.titleLarge)),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final id = await showAlbumName(context);
                        if (id != null && mounted) {
                          setState(() {
                            if (_action != _Action.add) _targets.clear();
                            _targets.add(id);
                          });
                        }
                      },
                icon: const Icon(Icons.add),
                label: Text(l10nNow.newLabel),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            spacing: 8,
            children: [
              for (final (a, label) in [
                (_Action.move, context.l10n.move),
                (_Action.add, context.l10n.add),
                if (widget.sourceAlbum != null)
                  (_Action.remove, context.l10n.galleryRemoveHere),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _action == a,
                  onSelected: _busy
                      ? null
                      : (_) => setState(() {
                          _action = a;
                          _targets.clear();
                        }),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              if (_action != _Action.add && widget.sourceAlbum == null) ...[
                ListTile(
                  title: Text(l10nNow.desktopRemoveFromWhichGalleries),
                  subtitle: Text(l10nNow.desktopOnlyMoveImagesFromTheSelectedSourceGalleries),
                ),
                for (final a in data.albums.where(
                  (a) => sourceIds.contains(a.id),
                ))
                  CheckboxListTile(
                    title: Text(a.name),
                    value: sources.contains(a.id),
                    onChanged: _busy
                        ? null
                        : (v) => setState(() {
                            if (v == true) {
                              _sources.add(a.id);
                              _targets.remove(a.id);
                            } else {
                              _sources.remove(a.id);
                            }
                          }),
                  ),
                if (sourceIds.isEmpty)
                  ListTile(title: Text(l10nNow.desktopTheseImagesHaveNoGalleryYetUseAdd)),
                const Divider(),
              ] else if (_action != _Action.add)
                ListTile(
                  title: Text(
                    context.l10n.gallerySourceName(
                      data.name(widget.sourceAlbum, context.l10n),
                    ),
                  ),
                  subtitle: Text(
                    l10nNow.desktopKeepMembershipsInOtherGalleries,
                  ),
                ),
              if (_action != _Action.remove) ...[
                ListTile(
                  title: Text(
                    _action == _Action.add
                        ? context.l10n.galleryAddToMany
                        : context.l10n.moveTo,
                  ),
                ),
                for (final a in data.albums)
                  CheckboxListTile(
                    title: Text(a.name),
                    value: targets.contains(a.id),
                    enabled:
                        !_busy &&
                        (_action == _Action.add || !sources.contains(a.id)),
                    onChanged: (v) => setState(() {
                      if (_action != _Action.add) _targets.clear();
                      if (v == true) {
                        _targets.add(a.id);
                      } else {
                        _targets.remove(a.id);
                      }
                    }),
                  ),
                if (data.albums.isEmpty) ListTile(title: Text(l10nNow.desktopCreateAGalleryFirst)),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(
                  [
                    context.l10n.galleryAffected(count),
                    if (live.length > count)
                      context.l10n.galleryOutsideSource(live.length - count),
                  ].join(' · '),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    onPressed: canSubmit ? _submit : null,
                    child: Text(
                      _busy
                          ? context.l10n.savingEllipsis
                          : '${switch (_action) {
                              _Action.move => context.l10n.move,
                              _Action.add => context.l10n.add,
                              _Action.remove => context.l10n.remove,
                            }} ($count)',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
