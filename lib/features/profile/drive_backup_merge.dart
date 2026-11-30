import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/store/atomic_file.dart';

Object? _ordered(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _ordered(value[key])};
  }
  if (value is List) return value.map(_ordered).toList();
  return value;
}

String driveDigest(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(_ordered(value)))).toString();

typedef DriveRows = Map<String, dynamic>;
typedef DriveStamps = Map<String, String>;

/// Local and remote fingerprints are separate. An entry that has only been
/// seen in a phone manifest cannot be interpreted as a desktop deletion.
class DriveBaseline {
  DriveBaseline([
    this.local = const {},
    this.remote = const {},
    this.deleted = const {},
  ]);
  final DriveStamps local, remote, deleted;

  factory DriveBaseline.read(Map? data) => DriveBaseline(
    Map<String, String>.from(data?['local'] as Map? ?? {}),
    Map<String, String>.from(data?['remote'] as Map? ?? {}),
    Map<String, String>.from(data?['deleted'] as Map? ?? {}),
  );

  Map<String, dynamic> toJson() => {
    'local': local,
    'remote': remote,
    'deleted': deleted,
  };
}

class DriveLedger {
  DriveLedger(this.file, this.data);
  final File file;
  final Map<String, dynamic> data;

  static Future<File> fileFor(String scope) async {
    final root = await getApplicationSupportDirectory();
    return File('${root.path}/drive_sync/${driveDigest(scope)}.json');
  }

  static Future<DriveLedger> open(String scope) async {
    final file = await fileFor(scope);
    final data = await file.exists()
        ? jsonDecode(await file.readAsString()) as Map<String, dynamic>
        : <String, dynamic>{};
    return DriveLedger(file, data);
  }

  DriveBaseline baseline(String section) =>
      DriveBaseline.read(data[section] as Map?);
  Map<String, String> get versions =>
      Map<String, String>.from(data['versions'] as Map? ?? {});
  // Explicit restore is also a sync point for the records actually restored.
  // Unrelated local records retain their previous comparison fingerprints.
  void afterRestore(String section, DriveStamps remote, DriveStamps restored) {
    final base = baseline(section);
    data[section] = DriveBaseline(
      {...base.local, ...restored},
      remote,
      {
        for (final e in base.deleted.entries)
          if (!restored.containsKey(e.key)) e.key: e.value,
      },
    ).toJson();
  }

  Future<void> save() => writeStringAtomic(file, jsonEncode(data));
}

typedef DriveFingerprint = String Function(Object? value);
DriveStamps driveStamps(
  DriveRows rows, [
  DriveFingerprint fingerprint = driveDigest,
]) => {for (final e in rows.entries) e.key: fingerprint(e.value)};

/// [incoming] contains only records that should be materialized locally.
/// When remote deletes an unchanged item, keep the local copy but omit it
/// from subsequent manifests until the user edits it.
class DriveMerge {
  final rows = <String, dynamic>{};
  final incoming = <String, dynamic>{};
  final deleted = <String, String>{};

  DriveMerge(
    DriveRows local,
    DriveRows remote,
    DriveBaseline base, {
    DriveFingerprint fingerprint = driveDigest,
  }) {
    final left = driveStamps(local, fingerprint);
    final right = driveStamps(remote, fingerprint);
    deleted.addAll(base.deleted);
    for (final key in {...base.local.keys, ...local.keys, ...remote.keys}) {
      final l = left[key], r = right[key];
      final oldL = base.local[key], oldR = base.remote[key];
      if (l == null) {
        if (oldL != null) deleted[key] = oldR ?? oldL;
        if (r != null && deleted[key] != r) {
          rows[key] = incoming[key] = remote[key];
          deleted.remove(key);
        }
      } else if (r == null) {
        if (l != oldL) rows[key] = local[key];
      } else if (l == r || (l == oldL && r == oldR)) {
        rows[key] = remote[key];
      } else if (l == oldL) {
        rows[key] = incoming[key] = remote[key];
      } else {
        rows[key] = local[key];
      }
      if (l != null) deleted.remove(key);
    }
  }
}

