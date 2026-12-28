import '../../../l10n/l10n.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/store/app_stores.dart';
import '../../generate/widgets/common.dart' show hintSnack;
import '../gallery_output_folder.dart';
import '../gallery_state.dart';
import '../models.dart';
import 'gallery_toolbar_button.dart';

Future<void> locateGalleryOriginal(
  BuildContext context,
  WidgetRef ref,
  ResultImage result,
) async {
  if (ref.read(galleryOutputFolderProvider)) return;
  try {
    final found = await ref
        .read(galleryOutputFolderProvider.notifier)
        .reveal(result);
    if (context.mounted && !found) {
      hintSnack(context, context.l10n.galleryLocateMissing);
    }
  } on TimeoutException {
    if (context.mounted) {
      hintSnack(
        context,
        context.l10n.desktopOpeningTheImagesFolderTimedOutTryAgain,
      );
    }
  } catch (_) {
    if (context.mounted) hintSnack(context, context.l10n.galleryLocateFailed);
  }
}

/// Secondary-click on the creation canvas and history leaves the current
/// selection untouched. Temporary-only works have no managed output.
class GalleryOriginalMenu extends ConsumerWidget {
  const GalleryOriginalMenu({
    super.key,
    required this.result,
    required this.child,
  });
  final ResultImage result;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => GestureDetector(
    onSecondaryTapUp: (details) async {
      if (result.fromTemporaryGallery &&
          !ref.read(galleryProvider).results.any((r) => r.id == result.id)) {
        return;
      }
      final overlay =
          Navigator.of(context).overlay!.context.findRenderObject()!
              as RenderBox;
      final point = overlay.globalToLocal(details.globalPosition);
      final selected = await showMenu<bool>(
        context: context,
        position: RelativeRect.fromSize(point & Size.zero, overlay.size),
        items: [
          PopupMenuItem(
            value: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.folder_open_outlined, size: 19),
                const SizedBox(width: 10),
                Flexible(child: Text(context.l10n.galleryLocateFile)),
              ],
            ),
          ),
        ],
      );
      if (selected == true && context.mounted) {
        await locateGalleryOriginal(context, ref, result);
      }
    },
    child: child,
  );
}

/// The archive folder is shared by the library overview and its image browser.
class GalleryOutputFolderButton extends ConsumerStatefulWidget {
  const GalleryOutputFolderButton({super.key, this.albumId});
  final String? albumId;

  @override
  ConsumerState<GalleryOutputFolderButton> createState() =>
      _GalleryOutputFolderButtonState();
}

class _GalleryOutputFolderButtonState
    extends ConsumerState<GalleryOutputFolderButton> {
  bool get _visible => TickerMode.getValuesNotifier(context).value.enabled;

  Future<void> _open() async {
    final store = ref.read(appStoresProvider).desktopOutput;
    final albumId = widget.albumId;
    try {
      await ref
          .read(galleryOutputFolderProvider.notifier)
          .open(albumId: albumId);
      if (mounted && _visible && store.lastMigration?.hasErrors == true) {
        hintSnack(
          context,
          context.l10n.desktopSomeOlderImagesAreStillInTheirOriginal,
        );
      }
    } on TimeoutException {
      if (mounted && _visible) {
        hintSnack(
          context,
          context.l10n.desktopOpeningTheImagesFolderTimedOutTryAgain,
        );
      }
    } catch (_) {
      if (mounted && _visible) {
        hintSnack(
          context,
          context.l10n.cannotOpenArtFolder(store.browseFolder(albumId).path),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final opening = ref.watch(galleryOutputFolderProvider);
    return Tooltip(
      message: context.l10n.autoSavePath(
        ref
            .watch(appStoresProvider)
            .desktopOutput
            .browseFolder(widget.albumId)
            .path,
      ),
      child: GalleryToolbarButton(
        key: const ValueKey('desktop-gallery-folder'),
        onPressed: opening ? null : _open,
        icon: Icons.folder_open_outlined,
        label: opening
            ? context.l10n.openingFolder
            : context.l10n.artworkFolder,
      ),
    );
  }
}
