import '../../l10n/l10n.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/google_drive.dart';
import '../../core/net/backend_client.dart';
import '../inspiration/codex/codex_favorites.dart';
import '../inspiration/tag_cloud_backup.dart';
import '../inspiration/tag_library.dart';
import '../inspiration/tag_models.dart';
import '../vibe_library/vibe_library.dart';
import '../vibe_library/naiv4vibe_codec.dart' show canonicalVibeExport;
import 'drive_backup_merge.dart';
import 'drive_crypto.dart';
import 'drive_vault.dart';
import 'local_backup.dart';

/// 进度:阶段名、件数、字节数(没有字节数的阶段传 0)。
typedef DriveProgress =
    void Function(
      String label,
      int done,
      int total,
      int bytesDone,
      int bytesTotal,
    );

/// 备份前的比对:要传哪些、多大、云端硬盘还剩多少。
class DriveBackupPlan {
  DriveBackupPlan._({
    required this.drive,
    required this.files,
    required this.shaOf,
    required this.previewsToSend,
    required this.vibes,
    required this.vibesToSend,
    required this.free,
    required this.tagCount,
    required this.scope,
    required this.previous,
    required this.versions,
    required this.localTags,
    required this.tagState,
    required this.vibeState,
  });

  final DriveFiles drive;

  /// 比对时云端硬盘里已有的文件。
  final List<DriveFile> files;

  /// 本机预览路径 → sha256。
  final Map<String, String> shaOf;

  /// 云端硬盘还没有的预览:sha → (路径, 大小)。
  final Map<String, ({String path, int size})> previewsToSend;

  final List<({VibeEntry entry, String key})> vibes;

  /// 云端硬盘还没有的 Vibe 版本键。
  final Set<String> vibesToSend;

  /// 剩余空间;null = 不限。
  final int? free;

  final int tagCount;
  final String scope;
  final Map<String, dynamic>? previous;
  final Map<String, String> versions;
  final Map<String, dynamic> localTags;
  final TagLibraryState tagState;
  final List<VibeEntry> vibeState;

  bool get hasTags =>
      tagCount > 0 ||
      previous?['inspiration'] != null ||
      (localTags['codex_favorites'] as List).isNotEmpty ||
      (localTags['custom']['defs'] as List).isNotEmpty ||
      (localTags['pools'] as Map).isNotEmpty;
  bool get hasVibes => vibeState.isNotEmpty || previous?['vibes'] != null;
  int get cloudTagCount => DriveBackup._entryCount(previous?['inspiration']);
  int get cloudVibeCount => _vibeList(previous).length;

  int get previewBytes => previewsToSend.values.fold(0, (a, p) => a + p.size);

  int get vibeBytes => [
    for (final v in vibes)
      if (vibesToSend.contains(v.key)) v.entry.sizeBytes,
  ].fold(0, (a, b) => a + b);
}

/// 最新那份备份里某一块的条数和备份时间。
typedef DriveSection = ({int count, DateTime at});

/// 云端硬盘里最新的那份备份。
class DriveSnapshot {
  DriveSnapshot._(
    this.drive,
    this.at,
    this.body,
    this.ids,
    this.scope,
    this.versions,
    this.fromCompatible,
  );
  final bool fromCompatible;
  final Map<String, String> versions;

  final String scope;

  final DriveFiles drive;
  final DateTime at;
  final Map<String, dynamic> body;

  /// 文件名 → id。
  final DriveAssetIndex ids;

  Map<String, dynamic>? get inspiration =>
      body['inspiration'] is Map<String, dynamic>
      ? body['inspiration'] as Map<String, dynamic>
      : null;

  /// [{key, id, name, bytes}]
  List<Map<String, dynamic>> get vibes => _vibeList(body);
}

List<Map<String, dynamic>> _vibeList(Map<String, dynamic>? body) => [
  for (final v in (body?['vibes'] as List?) ?? const [])
    if (v is Map<String, dynamic> && v['key'] is String) v,
];

Map<String, dynamic> _identifiedVibe(Map<String, dynamic> raw, String id) {
  final embedded = raw['id'];
  if (embedded != null && embedded != '' && embedded != id) {
    throw const FormatException('Drive Vibe ID mismatch');
  }
  return {...canonicalVibeExport(raw), 'id': id};
}

String _contentKey(Map<String, dynamic> raw) => driveDigest(raw);

Future<String> _sourceVibeKey(VibeRawSource source, String id) => Isolate.run(
  () => _contentKey(_identifiedVibe(readRawMergedSync(source), id)),
);

Future<Uint8List> _serializeVibe(VibeRawSource source, String id, String key) =>
    Isolate.run(() {
      final raw = _identifiedVibe(readRawMergedSync(source), id);
      if (_contentKey(raw) != key) {
        throw const FormatException('Vibe changed during backup');
      }
      return utf8.encode(jsonEncode(raw));
    });

Future<String> _downloadedVibeKey(Uint8List bytes, String id) => Isolate.run(
  () => _contentKey(
    _identifiedVibe(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>, id),
  ),
);

