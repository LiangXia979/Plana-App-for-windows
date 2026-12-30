import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Only used with this request's fresh CLI profile. A path returned in model
/// text is never opened. It can only disambiguate artifacts we found ourselves.
class AgyArtifacts {
  static const _maxBytes = 24 * 1024 * 1024;
  Uint8List? _inline;

  void accept(Map block) {
    if (block['type'] != 'image' || block['data'] is! String) return;
    final data = block['data'] as String;
    if (data.isEmpty || data.length > _maxBytes * 4 ~/ 3) return;
    try {
      final bytes = base64Decode(data);
      if (_supported(bytes)) _inline = bytes;
    } on FormatException {
      // A text-only result may still have a local artifact.
    }
  }

  bool _supported(Uint8List bytes) {
    if (bytes.length < 12 || bytes.length > _maxBytes) return false;
    return (bytes[0] == 0x89 &&
            ascii.decode(bytes.sublist(1, 4), allowInvalid: true) == 'PNG') ||
        (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) ||
        (latin1.decode(bytes.sublist(0, 4)) == 'RIFF' &&
            latin1.decode(bytes.sublist(8, 12)) == 'WEBP');
  }

  Future<Uint8List?> read(Directory home, String answer) async {
    if (_inline != null) return _inline;
    final root = await home.resolveSymbolicLinks();
    final candidates = <File>[];
    var visited = 0;
    await for (final entity in home.list(recursive: true, followLinks: false)) {
      if (++visited > 2048) break;
      if (entity is! File ||
          !const {
            '.png',
            '.jpg',
            '.jpeg',
            '.webp',
          }.contains(p.extension(entity.path).toLowerCase())) {
        continue;
      }
      final parts = p.split(p.relative(entity.path, from: home.path));
      if (!parts.any((s) => s == 'brain' || s == 'artifacts')) continue;
      if (await entity.length() > _maxBytes) continue;
      candidates.add(entity);
    }
    final matching = candidates.where(
      (f) => answer.contains(p.basename(f.path)),
    );
    final file = matching.singleOrNull ?? candidates.singleOrNull;
    if (file == null || !p.isWithin(root, await file.resolveSymbolicLinks())) {
      return null;
    }
    final bytes = await file.readAsBytes();
    return _supported(bytes) ? bytes : null;
  }
}