/// Flatten stable identities independently of array ordering and local preview
/// paths. The public manifest is rebuilt in the same format the phone restores.
class DriveInspiration {
  static String _key(List<String> parts) => jsonEncode(parts);
  static String entryKey(String id) => _key(['entry', id]);

  static DriveRows rows(Map? section) {
    final result = <String, dynamic>{};
    if (section == null) return result;
    final custom = section['custom'] as Map? ?? const {};
    void entries(Map? groups, String area) {
      for (final group in (groups ?? const {}).entries) {
        for (final row in group.value as List) {
          if (row is! Map<String, dynamic>) {
            throw const FormatException('Invalid inspiration entry');
          }
          final id = row['id'];
          if (id is! String || id.isEmpty || result.containsKey(entryKey(id))) {
            throw const FormatException('Invalid inspiration entry ID');
          }
          result[entryKey(id)] = {
            'area': area,
            'category': group.key,
            'row': row,
          };
        }
      }
    }

    entries(section['categories'] as Map?, 'categories');
    entries(custom['items'] as Map?, 'custom');
    for (final def in (custom['defs'] as List? ?? const []).whereType<Map>()) {
      if (def['id'] case final String id) result[_key(['def', id])] = def;
    }
    for (final group in (section['pools'] as Map? ?? const {}).entries) {
      for (final tag in (group.value as List).whereType<String>()) {
        result[_key(['pool', group.key as String, tag])] = true;
      }
    }
    if ((custom['order'] as List?)?.isNotEmpty == true) {
      result[_key(['order'])] = custom['order'];
    }
    for (final id
        in (custom['hidden'] as List? ?? const []).whereType<String>()) {
      result[_key(['hidden', id])] = true;
    }
    for (final fav
        in (section['codex_favorites'] as List? ?? const []).whereType<Map>()) {
      final id = (fav['entry'] as Map?)?['id'];
      if (fav['codexId'] is String && id is String) {
        result[_key(['favorite', fav['codexId'] as String, id])] = fav;
      }
    }
    return result;
  }

  static Map<String, dynamic> section(
    DriveRows rows, {
    Map? local,
    Map? remote,
  }) {
    final categories = <String, List<dynamic>>{};
    final items = <String, List<dynamic>>{}, pools = <String, List<String>>{};
    final defs = <dynamic>[],
        favs = <dynamic>[],
        order = <String>[],
        hidden = <String>[];
    final localCustom = local?['custom'] as Map? ?? const {};
    final remoteCustom = remote?['custom'] as Map? ?? const {};
    for (final key in {
      ...?(remote?['categories'] as Map?)?.keys,
      ...?(local?['categories'] as Map?)?.keys,
    }) {
      categories[key as String] = [];
    }
    for (final e in rows.entries) {
      final parts = (jsonDecode(e.key) as List).cast<String>();
      switch (parts.first) {
        case 'entry':
          final groups = e.value['area'] == 'custom' ? items : categories;
          (groups[e.value['category'] as String] ??= []).add(e.value['row']);
        case 'def':
          defs.add(e.value);
        case 'pool':
          (pools[parts[1]] ??= []).add(parts[2]);
        case 'order':
          order.addAll((e.value as List).cast<String>());
        case 'hidden':
          hidden.add(parts[1]);
        case 'favorite':
          favs.add(e.value);
      }
    }
    return {
      ...?remote?.cast<String, dynamic>(),
      ...?local?.cast<String, dynamic>(),
      'categories': categories,
      'custom': <String, dynamic>{
        ...remoteCustom.cast<String, dynamic>(),
        ...localCustom.cast<String, dynamic>(),
        'items': items,
        'defs': defs,
        'order': order,
        'hidden': hidden,
      },
      'pools': pools,
      'codex_favorites': favs,
    };
  }
}