Future<({Uint8List bytes, String key})> _checkDownloadedVibe(
  Uint8List bytes,
  String id,
  String? expected,
) => Isolate.run(() {
  final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final identified = _identifiedVibe(raw, id);
  final fingerprint = _contentKey(identified);
  if (expected != null && expected != fingerprint) {
    throw const FormatException('Invalid Drive Vibe content');
  }
  return (
    bytes: raw['id'] == id ? bytes : utf8.encode(jsonEncode(identified)),
    key: fingerprint,
  );
});

// Stage incoming assets before publishing their manifest. A missing or corrupt
// phone download leaves the previous backup and the local ledger usable.
class _DriveDownloads {
  _DriveDownloads(this.root);
  final Directory root;
  final previews = <String, File>{};
  final vibes = <String, File>{};

  Future<void> preparePreviews(
    Set<String> names,
    DriveFiles drive,
    DriveAssetIndex ids,
  ) async {
    if (names.isEmpty) return;
    final hashes = await PreviewHashes.open();
    for (final name in names) {
      final sha = name.substring(2);
      if (previews.containsKey(sha)) continue;
      final known = hashes.pathOf(sha);
      if (known != null && await hashes.shaOf(known) == sha) {
        previews[sha] = File(known);
        continue;
      }
      final id = ids[name];
      if (id == null) throw FormatException(l10nNow.driveSyncInvalid);
      final data = await drive.download(id);
      if (sha256.convert(data).toString() != sha) {
        throw FormatException(l10nNow.driveSyncInvalid);
      }
      previews[sha] = await File('${root.path}/$name').writeAsBytes(data);
    }
  }

  Future<void> prepareVibes(
    Iterable<dynamic> rows,
    DriveFiles drive,
    DriveAssetIndex ids,
    Map<String, String> versions,
  ) async {
    for (final row in rows) {
      final key = row['key'] as String, id = row['id'] as String;
      if (vibes.containsKey(key)) continue;
      final fileId = ids['v_$key'];
      if (fileId == null) throw FormatException(l10nNow.driveSyncInvalid);
      final data = await _checkDownloadedVibe(
        await drive.download(fileId),
        id,
        drive is EncryptedDriveFiles ? key : versions[key],
      );
      versions[key] = data.key;
      vibes[key] = await File(
        '${root.path}/v_${driveDigest(key)}',
      ).writeAsBytes(data.bytes);
    }
  }
}

String _vibeStamp(Object? value, Map<String, String> versions) {
  final row = value as Map;
  return driveDigest([versions[row['key']] ?? row['key'], row['name']]);
}

final driveBackupProvider = Provider<DriveBackup>(
  (ref) => DriveBackup(ref, vaults: ref.watch(driveVaultSettingsProvider)),
);

/// Google 云端硬盘备份,存在本 App 的隐藏数据区(平铺):
/// ```
/// p_<sha256>           预览原图,传过就不再传
/// v_<版本键>            一条 Vibe(.naiv4vibe 内容,兼容旧版本键)
/// backup_<毫秒>.json    清单:{identifier, version, createdAt, inspiration?, vibes?}
/// ```
/// 清单里的灵感库与本地备份包的 `inspiration.json` 同形,预览写成 sha 引用。
/// 先传缺的文件、最后写清单:中途断了,旧清单引用的文件都还在。清单留最近 [_keep] 份,
/// 过期清单独有的文件在新清单写入后清理。
class DriveBackup {
  /// [client] 仅供测试替换云端硬盘接口。
  DriveBackup(this.ref, {this._client, String? syncScope, this.vaults})
    : _testScope = syncScope;

  final Ref ref;
  final DriveVaultSettings? vaults;
  final DriveClient Function(bool interactive)? _client;
  final String? _testScope;
  String get accountScope =>
      _testScope ??
      ref.read(googleDriveAuthProvider.notifier).backupScope ??
      (throw const DriveException('请连接 Google 账号'));
  String? get vaultId => vaults?.selected(accountScope);
  String get _scope {
    final account = accountScope, id = vaults?.selected(account);
    return id == null ? account : jsonEncode([account, 'vault-v1', id]);
  }

  void _checkScope(String expected, {bool fromCompatible = false}) {
    if (expected != (fromCompatible ? accountScope : _scope)) {
      throw DriveException(l10nNow.driveSyncChanged);
    }
  }

  static final _busyScopes = <String>{};

  static const _keep = 3;
  static const _manifestPrefix = 'backup_';

  /// [interactive] = 第一次取令牌时允许弹授权(用户刚点过按钮)。
  DriveClient _raw({bool interactive = false}) =>
      _client?.call(interactive) ??
      DriveClient(
        ref.read(googleDriveAuthProvider.notifier),
        interactive: interactive,
      );
  DriveVaultRepository vaultRepository() =>
      DriveVaultRepository(_raw(interactive: true));

