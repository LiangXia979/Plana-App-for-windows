import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'cache_sweep.dart';
import '../platform/windows_diagnostics.dart';
import 'desktop_output_location.dart';

/// 存储管理的目录扫描:各功能位置的占用与条目数。
/// 纯文件系统视角,不碰业务 provider——扫描不加载任何库。
class StorageCategory {
  const StorageCategory({
    required this.key,
    required this.bytes,
    this.count,
    this.cleanableBytes,
  });

  final String key;
  final int bytes;
  final int? cleanableBytes;

  /// 条目数(图库张数/blob 个数/编码条数…);不适用为 null。
  final int? count;
}

class StorageReport {
  const StorageReport({
    required this.totalBytes,
    required this.categories,
    required this.otherBytes,
  });

  /// All scanned files, including the separate works folder.
  final int totalBytes;
  int get appBytes => totalBytes - (this['outputs']?.bytes ?? 0);
  final List<StorageCategory> categories;

  /// 未归类部分(debug 资产解压/系统杂项/零散配置)。
  final int otherBytes;

  StorageCategory? operator [](String key) {
    for (final c in categories) {
      if (c.key == key) return c;
    }
    return null;
  }
}

String _pathKey(String path) {
  final normalized = p.normalize(p.absolute(path));
  return Platform.isWindows ? normalized.toLowerCase() : normalized;
}

bool _within(String root, String path) =>
    root == path || p.isWithin(root, path);

/// One snapshot keeps overlapping roots and categories from counting a file
/// twice. Per-directory traversal retains readable siblings if one child fails.
class _StorageSnapshot {
  final files = <String, int>{};
  final _visited = <String>{};
  final _entries = <String>{};
  final _categorized = <String>{};

  Future<void> read(FileSystemEntity root) async {
    final key = _pathKey(root.path);
    if (!_visited.add(key)) return;
    try {
      // list(followLinks: false) alone does not protect a root that is a link.
      final type = await FileSystemEntity.type(root.path, followLinks: false);
      if (type == FileSystemEntityType.file) {
        files[key] = await File(root.path).length();
        _entries.add(key);
      } else if (type == FileSystemEntityType.directory) {
        _entries.add(key);
        await for (final child in Directory(
          root.path,
        ).list(followLinks: false)) {
          await read(child);
        }
      }
    } on FileSystemException {
      // Missing, locked or removed during the scan: keep the rest of the scan.
    }
  }

  int count(Directory directory, {String? suffix}) {
    final root = _pathKey(directory.path);
    return _entries.where((entry) {
      if (entry == root) return false;
      if (p.dirname(entry) != root) {
        return false;
      }
      return suffix == null ||
          (files.containsKey(entry) && entry.endsWith(suffix));
    }).length;
  }

  int countFiles(Iterable<Directory> directories, {required String suffix}) {
    final roots = directories.map((directory) => _pathKey(directory.path));
    return files.keys
        .where(
          (file) =>
              file.endsWith(suffix) && roots.any((root) => _within(root, file)),
        )
        .length;
  }

  StorageCategory category(
    String key,
    Iterable<FileSystemEntity> roots, {
    int? count,
  }) {
    final paths = roots.map((root) => _pathKey(root.path)).toList();
    var bytes = 0;
    for (final file in files.entries) {
      if (!_categorized.contains(file.key) &&
          paths.any((root) => _within(root, file.key))) {
        _categorized.add(file.key);
        bytes += file.value;
      }
    }
    return StorageCategory(key: key, bytes: bytes, count: count);
  }
}

StorageReport? lastStorageReport;

/// 全量扫描。key 清单:gallery / blobs / vibeLib / vibeEnc / charLib /
/// imgCache / codexCache / tagPrev / models / temp / outputs (Windows)。
///
/// 分类要跟着新目录一起加 —— 漏一个,那块占用就只能沉进 [StorageReport.otherBytes]
/// 里,用户看着「其他」莫名涨几十 MB 又找不到清理入口(法典缓存单部最大 ~11 MB,
/// 就这么隐身过一阵)。
Future<StorageReport> scanStorage({
  bool? windows,
  String? executablePath,
  Iterable<Directory>? desktopOutputRoots,
  Directory? historyDirectory,
}) async {
  final isWindows = windows ?? Platform.isWindows;
  final sup = await getApplicationSupportDirectory();
  final tmp = await getTemporaryDirectory();
  final tempRoots = await temporaryStorageRoots(tmp, windows: isWindows);
  Directory? docs;
  try {
    docs = await getApplicationDocumentsDirectory();
  } catch (_) {}

  Directory sub(String name) => Directory(p.join(sup.path, name));

  final outputs = <Directory>[];
  final documentRoots = <Directory>[];
  if (isWindows) {
    // Only the works leaf is ours: never scan the executable's installation
    // directory. Legacy leaves remain counted until migration succeeds.
    for (final directory
        in desktopOutputRoots ??
            [
              desktopWorksDirectory(executablePath: executablePath),
              legacyExecutableWorksDirectory(executablePath: executablePath),
              ...await readDesktopWorksRoots(sup),
              sub('outputs'),
              if (docs != null) legacyDesktopWorksDirectory(docs),
            ]) {
      if (!isPlainOutputDirectory(directory)) continue;
      outputs.add(directory);
      documentRoots.add(directory);
    }
  } else if (docs != null) {
    // Mobile path_provider documents and temporary roots are app-private.
    documentRoots.add(docs);
  }

  final history = historyDirectory ?? sub('gallery/history');
  final disk = await Isolate.run(
    () =>
        _scanRoots(sup, tempRoots, documentRoots, outputs, history, isWindows),
  );
  var report = disk;
  if (isWindows && Platform.isWindows) {
    try {
      final usage = await windowsDiagnostics.storageUsage();
      // Runner diagnostics live under LocalAppData, outside the roaming support
      // root and the individual temporary/output leaves counted above.
      report = StorageReport(
        totalBytes: disk.totalBytes + usage.total,
        otherBytes: disk.otherBytes,
        categories: [
          ...disk.categories,
          StorageCategory(
            key: 'diagnostics',
            bytes: usage.total,
            cleanableBytes: usage.cleanable,
          ),
        ],
      );
    } on Exception {
      /* Other categories remain available with an older runner. */
    }
  }
  lastStorageReport = report;
  return report;
}

