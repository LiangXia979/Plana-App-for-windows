import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:plana_app/core/store/desktop_output_store.dart';
import 'package:plana_app/features/gallery/models.dart';

/// Simulate files written by releases that recorded ownership in a sidecar.
extension LegacyOutputFixture on DesktopOutputStore {
  Future<File> saveLegacy(ResultImage image, {String? albumId}) async {
    var file = await save(image);
    if (albumId != null) {
      final folder = Directory(p.join(root.path, '图库', albumId));
      await folder.create(recursive: true);
      file = await file.rename(p.join(folder.path, p.basename(file.path)));
    }
    await File(p.setExtension(file.path, '.json')).writeAsString(
      jsonEncode({
        'managedBy': 'plana-gallery',
        'id': image.id,
        'createdAt': image.createdAt,
        if (image.savedFromHistory != null)
          'numberedName': p.basenameWithoutExtension(file.path),
        'width': image.width,
        'height': image.height,
        'prompt': null,
        'negativePrompt': null,
      }),
    );
    return file;
  }
}
