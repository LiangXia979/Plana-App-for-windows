import '../util/webp_to_png.dart' show isWebp;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../features/gallery/models.dart';
import 'date_album.dart';
import 'atomic_file.dart';
import 'desktop_output_location.dart';

class DesktopOutputMigrationReport {
  const DesktopOutputMigrationReport({
    this.migrated = 0,
    this.issues = const [],
  });

  final int migrated;

  /// A failed pair is kept at its original location. The gallery in AppData is
  /// independent and is never modified by a works-folder migration.
  final List<String> issues;
  bool get hasErrors => issues.isNotEmpty;
}

/// Stores originals by their local creation date. Older installations also wrote sidecars.
/// Opening the app never creates an empty date directory.
class DesktopOutputStore {
  DesktopOutputStore(
    this.root, {
    Iterable<Directory> legacyRoots = const [],
    this.locationIssues = const [],
    this.publicOriginal,
  }) : legacyRoots = List.unmodifiable(
         {
           for (final directory in legacyRoots)
             if (outputPathKey(directory.path) != outputPathKey(root.path))
               outputPathKey(directory.path): directory,
         }.values,
       );

  final Directory root;
  final List<Directory> legacyRoots;
  final File? Function(String id)? publicOriginal;
  final List<String> locationIssues;
  Future<void> _tail = Future.value();
  final _deleted = <String>{};
  Future<DesktopOutputMigrationReport>? _migration;
  DesktopOutputMigrationReport? lastMigration;
  bool get migrating => _migration != null;
  Future<void> get idle async {
    await _migration;
    await _tail;
  }

  Future<T> _queue<T>(Future<T> Function() action) {
    final work = _tail.then((_) => action());
    _tail = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }

  String _identity(ResultImage result) => '${result.id}_${result.createdAt}';

  Directory folderFor(DateTime date) =>
      Directory(p.join(root.path, desktopDayKey(date)));

  Future<File> save(ResultImage result, {Uint8List? originalBytes}) =>
      _queue(() => _save(result, originalBytes ?? result.bytes));

