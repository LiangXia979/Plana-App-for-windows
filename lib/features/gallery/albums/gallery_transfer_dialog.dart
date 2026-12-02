import '../../../l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../generate/widgets/common.dart' show hintSnack;
import '../gallery_state.dart';
import 'album_models.dart';
import 'album_state.dart';
import 'album_ui.dart';

Future<GalleryTransferChange?> showGalleryTransfer(
  BuildContext context,
  Set<String> images, {
  required bool copy,
  String? sourceAlbum,
}) async {
  final notifier = ProviderScope.containerOf(
    context,
  ).read(albumsProvider.notifier);
  final change = await showDialog<GalleryTransferChange>(
    context: context,
    builder: (_) => _TransferDialog(
      images: Set.of(images),
      copy: copy,
      sourceAlbum: sourceAlbum,
    ),
  );
  if (change != null && context.mounted) {
    hintSnack(
      context,
      change.count == 0
          ? context.l10n.galleryAlreadyAtTarget
          : copy
          ? context.l10n.galleryCopiedCount(change.count)
          : context.l10n.galleryMovedCount(change.count),
      icon: copy ? Icons.copy_outlined : Icons.drive_file_move_outline,
      actionLabel: change.count == 0 ? null : context.l10n.undo,
      onAction: change.count == 0
          ? null
          : () async {
              try {
                await notifier.undoTransfer(change);
              } catch (e) {
                if (context.mounted) albumError(context, e);
              }
            },
    );
  }
  return change;
}

class _TransferDialog extends ConsumerStatefulWidget {
  const _TransferDialog({
    required this.images,
    required this.copy,
    this.sourceAlbum,
  });
  final Set<String> images;
  final bool copy;
  final String? sourceAlbum;

  @override
  ConsumerState<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends ConsumerState<_TransferDialog> {
  final _targets = <String>{};
  bool _busy = false;
  String get _verb => widget.copy ? context.l10n.copy : context.l10n.move;

  Future<void> _submit() async {
    if (_targets.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final change = await ref
          .read(albumsProvider.notifier)
          .transfer(
            widget.images,
            Set.of(_targets),
            copy: widget.copy,
            sourceAlbum: widget.sourceAlbum,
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
    final count = ref
        .watch(galleryProvider)
        .results
        .where(
          (r) =>
              widget.images.contains(r.id) &&
              data.contains(widget.sourceAlbum, r.id),
        )
        .length;
    final targets = data.albums
        .where((a) => a.id != widget.sourceAlbum)
        .toList();
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        key: const ValueKey('gallery-transfer-dialog'),
        title: Text(
          widget.copy ? context.l10n.galleryCopyTo : context.l10n.galleryMoveTo,
        ),
        content: SizedBox(
          width: 460,
          height: 330,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.l10n.selectedNImages(count)),
              const SizedBox(height: 8),
              Text(
                widget.copy
                    ? context.l10n.galleryCopyHint
                    : widget.sourceAlbum == null
                    ? context.l10n.galleryMoveAllHint
                    : context.l10n.galleryMoveHereHint,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: targets.isEmpty
                    ? Center(child: Text(l10nNow.desktopCreateAnotherGalleryFirst))
                    : ListView.builder(
                        itemCount: targets.length,
                        itemBuilder: (_, i) {
                          final album = targets[i];
                          return ListTile(
                            key: ValueKey(
                              'gallery-transfer-target-${album.id}',
                            ),
                            leading: const Icon(Icons.folder_outlined),
                            title: Text(album.name),
                            selected: _targets.contains(album.id),
                            trailing: widget.copy
                                ? Icon(
                                    _targets.contains(album.id)
                                        ? Icons.check_box
                                        : Icons.check_box_outline_blank,
                                  )
                                : _targets.contains(album.id)
                                ? const Icon(Icons.check)
                                : null,
                            onTap: _busy
                                ? null
                                : () => setState(() {
                                    if (!widget.copy) _targets.clear();
                                    if (!_targets.add(album.id)) {
                                      _targets.remove(album.id);
                                    }
                                  }),
                          );
                        },
                      ),
              ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final id = await showAlbumName(context);
                        if (id != null && mounted) {
                          setState(() {
                            if (!widget.copy) _targets.clear();
                            _targets.add(id);
                          });
                        }
                      },
                icon: const Icon(Icons.create_new_folder_outlined),
                label: Text(l10nNow.desktopNewGallery),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(l10nNow.cancel),
          ),
          FilledButton(
            key: const ValueKey('gallery-transfer-submit'),
            onPressed:
                !_busy &&
                    count > 0 &&
                    _targets.isNotEmpty &&
                    _targets.every(data.exists)
                ? _submit
                : null,
            child: Text(
              _busy
                  ? context.l10n.savingEllipsis
                  : widget.copy && _targets.isNotEmpty
                  ? context.l10n.galleryCopySelection(count, _targets.length)
                  : '$_verb ($count)',
            ),
          ),
        ],
      ),
    );
  }
}
