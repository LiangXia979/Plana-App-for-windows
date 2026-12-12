import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:plana_app/features/inspiration/external/managed_catalog.dart';
import 'package:plana_app/features/inspiration/external/aaalice_oc.dart';
import 'package:crypto/crypto.dart';

/// Prepare a replacement index without writing to the running application's index.
Future<void> main(List<String> args) async {
  if (args.length != 3) {
    throw ArgumentError('source.json, portrait folder, staging index');
  }
  final dest = File(args[0]).absolute, staging = File(args[2]).absolute;
  final existing = jsonDecode(await dest.readAsString()) as OcRow;
  if (existing['managed'] == true) throw StateError('已经迁移');
  final hive = File.fromUri(Uri.parse(existing['location']));
  final expected = aaaliceOcCatalog(await hive.readAsBytes(), manage: true);
  final store = await ManagedCatalog.open(
    staging,
    p.basename(dest.parent.path),
    hive: hive,
    assetRoot: Directory(args[1]),
  );
  store.record.addAll({
    'added': existing['added'] ?? {},
    'label': existing['label'],
    'location': dest.uri.toString(),
  });
  final originals = {
    for (final c in (expected['characters'] as List))
      for (final f in c['forms']) f['id']: f,
  };
  if (originals.length != store.items.length) throw StateError('形态数不一致');
  var n = 0;
  for (final item in store.items) {
    final f = item.form, old = originals[f['id']];
    if (old == null ||
        f['prompt'] != old['prompt'] ||
        f['negativePrompt'] != old['negativePrompt'] ||
        f['thumbnailScale'] != old['thumbnailScale'] ||
        f['isFavorite'] != old['isFavorite']) {
      throw StateError('形态数据不一致');
    }
    if (old['originalImage'] != null) {
      final original = File(old['originalImage']),
          copy = File(f['originalImage']);
      if (sha256.convert(await original.readAsBytes()).toString() !=
              sha256.convert(await copy.readAsBytes()).toString() ||
          !File(f['image']).existsSync()) {
        throw StateError('缩略图不一致');
      }
      n++;
    }
  }
  await store.save();
  stdout.writeln(
    'verified characters=${store.characters.length} forms=${store.items.length} thumbnails=$n',
  );
}