  Future<DriveFiles> _open({bool interactive = false}) async {
    final scope = accountScope, id = await vaults?.active(scope);
    if (scope != accountScope || vaultId != id) throw VaultProblem.changed;
    final raw = _raw(interactive: interactive);
    if (id == null) return raw;
    try {
      final key = await vaults!.keyFor(scope, id);
      final repo = DriveVaultRepository(raw);
      final file =
          repo.choose(await repo.headers(), id) ?? (throw VaultProblem.missing);
      await (await repo.read(file)).verify(key);
      if (scope != accountScope || vaultId != id) throw VaultProblem.changed;
      return EncryptedDriveFiles(raw, key);
    } catch (e) {
      raw.close();
      throw DriveException(vaultErrorText(e));
    }
  }

  static int? _manifestAt(String name) =>
      name.startsWith(_manifestPrefix) && name.endsWith('.json')
      ? int.tryParse(
          name.substring(_manifestPrefix.length, name.length - '.json'.length),
        )
      : null;

  /// 清单,新的在前。
  static List<(DriveFile, int)> _manifests(List<DriveFile> files) =>
      [
        for (final f in files)
          if (_manifestAt(f.name) case final int at) (f, at),
      ]..sort(
        (a, b) =>
            a.$2 == b.$2 ? b.$1.id.compareTo(a.$1.id) : b.$2.compareTo(a.$2),
      );

  static Future<Map<String, dynamic>> _readManifest(
    DriveFiles drive,
    String id,
  ) async {
    final j = jsonDecode(utf8.decode(await drive.download(id)));
    if (j is! Map<String, dynamic> ||
        j['identifier'] != kLocalBackupIdentifier ||
        j['version'] != kLocalBackupVersion ||
        (j['inspiration'] != null &&
            j['inspiration'] is! Map<String, dynamic>) ||
        (j['vibes'] != null &&
            (j['vibes'] is! List ||
                (j['vibes'] as List).any(
                  (v) => v is! Map || v['id'] is! String || v['key'] is! String,
                )))) {
      throw FormatException(l10nNow.driveSyncInvalid);
    }
    return j;
  }

  /// 最新那份备份里灵感库、Vibe 各自的条数和备份时间;没备份过的块为 null。
  Future<({DriveSection? tags, DriveSection? vibes})> status() async {
    final drive = await _open();
    try {
      final ms = _manifests(await drive.list(nameContains: _manifestPrefix));
      if (ms.isEmpty) return (tags: null, vibes: null);
      final (f, at) = ms.first;
      // 清单上没附条数的(早先的版本):下载清单现算
      final p = f.props.isNotEmpty
          ? f.props
          : _sections(await _readManifest(drive, f.id), at);
      DriveSection? section(String k) {
        final n = int.tryParse(p[k] ?? '');
        final t = int.tryParse(p['${k}At'] ?? '');
        return n == null || t == null
            ? null
            : (count: n, at: DateTime.fromMillisecondsSinceEpoch(t));
      }

      return (tags: section('tags'), vibes: section('vibes'));
    } finally {
      drive.close();
    }
  }

  /// 清单里两块各自的条数与备份时间(毫秒),附在清单文件上;[at] 是清单本身的时间。
  static Map<String, String> _sections(Map<String, dynamic> body, int at) => {
    if (body['inspiration'] != null) ...{
      'tags': '${_entryCount(body['inspiration'])}',
      'tagsAt': '${body['inspirationAt'] ?? at}',
    },
    if (body['vibes'] case final List v) ...{
      'vibes': '${v.length}',
      'vibesAt': '${body['vibesAt'] ?? at}',
    },
  };

  Map<String, dynamic> _localTags(Map<String, String> hashes) {
    final lib = ref.read(tagLibraryProvider.notifier);
    final refs = {for (final e in hashes.entries) e.key: previewRef(e.value)};
    return {
      'categories': lib.encodeBackup(refs: refs),
      'custom': lib.encodeCustom(refs: refs),
      'pools': lib.encodePools(),
      'codex_favorites': ref
          .read(codexFavoritesProvider.notifier)
          .encodeBackup(),
    };
  }

  static Map<String, dynamic> _vibesById(Map<String, dynamic>? body) {
    final result = <String, dynamic>{};
    final keys = <String>{};
    for (final row in _vibeList(body)) {
      final id = row['id'];
      if (id is! String ||
          id.isEmpty ||
          result.containsKey(id) ||
          !keys.add(row['key'] as String)) {
        throw FormatException(l10nNow.driveSyncInvalid);
      }
      result[id] = row;
    }
    return result;
  }

  static Map<String, String> _contentVersions(List<DriveFile> files) => {
    for (final file in files)
      if (file.props['contentSha256'] case final key?
          when file.name == 'v_$key')
        key: key,
  };

