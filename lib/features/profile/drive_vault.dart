import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/auth/secure_storage.dart';
import '../../core/net/google_drive.dart';
import '../../core/store/app_stores.dart';
import '../../core/store/prefs_store.dart';
import '../../l10n/l10n.dart';
import 'drive_crypto.dart';

String vaultErrorText(Object error) => switch (error) {
  VaultProblem.unlockFailed => l10nNow.vaultUnlockFailed,
  VaultProblem.locked => l10nNow.vaultLockedHint,
  VaultProblem.missing => l10nNow.vaultMissing,
  VaultProblem.ambiguous => l10nNow.vaultAmbiguous,
  VaultProblem.wrongVault => l10nNow.vaultWrong,
  VaultProblem.changed ||
  DriveException(status: 412) => l10nNow.driveSyncChanged,
  DriveException(:final message) => message,
  _ => l10nNow.vaultInvalid,
};

final driveVaultSettingsProvider = Provider(
  (ref) => DriveVaultSettings(
    ref.watch(prefsStoreProvider),
    ref.watch(secureStorageProvider),
  ),
);

class DriveVaultSettings {
  DriveVaultSettings(this.prefs, this.secure);
  final PrefsStore prefs;
  final FlutterSecureStorage secure;
  String _slot(String scope) =>
      'drive_vault_${sha256.convert(utf8.encode(scope))}';
  String? selected(String scope) => prefs.get(_slot(scope));

  /// A lost preferences file must not turn an opted-in device into a plaintext
  /// uploader. The OS store remembers the choice independently of the key.
  Future<String?> active(String scope) async {
    final slot = _slot(scope), selectedId = selected(scope);
    if (selectedId != null) return selectedId;
    final remembered = await secure.read(key: '${slot}_active');
    if (remembered != null) {
      await prefs.write(key: slot, value: remembered);
      await prefs.idle;
    }
    return remembered;
  }

  Future<void> enable(String scope, DriveVaultKey key) async {
    final slot = _slot(scope);
    await secure.write(key: '${slot}_${key.id}', value: key.secureValue);
    await secure.write(key: '${slot}_active', value: key.id);
    await prefs.write(key: slot, value: key.id);
    await prefs.idle;
  }

  Future<void> disable(String scope) async {
    final slot = _slot(scope), id = await active(scope);
    if (id == null) return;
    await secure.delete(key: '${slot}_$id');
    await secure.delete(key: '${slot}_active');
    await prefs.delete(key: slot);
    await prefs.idle;
  }

  Future<DriveVaultKey> keyFor(String scope, String id) async {
    final raw = await secure.read(key: '${_slot(scope)}_$id');
    if (raw == null) throw VaultProblem.locked;
    try {
      final key = await DriveVaultKey.fromSecureValue(raw);
      if (key.id == id) return key;
    } on VaultProblem {
      // A damaged OS cache can be repopulated from the user's passphrase.
    }
    throw VaultProblem.locked;
  }
}

/// Key envelope operations always address an exact Drive file ID. Distinct vaults
/// created simultaneously can be disambiguated with their offline recovery files.
class DriveVaultRepository {
  DriveVaultRepository(this.drive);
  final DriveClient drive;
  static const headerName = 'evault.json';
  static final _objectName = RegExp(
    r'^(?:eb_[0-9a-f]{32}_[0-9]{1,15}_[0-9a-f]{24}\.bin|e[pv]_[0-9a-f]{32}_[0-9a-f]{64})$',
  );

  Future<DriveFile?> discover(String? selected) async {
    final file = choose(await headers(), selected);
    if (file != null) return file;
    if (selected != null) throw VaultProblem.missing;
    // Compatible backups can contain thousands of previews. Probe only the
    // encrypted namespaces, including interrupted uploads without a manifest.
    for (final prefix in ['eb_', 'ep_', 'ev_']) {
      final files = await drive.list(nameContains: prefix);
      if (files.any((f) => _objectName.hasMatch(f.name))) {
        throw VaultProblem.missing;
      }
    }
    return null;
  }

  Future<List<DriveFile>> headers() async => (await drive.list(
    nameContains: headerName,
  )).where((f) => f.name == headerName).toList();
  DriveFile? choose(List<DriveFile> files, [String? id]) {
    final matches = id == null
        ? files
        : files.where((f) => f.props['vaultId'] == id).toList();
    if (matches.length > 1) throw VaultProblem.ambiguous;
    return matches.firstOrNull;
  }

  Future<Uint8List> _bytes(DriveFile file) async {
    if (file.size > DriveVaultHeader.maxBytes) throw VaultProblem.invalid;
    final bytes = await drive.download(file.id);
    if (bytes.length > DriveVaultHeader.maxBytes) throw VaultProblem.invalid;
    return bytes;
  }

  Future<DriveVaultHeader> read(DriveFile file) async {
    final header = DriveVaultHeader.parse(await _bytes(file));
    if (header.id != file.props['vaultId']) throw VaultProblem.wrongVault;
    return header;
  }

  Future<void> _publish(DriveVaultHeader header) async {
    await drive.createBytes(
      headerName,
      header.encode(),
      props: {'vaultId': header.id},
    );
  }

  Future<void> create(DriveVaultHeader header) async {
    final files = await drive.list();
    if (files.any((f) => f.name == headerName)) throw VaultProblem.changed;
    if (files.any((f) => _objectName.hasMatch(f.name))) {
      throw VaultProblem.missing;
    }
    await _publish(header);
    final found = choose(await headers());
    if (found == null || found.props['vaultId'] != header.id) {
      throw VaultProblem.changed;
    }
  }