  Future<File> _save(ResultImage result, Uint8List? bytes) async {
    if (_deleted.contains(_identity(result))) throw StateError('图片已删除');
    if (bytes == null || bytes.isEmpty) throw StateError('图片尚未就绪');
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(result.id)) {
      throw ArgumentError('Invalid image ID');
    }
    final date = DateTime.fromMillisecondsSinceEpoch(result.createdAt);
    final folder = folderFor(date);
    _checkFolder(folder);
    await folder.create(recursive: true);
    _checkFolder(folder);
    final numbered =
        result.savedFromHistory != null || result.fromTemporaryGallery;
    final day = desktopDayKey(date);
    var next = 1;
    if (numbered) {
      await for (final entry in folder.list(followLinks: false)) {
        final number = _numberedStem.firstMatch(
          p.basenameWithoutExtension(entry.path),
        );
        if (number != null && number[1] == day) {
          final value = int.parse(number[2]!);
          if (value >= next) next = value + 1;
        }
      }
    }
    final stem = _identity(result);
    final extension = isWebp(bytes) ? '.webp' : '.png';
    for (var suffix = 0; suffix < 10000; suffix++) {
      final name = numbered
          ? '${day}_${(next + suffix).toString().padLeft(4, '0')}'
          : '$stem${suffix == 0 ? '' : '_$suffix'}';
      final target = File('${folder.path}/$name$extension');
      final other = File(
        '${folder.path}/$name${extension == '.png' ? '.webp' : '.png'}',
      );
      final sidecar = File('${folder.path}/$name.json');
      final pending = File('${folder.path}/$name.png.part');
      if (_exists(target) ||
          _exists(other) ||
          _exists(sidecar) ||
          _exists(pending)) {
        continue;
      }
      try {
        await pending.create(exclusive: true);
      } on FileSystemException {
        if (await pending.exists()) continue;
        rethrow;
      }
      if (_exists(target) || _exists(other) || _exists(sidecar)) {
        await pending.delete();
        continue;
      }
      try {
        await pending.writeAsBytes(bytes, flush: true);
        // A separately reserved .part name prevents two app instances colliding.
        await commitPendingFile(pending, target);
        return target;
      } catch (_) {
        if (await pending.exists()) await pending.delete();
        rethrow;
      }
    }
    throw StateError('无法分配新的图片文件名');
  }

  Future<void> discardUncommittedFile(File image) => _queue(() async {
    if (await image.exists()) await image.delete();
  });

  static bool _exists(FileSystemEntity file) =>
      FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.notFound;

  void _checkFolder(Directory folder) {
    if (!isPlainOutputDirectory(folder)) {
      throw FileSystemException('作品目录不可写或包含链接，已保留原文件', folder.path);
    }
  }

  /// Enumerate only the date and album folders produced by this store. Avoid
  /// recursive walks into arbitrary user folders even inside the works leaf.
  Stream<File> _sidecars(Directory outputRoot) async* {
    if (!isPlainOutputDirectory(outputRoot)) return;
    final folders = <Directory>[];
    for (final entry in await _listFolder(outputRoot)) {
      if (entry is! Directory || !isPlainOutputDirectory(entry)) continue;
      final name = p.basename(entry.path);
      if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(name)) {
        folders.add(entry);
      } else if (name == '图库') {
        for (final album in await _listFolder(entry)) {
          if (album is Directory &&
              RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(p.basename(album.path)) &&
              isPlainOutputDirectory(album)) {
            folders.add(album);
          }
        }
      }
    }
    for (final folder in folders) {
      if (!isPlainOutputDirectory(folder)) continue;
      // Finish listing before a migrated/deleted pair removes its empty folder.
      final entries = await _listFolder(folder);
      for (final entry in entries) {
        if (entry is File && p.extension(entry.path) == '.json') yield entry;
      }
    }
  }

  Future<List<FileSystemEntity>> _listFolder(Directory directory) async {
    try {
      return await directory.list(followLinks: false).toList();
    } on FileSystemException catch (error) {
      // A missing old installation is normal. Access-denied/IO errors must reach
      // the caller: treating them as an empty folder could orphan works when a
      // gallery deletion is waiting for output cleanup to complete.
      final code = error.osError?.errorCode;
      if (code == 2 || (Platform.isWindows && code == 3)) return [];
      rethrow;
    }
  }

  /// Retryable background migration. Queue each pair separately so a large
  /// archive cannot hold up a newly generated image or a gallery deletion.
  Future<DesktopOutputMigrationReport> migrateLegacy() {
    if (_migration case final running?) return running;
    final work = _migrateLegacy();
    _migration = work;
    work.then((report) {
      lastMigration = report;
      _migration = null;
    });
    return work;
  }

  Future<DesktopOutputMigrationReport> _migrateLegacy() async {
    var migrated = 0;
    final issues = [...locationIssues];
    for (final oldRoot in legacyRoots) {
      try {
        _checkFolder(oldRoot);
        await for (final source in _sidecars(oldRoot)) {
          try {
            if (await _queue(() => _migratePair(oldRoot, source))) migrated++;
          } catch (error) {
            issues.add('${p.basename(source.path)}：$error');
          }
          // Yield between pairs, including cached/small files.
          await Future<void>.delayed(Duration.zero);
        }
        _removeEmptyFolder(oldRoot);
      } catch (error) {
        issues.add('${oldRoot.path}：$error');
      }
    }
    return DesktopOutputMigrationReport(
      migrated: migrated,
      issues: List.unmodifiable(issues),
    );
  }

  Future<Digest> _digest(File file) => sha256.bind(file.openRead()).first;

  Future<void> _copyInto(File source, File reserved) async {
    final handle = await reserved.open(mode: FileMode.write);
    try {
      await for (final chunk in source.openRead()) {
        await handle.writeFrom(chunk);
      }
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  Future<bool> _matches(File file, int length, Digest digest) async =>
      FileSystemEntity.typeSync(file.path, followLinks: false) ==
          FileSystemEntityType.file &&
      await file.length() == length &&
      await _digest(file) == digest;

  static final _numberedStem = RegExp(
    r'^(\d{4}-\d{2}-\d{2})_(\d{4,})(?:_\d+)?$',
  );

  bool _matchesStem(String filename, String stem) =>
      filename == stem ||
      (filename.startsWith('${stem}_') &&
          RegExp(r'^\d+$').hasMatch(filename.substring(stem.length + 1)));

  Future<bool> _migratePair(Directory oldRoot, File sidecar) async {
    _checkFolder(sidecar.parent);
    if (!sidecar.existsSync()) return false; // A queued deletion won first.
    final sourceName = p.basenameWithoutExtension(sidecar.path);
    if (!RegExp(r'^[a-zA-Z0-9_-]+_\d+(?:_\d+)?$').hasMatch(sourceName)) {
      return false;
    }
    if (FileSystemEntity.typeSync(sidecar.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }
    final metadata = jsonDecode(await sidecar.readAsString());
    if (metadata is! Map ||
        metadata['id'] is! String ||
        metadata['createdAt'] is! int ||
        !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(metadata['id'] as String)) {
      return false;
    }
    // Earlier releases did not stamp managedBy. Accept only their complete
    // identifying metadata shape, never an arbitrary JSON next to a PNG.
    if (metadata['managedBy'] != 'plana-gallery' &&
        (metadata['managedBy'] != null ||
            metadata['width'] is! int ||
            metadata['height'] is! int ||
            !metadata.containsKey('prompt') ||
            !metadata.containsKey('negativePrompt'))) {
      return false;
    }
    final identity = '${metadata['id']}_${metadata['createdAt']}';
    final numberedName = metadata['numberedName'];
    final stem =
        metadata['managedBy'] == 'plana-gallery' &&
            numberedName is String &&
            _numberedStem.hasMatch(numberedName)
        ? numberedName
        : identity;
    if (!_matchesStem(sourceName, stem) || _deleted.contains(identity)) {
      return false;
    }
    final extension = metadata['format'] == 'webp' ? '.webp' : '.png';
    final sourcePng = File(p.setExtension(sidecar.path, extension));
    final registered = publicOriginal?.call(metadata['id'] as String);
    if (registered != null &&
        outputPathKey(registered.path) == outputPathKey(sourcePng.path)) {
      return false;
    }
    final sourceType = FileSystemEntity.typeSync(
      sourcePng.path,
      followLinks: false,
    );
    if (sourceType == FileSystemEntityType.notFound) return false;
    if (sourceType != FileSystemEntityType.file) {
      throw FileSystemException('作品图片不是普通文件，已保留原文件', sourcePng.path);
    }
    final folder = folderFor(
      DateTime.fromMillisecondsSinceEpoch(metadata['createdAt'] as int),
    );
    _checkFolder(folder);
    await folder.create(recursive: true);
    _checkFolder(folder);
    final pngLength = await sourcePng.length();
    final jsonLength = await sidecar.length();
    final pngDigest = await _digest(sourcePng);
    final jsonDigest = await _digest(sidecar);

    for (var suffix = 0; suffix < 10000; suffix++) {
      final name = '$stem${suffix == 0 ? '' : '_$suffix'}';
      final png = File(p.join(folder.path, '$name$extension'));
      final json = File(p.join(folder.path, '$name.json'));
      final pending = File(p.join(folder.path, '$name.png.part'));
      final other = File(
        p.join(folder.path, '$name${extension == '.png' ? '.webp' : '.png'}'),
      );
      if (_exists(other)) continue;
      if (_exists(pending)) continue; // A different process is saving it.
      final existsPng = _exists(png);
      final existsJson = _exists(json);
      final alreadyCopied =
          existsPng &&
          existsJson &&
          await _matches(png, pngLength, pngDigest) &&
          await _matches(json, jsonLength, jsonDigest);
      if (!alreadyCopied && (existsPng || existsJson)) continue;

      final created = <File>[];
      var verified = alreadyCopied;
      try {
        if (!alreadyCopied) {
          // Exclusive final-name reservations also coexist with older builds,
          // which check the PNG before taking their separate .part reservation.
          try {
            await png.create(exclusive: true);
          } on FileSystemException {
            if (_exists(png)) continue;
            rethrow;
          }
          created.add(png);
          await json.create(exclusive: true);
          created.add(json);
          _checkFolder(folder);
          await _copyInto(sourcePng, png);
          await _copyInto(sidecar, json);
          verified =
              await _matches(png, pngLength, pngDigest) &&
              await _matches(json, jsonLength, jsonDigest);
          if (!verified) throw const FileSystemException('复制校验失败，原文件已保留');
        }
        // Never remove a source that changed while its copy was in flight.
        if (!await _matches(sourcePng, pngLength, pngDigest) ||
            !await _matches(sidecar, jsonLength, jsonDigest)) {
          throw const FileSystemException('迁移过程中原文件已改变，已保留两边文件');
        }
        _checkFolder(sidecar.parent);
        _checkFolder(folder);
        for (final file in [sourcePng, sidecar]) {
          if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
              FileSystemEntityType.file) {
            throw FileSystemException('原文件已改变，已保留迁移副本', file.path);
          }
        }
        sourcePng.deleteSync();
        sidecar.deleteSync();
        _removeEmptyFolder(sidecar.parent);
        if (p.basename(sidecar.parent.parent.path) == '图库') {
          _removeEmptyFolder(sidecar.parent.parent);
        }
        return true;
      } catch (_) {
        // A fully verified destination may now be the only complete pair if
        // source cleanup was interrupted; retain it for an idempotent retry.
        if (!verified && isPlainOutputDirectory(folder)) {
          for (final file in created) {
            try {
              if (FileSystemEntity.typeSync(file.path, followLinks: false) ==
                  FileSystemEntityType.file) {
                file.deleteSync();
              }
            } on FileSystemException {
              /* Keep failed cleanup for inspection. */
            }
          }
        }
        rethrow;
      }
    }
    throw const FileSystemException('目标存在过多同名作品，原文件已保留');
  }

  void _removeEmptyFolder(Directory directory) {
    if (!isPlainOutputDirectory(directory)) return;
    try {
      directory.deleteSync(); // Never recursive; foreign files keep it alive.
    } on FileSystemException {
      /* Missing, not empty, or not writable. */
    }
  }

  /// Only remove exact app-generated PNG/JSON pairs in managed folders. User
  /// exports, unknown files, and links are never traversed or removed.
  Future<Set<String>> deleteResults(
    List<ResultImage> results, {
    bool Function(String id)? canDelete,
  }) {
    return _queue(() async {
      final byStem = {for (final r in results) _identity(r): r};
      final days = {
        for (final r in results)
          desktopDayKey(DateTime.fromMillisecondsSinceEpoch(r.createdAt)),
      };
      final files = <String, List<(File, String)>>{};
      for (final outputRoot in [root, ...legacyRoots]) {
        await for (final entry in _sidecars(outputRoot)) {
          final name = p.basenameWithoutExtension(entry.path);
          // A collision suffix is allowed, but a prefix match is not ownership.
          final suffixAt = name.lastIndexOf('_');
          final result =
              byStem[name] ??
              (suffixAt > 0 &&
                      RegExp(r'^\d+$').hasMatch(name.substring(suffixAt + 1))
                  ? byStem[name.substring(0, suffixAt)]
                  : null);
          final numbered = _numberedStem.firstMatch(name);
          if (result == null &&
              (numbered == null || !days.contains(numbered[1]))) {
            continue;
          }
          try {
            final metadata = jsonDecode(await entry.readAsString());
            if (metadata is! Map) continue;
            final owner =
                result ?? byStem['${metadata['id']}_${metadata['createdAt']}'];
            if (owner == null) continue;
            if (result == null &&
                (metadata['managedBy'] != 'plana-gallery' ||
                    metadata['numberedName'] is! String ||
                    !_matchesStem(name, metadata['numberedName'] as String))) {
              continue;
            }
            if (metadata['id'] != owner.id ||
                metadata['createdAt'] != owner.createdAt ||
                (metadata['managedBy'] != null &&
                    metadata['managedBy'] != 'plana-gallery')) {
              continue;
            }
            (files[owner.id] ??= []).add((
              entry,
              metadata['format'] == 'webp' ? '.webp' : '.png',
            ));
          } catch (_) {
            // Other works from the same day can also have numbered files.
            if (result == null) continue;
            // Matching names with unreadable metadata cannot be safely owned.
            throw StateError('作品参数文件无法读取，已保留图片：${p.basename(entry.path)}');
          }
        }
      }
      final deleted = <String>{};
      for (final result in results) {
        if (canDelete?.call(result.id) == false) continue;
        var success = true;
        for (final (sidecar, extension)
            in files[result.id] ?? const <(File, String)>[]) {
          final png = File(p.setExtension(sidecar.path, extension));
          try {
            // Keep the final ownership guard and unlink in one event-loop turn.
            if (canDelete?.call(result.id) == false ||
                !isPlainOutputDirectory(sidecar.parent)) {
              success = false;
              break;
            }
            for (final file in [png, sidecar]) {
              final type = FileSystemEntity.typeSync(
                file.path,
                followLinks: false,
              );
              if (type == FileSystemEntityType.notFound) continue;
              if (type != FileSystemEntityType.file) {
                success = false;
                break;
              }
              file.deleteSync();
            }
            if (!success) break;
            try {
              sidecar.parent.deleteSync();
            } on FileSystemException {
              /* not empty */
            }
          } on FileSystemException {
            success = false;
            break;
          }
        }
        // Current originals have no sidecar. Imported external pictures also have
        // index entries, so only unlink our own date/name layout for this result.
        final original = publicOriginal?.call(result.id);
        if (success &&
            original != null &&
            canDelete?.call(result.id) != false) {
          final date = DateTime.fromMillisecondsSinceEpoch(result.createdAt);
          final day = desktopDayKey(date);
          final name = p.basenameWithoutExtension(original.path);
          final ownName =
              result.savedFromHistory != null || result.fromTemporaryGallery
              ? _numberedStem.firstMatch(name)?.group(1) == day
              : _matchesStem(name, _identity(result));
          final ownFolder = [root, ...legacyRoots].any(
            (dir) =>
                outputPathKey(p.join(dir.path, day)) ==
                outputPathKey(original.parent.path),
          );
          if (ownName &&
              ownFolder &&
              ['.png', '.webp'].contains(p.extension(original.path))) {
            try {
              _checkFolder(original.parent);
              final type = FileSystemEntity.typeSync(
                original.path,
                followLinks: false,
              );
              if (type == FileSystemEntityType.file) {
                original.deleteSync();
                _removeEmptyFolder(original.parent);
              } else if (type != FileSystemEntityType.notFound) {
                success = false;
              }
            } on FileSystemException {
              success = false;
            }
          }
        }
        if (success && canDelete?.call(result.id) != false) {
          deleted.add(result.id);
          // A generation save queued after deletion cannot recreate this file.
          _deleted.add(_identity(result));
        }
      }
      return deleted;
    });
  }
}