  static Future<void> _identifyLegacyVibes(
    DriveFiles drive,
    DriveAssetIndex ids,
    Map<String, dynamic>? previous,
    Set<String> localIds,
    Map<String, String> versions,
  ) async {
    for (final row in _vibeList(previous)) {
      final key = row['key'] as String, id = row['id'] as String;
      if (drive is EncryptedDriveFiles) {
        drive.key.assetName('v_$key');
        versions[key] = key;
        continue;
      }
      if (versions.containsKey(key) || !localIds.contains(id)) continue;
      final fileId = ids['v_$key'];
      if (fileId == null) throw FormatException(l10nNow.driveSyncInvalid);
      final bytes = await drive.download(fileId);
      versions[key] = await _downloadedVibeKey(bytes, id);
    }
  }

  Future<DriveBackupPlan> plan({
    void Function(String label, int done, int total)? onProgress,
  }) async {
    await ref.read(tagLibraryProvider.future);
    await ref.read(codexFavoritesProvider.future);
    await ref.read(vibeLibraryProvider.future);
    final drive = await _open(interactive: true);
    final scope = _scope;
    try {
      onProgress?.call('读取云端硬盘', 0, 0);
      final files = await drive.list();
      final free = await drive.free();
      _checkScope(scope);
      final ledger = await DriveLedger.open(scope);
      final ids = DriveAssetIndex(drive, files);
      final head = _manifests(files).firstOrNull;
      final previous = head == null
          ? null
          : await _readManifest(drive, head.$1.id);
      final state = ref.read(tagLibraryProvider).requireValue;
      final vibeList = ref.read(vibeLibraryProvider).requireValue;
      final paths = ref
          .read(tagLibraryProvider.notifier)
          .localPreviewFiles()
          .toList();
      final hashes = await PreviewHashes.open();
      await hashes.prime(
        paths,
        onProgress: (d, t) => onProgress?.call('整理预览', d, t),
      );
      final shaOf = <String, String>{};
      final toSend = <String, ({String path, int size})>{};
      for (final path in paths) {
        final sha = await hashes.shaOf(path);
        if (sha == null) continue;
        shaOf[path] = sha;
        if (!ids.containsKey('p_$sha') && !toSend.containsKey(sha)) {
          toSend[sha] = (path: path, size: await File(path).length());
        }
      }
      await hashes.save();
      final tags = _localTags(shaOf);
      final lib = ref.read(vibeLibraryProvider.notifier);
      final vibes = <({VibeEntry entry, String key})>[];
      for (final (i, entry) in vibeList.indexed) {
        onProgress?.call(
          '比对',
          paths.length + i + 1,
          paths.length + vibeList.length,
        );
        try {
          final source = await lib.rawSourceOf(entry);
          vibes.add((
            entry: entry,
            key: await _sourceVibeKey(source, entry.id),
          ));
        } on FileSystemException {
          // Allow the inspiration section to proceed. A selected Vibe section
          // with an unreadable entry is rejected before publishing.
        } on FormatException {
          continue;
        }
      }
      final versions = {...ledger.versions, ..._contentVersions(files)};
      try {
        await _identifyLegacyVibes(drive, ids, previous, {
          for (final e in vibes) e.entry.id,
        }, versions);
      } on FormatException {
        // A selected Vibe backup verifies the cloud files again.
      } on DriveException {
        // The size estimate can conservatively include unverified legacy blobs.
      }
      final available = {
        for (final k in versions.keys)
          if (ids.containsKey('v_$k')) versions[k],
      };
      return DriveBackupPlan._(
        drive: drive,
        files: files,
        shaOf: shaOf,
        previewsToSend: toSend,
        vibes: vibes,
        vibesToSend: {
          for (final v in vibes)
            if (!ids.containsKey('v_${v.key}') && !available.contains(v.key))
              v.key,
        },
        free: free,
        tagCount: state.entries.length,
        scope: scope,
        previous: previous,
        versions: versions,
        localTags: tags,
        tagState: state,
        vibeState: vibeList,
      );
    } catch (_) {
      drive.close();
      rethrow;
    }
  }

  void _checkTagState(DriveBackupPlan plan) {
    if (!identical(ref.read(tagLibraryProvider).requireValue, plan.tagState) ||
        driveDigest(ref.read(codexFavoritesProvider.notifier).encodeBackup()) !=
            driveDigest(plan.localTags['codex_favorites'])) {
      throw DriveException(l10nNow.driveSyncChanged);
    }
  }

  void _checkVibeState(DriveBackupPlan plan) {
    if (plan.vibes.length != plan.vibeState.length) {
      throw FormatException(l10nNow.driveSyncInvalid);
    }
    if (!identical(
      ref.read(vibeLibraryProvider).requireValue,
      plan.vibeState,
    )) {
      throw DriveException(l10nNow.driveSyncChanged);
    }
  }

