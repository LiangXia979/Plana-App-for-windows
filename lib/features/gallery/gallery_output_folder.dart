import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/desktop_directory.dart';
import '../../core/store/app_stores.dart';
import 'models.dart';

/// Both the overview and album toolbar share this operation. A kept-alive page
/// or a newly mounted album must not launch a second Explorer while it is busy.
final galleryOutputFolderProvider =
    NotifierProvider<GalleryOutputFolderNotifier, bool>(
      GalleryOutputFolderNotifier.new,
    );

class GalleryOutputFolderNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  Future<void> open({String? albumId}) async {
    final directory = ref
        .read(appStoresProvider)
        .desktopOutput
        .browseFolder(albumId);
    final launcher = ref.read(desktopDirectoryLauncherProvider);
    await _run((current) => launcher.open(directory, isCurrent: current));
  }

  Future<bool> reveal(ResultImage image) async {
    final output = ref.read(appStoresProvider).desktopOutput;
    final launcher = ref.read(desktopDirectoryLauncherProvider);
    var found = false;
    await _run((current) async {
      final file = await output.locateOriginal(image);
      if (file == null || !current()) return;
      found = true;
      await launcher.reveal(file, isCurrent: current);
    });
    return found;
  }

  Future<void> _run(Future<void> Function(bool Function()) launch) async {
    if (state) return;
    var current = true;
    state = true;
    try {
      // Legacy migration already runs as boot maintenance. Opening the folder
      // must not wait for a whole archive, pending save, or offline old path.
      await launch(
        () => current && ref.mounted,
      ).timeout(const Duration(seconds: 10));
    } finally {
      // A timed-out filesystem preparation must not launch a late window.
      current = false;
      if (ref.mounted) state = false;
    }
  }
}
