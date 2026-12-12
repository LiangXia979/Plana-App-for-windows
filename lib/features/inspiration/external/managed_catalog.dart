import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
import '../../../core/store/atomic_file.dart';
import 'aaalice_oc.dart';

typedef OcRow = Map<String, dynamic>;
typedef OcItem = ({OcRow character, OcRow form});
String newOcId() => List.generate(
  16,
  (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();
List<String> ocWords(String text) => text
    .split(RegExp('[,，、\\n]'))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toSet()
    .toList();
const rootCategory = 'user-oc-library';
List<OcRow> _rows(dynamic v) => (v as List).cast<OcRow>();

class ManagedCatalog {
  ManagedCatalog(this.file, this.id, this.record) {
    _savedImages = _imagePaths();
  }
  late Set<String> _savedImages;
  Set<String> _imagePaths() => {
    for (final i in items)
      for (final k in ['image', 'originalImage'])
        if (i.form[k] case final String path) path,
  };

  final File file;
  final String id;
  final OcRow record;
  OcRow get catalog => record['catalog'] as OcRow;
  List<OcRow> get characters => _rows(catalog['characters']);
  List<OcRow> get categories => _rows(catalog['categories']);
  Directory get assets => Directory(record['assetRoot']);
  Iterable<OcItem> get items sync* {
    for (final c in characters) {
      for (final f in _rows(c['forms'])) {
        yield (character: c, form: f);
      }
    }
  }

  static Future<ManagedCatalog> open(
    File file,
    String id, {
    File? hive,
    Directory? assetRoot,
  }) async {
    final previous = await file.exists()
        ? jsonDecode(await file.readAsString()) as OcRow
        : <String, dynamic>{};
    if (previous['managed'] == true) return ManagedCatalog(file, id, previous);
    final catalog = hive == null
        ? <String, dynamic>{
            'name': '本地 OC 角色库',
            'characters': <OcRow>[],
            'categories': <OcRow>[
              {'id': rootCategory, 'name': 'OC 角色库'},
            ],
          }
        : aaaliceOcCatalog(await hive.readAsBytes(), manage: true);
    final store = ManagedCatalog(file, id, {
      ...previous,
      'sourceId': id,
      'managed': true,
      'location': file.absolute.uri.toString(),
      'guest': false,
      'label': previous['label'] ?? '本地 OC 角色库',
      'assetRoot':
          (assetRoot ?? Directory(p.join(file.parent.path, 'portraits')))
              .absolute
              .path,
      'catalog': catalog,
    });
    await store._ownImages(catalog);
    await store.save();
    return store;
  }

  Future<void> _ownImages(OcRow incoming) async {
    final migrated = <String, String>{};
    for (final c in _rows(incoming["characters"])) {
      for (final f in _rows(c["forms"])) {
        final path = f['originalImage'] as String?;
        if (path == null || path.isEmpty) continue;
        if (!await File(path).exists()) {
          throw FileSystemException('未找到旧库的缩略图，原词库未改动', path);
        }
        final owned = migrated[path] ??= await storeImage(
          await File(path).readAsBytes(),
        );
        f['originalImage'] = owned;
        f['image'] = owned;
        final x = (f['thumbnailOffsetX'] as num? ?? 0).toDouble(),
            y = (f['thumbnailOffsetY'] as num? ?? 0).toDouble(),
            scale = (f['thumbnailScale'] as num? ?? 1).toDouble();
        if (x != 0 || y != 0 || scale != 1) await crop(f, x, y, scale);
      }
    }
  }

  Future<int> importHive(File file) async {
    final data = aaaliceOcCatalog(await file.readAsBytes(), manage: true);
    await _ownImages(data);
    _merge(data);
    return _rows(
      data['characters'],
    ).fold<int>(0, (n, c) => n + _rows(c['forms']).length);
  }

  Future<void> save() async {
    final current = _imagePaths();
    await writeStringAtomic(file, jsonEncode(record));
    final unused = _savedImages.difference(current);
    _savedImages = current;
    for (final path in unused) {
      if (p.equals(p.dirname(path), assets.path) &&
          RegExp(r'^[a-f0-9]{64}\.img$').hasMatch(p.basename(path))) {
        final old = File(path);
        if (await old.exists()) await old.delete();
      }
    }
  }

  Future<String> storeImage(Uint8List bytes) async {
    if (im.findDecoderForData(bytes) == null) {
      throw const FormatException('不支持的图片格式');
    }
    final target = File(p.join(assets.path, '${sha256.convert(bytes)}.img'));
    if (!await target.exists()) await writeBytesAtomic(target, bytes);
    return target.path;
  }

  Future<void> replaceImage(OcRow f, Uint8List? image) async {
    final path = image == null ? null : await storeImage(image);
    f.addAll({
      'originalImage': path,
      'image': path,
      'thumbnailOffsetX': 0.0,
      'thumbnailOffsetY': 0.0,
      'thumbnailScale': 1.0,
    });
  }

  Future<void> crop(OcRow f, double x, double y, double zoom) async {
    final original = f['originalImage'] as String;
    final image = im.decodeImage(await File(original).readAsBytes());
    if (image == null) throw const FormatException('无法读取立绘');
    final width = (min(image.width, image.height * 2.5) / zoom).round().clamp(
      1,
      image.width,
    );
    final height = (width / 2.5).round().clamp(1, image.height);
    final cropped = im.copyCrop(
      image,
      x: ((image.width - width) * (1 + x) / 2).round(),
      y: ((image.height - height) * (1 + y) / 2).round(),
      width: width,
      height: height,
    );
    final path = await storeImage(im.encodePng(cropped));
    f.addAll({
      'image': path,
      'thumbnailOffsetX': x,
      'thumbnailOffsetY': y,
      'thumbnailScale': zoom,
    });
  }

  void resetCrop(OcRow f) => f.addAll({
    'image': f['originalImage'],
    'thumbnailOffsetX': 0.0,
    'thumbnailOffsetY': 0.0,
    'thumbnailScale': 1.0,
  });
  void deleteForm(OcItem item) {
    final forms = _rows(item.character['forms'])..remove(item.form);
    if (forms.isEmpty) characters.remove(item.character);
  }

  String categoryName(String id) {
    final names = <String>[], seen = <String>{};
    while (id != rootCategory && seen.add(id)) {
      final row = categories.where((r) => r['id'] == id).firstOrNull;
      if (row == null) break;
      names.insert(0, row['name']);
      id = row['parentId'] ?? rootCategory;
    }
    return names.isEmpty ? 'OC 角色库' : names.join(' / ');
  }

  // Assets are named by digest. Packages carry bytes once even when views share a portrait.
  Future<void> exportPackage(File file) async {
    final copy = jsonDecode(jsonEncode(catalog)) as OcRow;
    final files = <String, String>{};
    for (final c in _rows(copy['characters'])) {
      for (final f in _rows(c['forms'])) {
        for (final k in ['image', 'originalImage']) {
          final path = f[k] as String?;
          if (path == null || path.isEmpty) continue;
          final name = p.basename(path);
          files[name] = path;
          f[k] = name;
        }
      }
    }
    final encoder = ZipFileEncoder()..create(file.path);
    try {
      encoder.addArchiveFile(
        ArchiveFile.string('catalog.json', jsonEncode(copy)),
      );
      for (final e in files.entries) {
        await encoder.addFile(File(e.value), 'portraits/${e.key}');
      }
    } finally {
      await encoder.close();
    }
  }

  Future<int> importPackage(File file) async {
    final input = InputFileStream(file.path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final index = archive.findFile('catalog.json');
      if (index == null) throw const FormatException('没有找到 OC 资料清单');
      final incoming = jsonDecode(utf8.decode(index.content)) as OcRow;
      final paths = <String, String>{};
      var count = 0;
      for (final c in _rows(incoming['characters'])) {
        if (c['id'] is! String || c['name'] is! String) {
          throw const FormatException('角色资料不完整');
        }
        for (final f in _rows(c['forms'])) {
          if (f['id'] is! String ||
              f['name'] is! String ||
              f['prompt'] is! String) {
            throw const FormatException('形态资料不完整');
          }
          for (final k in ['image', 'originalImage']) {
            final name = f[k] as String?;
            if (name == null || name.isEmpty) continue;
            final asset = archive.findFile('portraits/$name');
            if (asset == null) throw const FormatException('资料包缺少立绘');
            f[k] = paths[name] ??= await storeImage(asset.content);
          }
          count++;
        }
      }
      _merge(incoming);
      return count;
    } finally {
      await input.close();
    }
  }

  void _merge(OcRow incoming) {
    final existing = {for (final c in characters) c['id']: c};
    for (final c in _rows(incoming['characters'])) {
      final target = existing[c['id']];
      if (target == null) {
        characters.add(c);
      } else {
        final combined = {
          for (final f in _rows(target['forms'])) f['id']: f,
          for (final f in _rows(c['forms'])) f['id']: f,
        };
        target.addAll({...c, 'forms': combined.values.toList()});
      }
    }
    final groups = {
      for (final r in categories) r['id']: r,
      for (final r in _rows(incoming['categories'])) r['id']: r,
    };
    catalog['categories'] = groups.values.toList();
  }
}