  Future<int> _sendPreviews(
    DriveBackupPlan plan,
    DriveAssetIndex ids,
    Set<String> needed,
    DriveProgress? progress,
  ) async {
    final paths = {for (final e in plan.shaOf.entries) 'p_${e.value}': e.key};
    final todo = needed.where((name) => !ids.containsKey(name)).toList();
    final total = todo.length;
    var done = 0, bytes = 0;
    final inFlight = <String, int>{};
    void report() => progress?.call(
      '上传预览',
      done,
      total,
      bytes + inFlight.values.fold(0, (a, b) => a + b),
      plan.previewBytes,
    );
    Future<void> worker() async {
      while (todo.isNotEmpty) {
        final name = todo.removeLast();
        final path = paths[name];
        if (path == null) {
          // An older backup may reference a Plana-hosted preview without
          // including a Drive blob. Fetch and verify it before publishing.
          final sha = name.substring(2);
          final data = await ref
              .read(backendClientProvider)
              .fetchTagPreview(sha);
          if (sha256.convert(data).toString() != sha) {
            throw FormatException(l10nNow.driveSyncInvalid);
          }
          _checkScope(plan.scope);
          ids[name] = await plan.drive.createBytes(name, data);
          bytes += data.length;
          done++;
          report();
          continue;
        }
        final file = File(path);
        if (plan.drive is! EncryptedDriveFiles &&
            'p_${await sha256.bind(file.openRead()).first}' != name) {
          throw DriveException(l10nNow.driveSyncChanged);
        }
        _checkScope(plan.scope);
        ids[name] = await plan.drive.createFile(
          name,
          file,
          onSent: (n) {
            inFlight[name] = n;
            report();
          },
        );
        bytes += inFlight.remove(name) ?? 0;
        done++;
        report();
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    return done;
  }

  Future<int> _sendVibes(
    DriveBackupPlan plan,
    DriveAssetIndex ids,
    DriveRows result,
    DriveProgress? progress,
  ) async {
    final local = {for (final v in plan.vibes) v.key: v.entry};
    final todo = {
      for (final row in result.values)
        if (!ids.containsKey('v_${row['key']}')) row['key'] as String,
    };
    var done = 0, bytes = 0;
    for (final key in todo) {
      final entry = local[key];
      if (entry == null) throw FormatException(l10nNow.driveSyncInvalid);
      final source = await ref
          .read(vibeLibraryProvider.notifier)
          .rawSourceOf(entry);
      final data = await _serializeVibe(source, entry.id, key);
      _checkScope(plan.scope);
      ids['v_$key'] = await plan.drive.createBytes(
        'v_$key',
        data,
        mime: 'application/json',
        props: {'contentSha256': key},
        onSent: (n) => progress?.call(
          '上传 Vibe',
          done,
          todo.length,
          bytes + n,
          plan.vibeBytes,
        ),
      );
      bytes += data.length;
      progress?.call('上传 Vibe', ++done, todo.length, bytes, plan.vibeBytes);
    }
    return done;
  }

  Future<
    ({
      int entries,
      int previews,
      int previewsFailed,
      int vibes,
      int vibesFailed,
      int receivedEntries,
      int receivedVibes,
    })
  >
  backup(
    DriveBackupPlan plan, {
    required bool inspiration,
    required bool vibes,
    bool overwrite = false,
    DriveProgress? onProgress,
  }) async {
    final drive = plan.drive;
    try {
      return await _withLedger(plan.scope, (ledger, downloads) async {
        final versions = {...ledger.versions, ...plan.versions};
        final localTags = DriveInspiration.rows(plan.localTags);
        final localVibes = {
          for (final v in plan.vibes)
            v.entry.id: <String, dynamic>{
              'key': v.key,
              'id': v.entry.id,
              'name': v.entry.name,
              'bytes': v.entry.sizeBytes,
            },
        };
        String vibeStamp(Object? value) => _vibeStamp(value, versions);

        var sentPreviews = 0, sentVibes = 0;
        String? competing;
        for (var attempt = 0; attempt < 3; attempt++) {
          if (inspiration) _checkTagState(plan);
          if (vibes) _checkVibeState(plan);
          final files = await drive.list();
          versions.addAll(_contentVersions(files));
          final ids = DriveAssetIndex(drive, files);
          final manifests = _manifests(files), head = manifests.firstOrNull;
          if (overwrite &&
              head?.$1.id != _manifests(plan.files).firstOrNull?.$1.id) {
            throw DriveException(l10nNow.driveSyncChanged);
          }
          final baseId = competing ?? head?.$1.id;
          final previous = baseId == null
              ? null
              : await _readManifest(drive, baseId);
          if (vibes) {
            await _identifyLegacyVibes(
              drive,
              ids,
              previous,
              localVibes.keys.toSet(),
              versions,
            );
          }
          final remoteTags = previous?['inspiration'] as Map<String, dynamic>?;
          final tags = DriveMerge(
            localTags,
            overwrite || !inspiration ? {} : DriveInspiration.rows(remoteTags),
            overwrite || remoteTags == null
                ? DriveBaseline()
                : ledger.baseline('tags'),
          );
          final remoteVibes = vibes
              ? _vibesById(previous)
              : <String, dynamic>{};
          final mergedVibes = DriveMerge(
            localVibes,
            overwrite ? {} : remoteVibes,
            overwrite || previous?['vibes'] == null
                ? DriveBaseline()
                : ledger.baseline('vibes'),
            fingerprint: vibeStamp,
          );
          final section = inspiration
              ? DriveInspiration.section(
                  tags.rows,
                  local: plan.localTags,
                  remote: remoteTags,
                )
              : remoteTags;
          if (inspiration) {
            if (plan.shaOf.length !=
                ref
                    .read(tagLibraryProvider.notifier)
                    .localPreviewFiles()
                    .length) {
              throw FormatException(l10nNow.driveSyncInvalid);
            }
            final needed = _entryPreviewNames(tags.rows);
            sentPreviews += await _sendPreviews(plan, ids, needed, onProgress);
          }
          if (vibes) {
            final aliases = {
              for (final e in versions.entries)
                if (ids.containsKey('v_${e.key}')) e.value: e.key,
            };
            for (final id in mergedVibes.rows.keys.toList()) {
              final row = mergedVibes.rows[id] as Map<String, dynamic>;
              if (aliases[row['key']] case final oldKey?
                  when !ids.containsKey('v_${row['key']}')) {
                mergedVibes.rows[id] = {...row, 'key': oldKey};
              }
            }
            sentVibes += await _sendVibes(
              plan,
              ids,
              mergedVibes.rows,
              onProgress,
            );
          }
          if (inspiration && tags.incoming.isNotEmpty) {
            final needed = _entryPreviewNames(tags.incoming);
            await downloads.preparePreviews(needed, drive, ids);
          }
          if (vibes) {
            await downloads.prepareVibes(
              mergedVibes.incoming.values,
              drive,
              ids,
              versions,
            );
          }
          final before = _manifests(
            await drive.list(nameContains: _manifestPrefix),
          );
          _checkScope(plan.scope);
          if (before.firstOrNull?.$1.id != head?.$1.id) {
            competing = null;
            continue;
          }
          if (inspiration) _checkTagState(plan);
          if (vibes) _checkVibeState(plan);
          final now = DateTime.now().millisecondsSinceEpoch;
          final ms = head == null || now > head.$2 ? now : head.$2 + 1;
          final body = <String, dynamic>{
            ...?previous,
            'identifier': kLocalBackupIdentifier,
            'version': kLocalBackupVersion,
            'createdAt': DateTime.fromMillisecondsSinceEpoch(
              ms,
            ).toIso8601String(),
            'inspirationAt': inspiration
                ? ms
                : previous?['inspirationAt'] ?? head?.$2,
            'vibesAt': vibes ? ms : previous?['vibesAt'] ?? head?.$2,
            'inspiration': section,
            'vibes': vibes
                ? mergedVibes.rows.values.toList()
                : previous?['vibes'],
          };
          onProgress?.call('写入清单', 0, 0, 0, 0);
          final written = await drive.createBytes(
            '$_manifestPrefix$ms.json',
            utf8.encode(jsonEncode(body)),
            mime: 'application/json',
            props: _sections(body, ms),
          );
          final after = _manifests(
            await drive.list(nameContains: _manifestPrefix),
          );
          _checkScope(plan.scope);
          final knownIds = {written, for (final m in before) m.$1.id};
          final other = after
              .where((m) => !knownIds.contains(m.$1.id))
              .firstOrNull;
          if (other != null || after.firstOrNull?.$1.id != written) {
            competing = other?.$1.id ?? after.firstOrNull?.$1.id;
            continue;
          }

          if (inspiration) {
            _checkTagState(plan);
            final localStamps = driveStamps(localTags);
            if (tags.incoming.isNotEmpty) {
              final incoming = DriveInspiration.section(tags.incoming);
              final layout = incoming['custom'] as Map<String, dynamic>;
              for (final kind in ['order', 'hidden']) {
                if (tags.incoming.keys.any(
                  (k) => (jsonDecode(k) as List).first == kind,
                )) {
                  layout[kind] = section!['custom'][kind];
                } else {
                  layout.remove(kind);
                }
              }
              final source = ref.read(localBackupProvider);
              await source.mergeInspiration(
                incoming,
                strictSource: true,
                beforeCommit: () {
                  _checkScope(plan.scope);
                  _checkTagState(plan);
                },
                source: (sha) => downloads.previews[sha]!.readAsBytes(),
                label: l10nNow.desktopRestorePreviews,
                onProgress: (label, d, t) =>
                    onProgress?.call(label, d, t, 0, 0),
              );
              final actual = await _currentTags(plan.shaOf);
              for (final key in tags.incoming.keys) {
                if (actual.containsKey(key)) {
                  localStamps[key] = driveDigest(actual[key]);
                }
              }
            }
            ledger.data['tags'] = DriveBaseline(
              localStamps,
              driveStamps(tags.rows),
              tags.deleted,
            ).toJson();
          }
          if (vibes) {
            _checkVibeState(plan);
            final localStamps = driveStamps(localVibes, vibeStamp);
            final incoming = mergedVibes.incoming.values.toList();
            if (incoming.isNotEmpty) {
              final actual = await _importVibes(
                incoming,
                downloads,
                versions,
                expected: plan.vibeState,
                onProgress: (label, d, t) =>
                    onProgress?.call(label, d, t, 0, 0),
              );
              final present = {
                for (final e in ref.read(vibeLibraryProvider).requireValue)
                  e.id,
              };
              localStamps.removeWhere((id, _) => !present.contains(id));
              localStamps.addAll(actual);
            }
            ledger.data['vibes'] = DriveBaseline(
              localStamps,
              driveStamps(mergedVibes.rows, vibeStamp),
              mergedVibes.deleted,
            ).toJson();
          }
          ledger.data['versions'] = versions;
          await ledger.save();
          await _prune(drive, files, after);
          return (
            entries: _entryCount(section),
            previews: sentPreviews,
            previewsFailed: 0,
            vibes: sentVibes,
            vibesFailed: 0,
            receivedEntries: inspiration
                ? _entryCount(DriveInspiration.section(tags.incoming))
                : 0,
            receivedVibes: vibes ? mergedVibes.incoming.length : 0,
          );
        }
        throw DriveException(l10nNow.driveSyncChanged);
      });
    } finally {
      drive.close();
    }
  }

  Future<DriveStamps> _importVibes(
    List<dynamic> rows,
    _DriveDownloads downloads,
    Map<String, String> versions, {
    List<VibeEntry>? expected,
    void Function(String, int, int)? onProgress,
  }) async {
    final before = {for (final e in expected ?? const <VibeEntry>[]) e.id: e};
    final n = await ref
        .read(localBackupProvider)
        .importVibeBlobs(
          rows.length,
          (i) => downloads.vibes[rows[i]['key']]!.readAsBytes(),
          beforeWrite: expected == null
              ? null
              : (start, end) {
                  final current = {
                    for (final e in ref.read(vibeLibraryProvider).requireValue)
                      e.id: e,
                  };
                  for (var i = start; i < end; i++) {
                    final id = rows[i]['id'];
                    if (!identical(before[id], current[id])) {
                      throw DriveException(l10nNow.driveSyncChanged);
                    }
                  }
                },
          label: l10nNow.desktopRestoreVibes,
          onProgress: onProgress,
        );
    if (n != rows.length) throw FormatException(l10nNow.driveSyncInvalid);
    final present = {
      for (final e in ref.read(vibeLibraryProvider).requireValue) e.id,
    };
    // Record only the bytes that we imported. A later edit or extra locally
    // cached encoding is a new local revision at the next backup.
    return {
      for (final row in rows)
        if (present.contains(row['id']))
          row['id'] as String: _vibeStamp(row, versions),
    };
  }

  Future<T> _withLedger<T>(
    String scope,
    Future<T> Function(DriveLedger, _DriveDownloads) action, {
    bool fromCompatible = false,
  }) async {
    _checkScope(scope, fromCompatible: fromCompatible);
    if (!_busyScopes.add(scope)) {
      throw DriveException(l10nNow.driveSyncChanged);
    }
    RandomAccessFile? lock;
    Directory? temp;
    try {
      final file = await DriveLedger.fileFor(scope);
      await file.parent.create(recursive: true);
      lock = await File('${file.path}.lock').open(mode: FileMode.append);
      await lock.lock();
      final ledger = await DriveLedger.open(scope);
      temp = await Directory.systemTemp.createTemp('plana_drive_import_');
      return await action(ledger, _DriveDownloads(temp));
    } finally {
      try {
        await lock?.close();
      } finally {
        _busyScopes.remove(scope);
        if (temp != null) {
          try {
            await temp.delete(recursive: true);
          } on FileSystemException {
            /* The OS can clear its temp directory. */
          }
        }
      }
    }
  }

  Future<Map<String, dynamic>> _currentTags([
    Map<String, String> known = const {},
  ]) async {
    final hashes = await PreviewHashes.open();
    final refs = Map.of(known);
    for (final path
        in ref.read(tagLibraryProvider.notifier).localPreviewFiles()) {
      if (refs.containsKey(path)) continue;
      if (await hashes.shaOf(path) case final String sha) refs[path] = sha;
    }
    await hashes.save();
    return DriveInspiration.rows(_localTags(refs));
  }

  // Only reclaim blobs referenced by expired snapshots. Unreferenced uploads
  // may belong to a phone still preparing its next manifest.
  Future<void> _prune(
    DriveFiles drive,
    List<DriveFile> files,
    List<(DriveFile, int)> manifests,
  ) async {
    if (manifests.length <= _keep) return;
    try {
      final kept = <String>{}, expired = <String>{};
      final old = manifests.skip(_keep).toList();
      for (final (index, m) in manifests.indexed) {
        final body = await _readManifest(drive, m.$1.id);
        final names = index < _keep ? kept : expired;
        _collectRefs(body['inspiration'], names);
        names.addAll(_vibeList(body).map((v) => 'v_${v['key']}'));
      }
      if (_manifests(
            await drive.list(nameContains: _manifestPrefix),
          ).firstOrNull?.$1.id !=
          manifests.first.$1.id) {
        return;
      }
      for (final m in old) {
        await drive.delete(m.$1.id);
      }
      final index = DriveAssetIndex(drive, files);
      final unused = expired.difference(kept).map(index.wireName).toSet();
      for (final f in files.where((f) => unused.contains(f.name))) {
        await drive.delete(f.id);
      }
    } catch (_) {
      // Cleanup can be retried after the next successful backup.
    }
  }

  static Set<String> _entryPreviewNames(DriveRows rows) {
    final names = <String>{};
    for (final node in rows.values) {
      if (node is! Map) continue;
      if (node['row'] case final Map entry) {
        _collectRefs(entry['preview'], names);
        _collectRefs(entry['previews'], names);
      }
    }
    return names;
  }

  static void _collectRefs(Object? node, Set<String> out) {
    switch (node) {
      case String s:
        if (previewRefSha(s) case final String sha) out.add('p_$sha');
      case Map m:
        for (final v in m.values) {
          _collectRefs(v, out);
        }
      case List l:
        for (final v in l) {
          _collectRefs(v, out);
        }
    }
  }

  /// 灵感库块里的条数(内置分类 + 自定义分类)。
  static int _entryCount(Object? inspiration) {
    if (inspiration is! Map) return 0;
    var n = 0;
    for (final v in [
      ...?(inspiration['categories'] as Map?)?.values,
      ...?((inspiration['custom'] as Map?)?['items'] as Map?)?.values,
    ]) {
      if (v is List) n += v.length;
    }
    return n;
  }

  static int entryCount(DriveSnapshot s) => _entryCount(s.inspiration);

  /// 最新那份备份;一份都没有返回 null。
  Future<DriveSnapshot?> snapshot({bool fromCompatible = false}) async {
    final drive = fromCompatible
        ? _raw(interactive: true)
        : await _open(interactive: true);
    final scope = fromCompatible ? accountScope : _scope;
    try {
      final files = await drive.list();
      final ms = _manifests(files);
      if (ms.isEmpty) {
        drive.close();
        return null;
      }
      final body = await _readManifest(drive, ms.first.$1.id);
      _checkScope(scope, fromCompatible: fromCompatible);
      return DriveSnapshot._(
        drive,
        DateTime.fromMillisecondsSinceEpoch(ms.first.$2),
        body,
        DriveAssetIndex(drive, files),
        scope,
        _contentVersions(files),
        fromCompatible,
      );
    } catch (_) {
      drive.close();
      rethrow;
    }
  }

  /// 恢复:灵感库按 id 合并、预览本机有的直接用;Vibe 同 id 覆盖。
  /// → (灵感库每类新增 / 覆盖, Vibe 条数)
  Future<({Map<TagCategory, ({int added, int updated})>? stat, int vibes})>
  restore(
    DriveSnapshot snap, {
    required bool inspiration,
    required bool vibes,
    void Function(String label, int done, int total)? onProgress,
  }) async {
    final drive = snap.drive;
    final local = ref.read(localBackupProvider);
    void checkScope() =>
        _checkScope(snap.scope, fromCompatible: snap.fromCompatible);
    try {
      return await _withLedger(snap.scope, (ledger, downloads) async {
        final tags = snap.inspiration;
        final versions = {...ledger.versions, ...snap.versions};
        final rows = vibes ? _vibesById(snap.body) : <String, dynamic>{};
        if (vibes) {
          await downloads.prepareVibes(rows.values, drive, snap.ids, versions);
        }
        Map<TagCategory, ({int added, int updated})>? stat;
        if (inspiration && tags != null) {
          final remote = DriveInspiration.rows(tags);
          final encrypted = drive is EncryptedDriveFiles;
          if (encrypted) {
            await downloads.preparePreviews(
              _entryPreviewNames(remote),
              drive,
              snap.ids,
            );
          }
          stat = (await local.mergeInspiration(
            tags,
            strictSource: encrypted,
            beforeCommit: checkScope,
            source: (sha) async => encrypted
                ? downloads.previews[sha]?.readAsBytes()
                : snap.ids['p_$sha'] == null
                ? null
                : drive.download(snap.ids['p_$sha']!),
            label: l10nNow.desktopRestorePreviews,
            onProgress: onProgress,
          )).stat;
          final actual = await _currentTags();
          ledger.afterRestore('tags', driveStamps(remote), {
            for (final key in remote.keys)
              if (actual.containsKey(key)) key: driveDigest(actual[key]),
          });
        }
        if (vibes && snap.body['vibes'] != null) {
          checkScope();
          final actual = await _importVibes(
            rows.values.toList(),
            downloads,
            versions,
            onProgress: onProgress,
          );
          ledger.afterRestore(
            'vibes',
            driveStamps(rows, (v) => _vibeStamp(v, versions)),
            actual,
          );
        }
        ledger.data['versions'] = versions;
        await ledger.save();
        return (stat: stat, vibes: rows.length);
      }, fromCompatible: snap.fromCompatible);
    } finally {
      drive.close();
    }
  }
}