  Future<void> replacePassword(
    DriveFile file,
    DriveVaultHeader unlocked,
    DriveVaultKey key,
    String password,
  ) async {
    final original = await _bytes(file);
    final header = DriveVaultHeader.parse(original);
    if (!header.sameRevision(unlocked)) throw VaultProblem.changed;
    if (header.id != file.props['vaultId']) throw VaultProblem.wrongVault;
    await header.verify(key);
    final next = await header.withPassword(key, password);
    await drive.replaceEnvelope(file.id, original, next.encode());
  }

  /// A recovery document contains an independently usable wrap. A missing
  /// cloud header may be recreated only in a vault with matching ciphertext.
  Future<void> recover(
    DriveVaultHeader recovery,
    DriveVaultKey key,
    String password,
  ) async {
    await recovery.verify(key);
    final next = await recovery.withPassword(key, password);
    final matching =
        (await headers()).where((f) => f.props['vaultId'] == key.id).toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    if (matching.isNotEmpty) {
      final replacement = next.encode();
      for (final file in matching) {
        await drive.replaceEnvelope(file.id, await _bytes(file), replacement);
      }
      // Concurrent recovery of a missing header may have created duplicates.
      // Retire only verified, byte-identical wraps for this exact vault.
      if (matching.length > 1) {
        final retained = await read(matching.first);
        await retained.verify(key);
        if (!retained.sameRevision(next)) throw VaultProblem.changed;
        for (final duplicate in matching.skip(1)) {
          if ((await read(duplicate)).sameRevision(next)) {
            await drive.delete(duplicate.id);
          }
        }
      }
    } else {
      final transport = EncryptedDriveFiles(drive, key);
      final manifests = await transport.list(nameContains: 'backup_');
      if (manifests.isEmpty) throw VaultProblem.wrongVault;
      await transport.download(manifests.first.id);
      if (choose(await headers(), key.id) != null) throw VaultProblem.changed;
      await _publish(next);
      if (choose(await headers(), key.id) == null) throw VaultProblem.changed;
    }
  }
}

/// The merge engine works with logical names. Only this transport translates
/// them into vault-specific wire names and authenticates downloaded bytes.
class EncryptedDriveFiles implements DriveFiles {
  EncryptedDriveFiles(this.raw, this.key);
  final DriveClient raw;
  final DriveVaultKey key;
  final _wireById = <String, String>{};
  late final _manifests = RegExp(
    '^${key.manifestPrefix}([0-9]{1,15})_[0-9a-f]{24}\\.bin\$',
  );
  late final _assets = RegExp('^e[pv]_${key.id}_[0-9a-f]{64}\$');
  static final _logicalManifest = RegExp(r'^backup_([0-9]{1,15})\.json$');

  @override
  Future<List<DriveFile>> list({String? nameContains}) async {
    final files = await raw.list(
      nameContains: nameContains == null ? null : key.manifestPrefix,
    );
    final result = <DriveFile>[];
    for (final f in files) {
      final stamp = _manifests.firstMatch(f.name)?.group(1);
      if (stamp == null &&
          (nameContains != null || !_assets.hasMatch(f.name))) {
        continue;
      }
      _wireById[f.id] = f.name;
      result.add((
        id: f.id,
        name: stamp == null ? f.name : 'backup_$stamp.json',
        size: f.size,
        props: const <String, String>{},
      ));
    }
    return result;
  }

  @override
  Future<String> createBytes(
    String name,
    Uint8List bytes, {
    String mime = 'application/octet-stream',
    Map<String, String>? props,
    void Function(int)? onSent,
  }) async {
    final stamp = _logicalManifest.firstMatch(name)?.group(1);
    final wire = stamp == null
        ? key.assetName(name)
        : key.manifestName(int.parse(stamp));
    final sealed = await key.encrypt(wire, bytes);
    final id = await raw.createBytes(
      wire,
      sealed,
      onSent: onSent == null ? null : (n) => onSent(n.clamp(0, bytes.length)),
    );
    _wireById[id] = wire;
    return id;
  }

  @override
  Future<String> createFile(
    String name,
    File file, {
    String mime = 'application/octet-stream',
    void Function(int)? onSent,
  }) async {
    final wire = key.assetName(name);
    final temp = await Directory.systemTemp.createTemp('plana-drive-sealed-');
    final sealed = File('${temp.path}/preview');
    try {
      await key.encryptPreview(file, sealed, name.substring(2));
      final length = await sealed.length() - 32;
      final id = await raw.createFile(
        wire,
        sealed,
        onSent: onSent == null ? null : (n) => onSent(n.clamp(0, length)),
      );
      _wireById[id] = wire;
      return id;
    } finally {
      if (await sealed.exists()) await sealed.delete();
      await temp.delete();
    }
  }

  @override
  Future<Uint8List> download(String id) async {
    final name = _wireById[id] ?? (throw VaultProblem.wrongVault);
    return key.decrypt(name, await raw.download(id));
  }

  @override
  Future<void> delete(String id) async {
    if (!_wireById.containsKey(id)) throw VaultProblem.wrongVault;
    await raw.delete(id);
  }

  @override
  Future<int?> free() => raw.free();
  @override
  void close() => raw.close();
}

class DriveAssetIndex {
  DriveAssetIndex(this.drive, List<DriveFile> files)
    : _ids = {for (final f in files) f.name: f.id};
  final DriveFiles drive;
  final Map<String, String> _ids;
  String wireName(String logical) => switch (drive) {
    EncryptedDriveFiles(:final key) => key.assetName(logical),
    _ => logical,
  };
  String? operator [](String logical) => _ids[wireName(logical)];
  void operator []=(String logical, String id) => _ids[wireName(logical)] = id;
  bool containsKey(String logical) => _ids.containsKey(wireName(logical));
}