Future<StorageReport> _scanRoots(
  Directory sup,
  List<FileSystemEntity> tempRoots,
  List<Directory> documentRoots,
  List<Directory> outputs,
  Directory history,
  bool isWindows,
) async {
  Directory sub(String name) => Directory(p.join(sup.path, name));
  final snapshot = _StorageSnapshot();
  for (final root in <FileSystemEntity>[
    sup,
    history,
    ...tempRoots,
    ...documentRoots,
  ]) {
    await snapshot.read(root);
  }

  final supportKey = _pathKey(sup.path);
  final models = [
    for (final path in snapshot.files.keys)
      if (p.dirname(path) == supportKey &&
          _legacyModel.hasMatch(p.basename(path)))
        File(path),
  ];

  StorageCategory supportCategory(
    String key,
    String directory, {
    String? countDirectory,
    String? suffix,
  }) => snapshot.category(key, [
    sub(directory),
  ], count: snapshot.count(sub(countDirectory ?? directory), suffix: suffix));

  final categories = <StorageCategory>[
    snapshot.category(
      'history',
      [history],
      count:
          snapshot.count(history, suffix: '.png') +
          snapshot.count(history, suffix: '.webp'),
    ),
    supportCategory(
      'gallery',
      'gallery',
      countDirectory: 'gallery/images',
      suffix: '.png',
    ),
    supportCategory('blobs', 'blobs'),
    supportCategory(
      'vibeLib',
      'vibe_library',
      countDirectory: 'vibe_library/files',
    ),
    supportCategory('vibeEnc', 'vibe_encodings', suffix: '.enc'),
    supportCategory(
      'charLib',
      'charref_library',
      countDirectory: 'charref_library/files',
    ),
    supportCategory('imgCache', 'img_cache'),
    supportCategory('codexCache', 'codex_cache', suffix: '.json'),
    supportCategory('tagPrev', 'tag_previews', suffix: '.jpg'),
    if (models.isNotEmpty)
      snapshot.category('models', models, count: models.length),
    if (isWindows)
      snapshot.category(
        'outputs',
        outputs,
        count: snapshot.countFiles(outputs, suffix: '.png'),
      ),
    snapshot.category(
      'temp',
      tempRoots,
      count: tempRoots.fold<int>(
        0,
        (sum, root) => sum + (root is Directory ? snapshot.count(root) : 1),
      ),
    ),
  ];

  final total = snapshot.files.values.fold<int>(0, (sum, bytes) => sum + bytes);
  var categorized = 0;
  for (final c in categories) {
    categorized += c.bytes;
  }
  return StorageReport(
    totalBytes: total,
    categories: categories,
    otherBytes: (total - categorized).clamp(0, total),
  );
}

// 显示和手动清理只匹配旧版随程序下载的模型文件。
final _legacyModel = RegExp(
  r'^(?:digital-art|ultrasharp|ultramix_balanced|remacri|upscayl-lite|upscayl-standard|real-esrgan|realesrgan)-4x\.(?:bin|param)(?:\.tmp)?$',
  caseSensitive: false,
);

/// 删除支持目录顶层遗留的本地超分模型文件（`.bin` / `.param` 及临时文件）。
/// 仅扫描顶层普通文件，不递归 `blobs/` 等子目录。
Future<void> clearRetiredUpscaleModels({Directory? root}) async {
  try {
    final sup = root ?? await getApplicationSupportDirectory();
    await for (final e in sup.list(followLinks: false)) {
      if (e is! File) continue;
      if (!_legacyModel.hasMatch(p.basename(e.path))) continue;
      try {
        await e.delete();
      } catch (_) {}
    }
  } catch (_) {}
}

/// 人读字节格式(1.2 GB / 34.5 MB / 890 KB / 12 B)。
String fmtBytes(int bytes) {
  if (bytes >= 1 << 30) {
    return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
  }
  if (bytes >= 1 << 20) {
    return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1 << 10) {
    return '${(bytes / (1 << 10)).toStringAsFixed(0)} KB';
  }
  return '$bytes B';
}
