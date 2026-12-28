import 'package:flutter/foundation.dart' show setEquals, listEquals;
import '../../../core/store/date_album.dart';
import '../../../l10n/l10n.dart';
import '../models.dart' show ResultImage;

const allPhotosName = '全部作品';
// Virtual scopes cannot collide with persisted user album IDs.
const favoritesId = '@favorites';
const favoritesName = '收藏';
const savedGalleryId = '@saved';
const trashId = '@trash';
const trashName = '回收站';
bool isFixedGallery(String? id) =>
    id == favoritesId || id == savedGalleryId || id == trashId;
bool validGalleryId(String id) => RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id);

/// The date ID determines the output directory, never the display name.
String dailyAlbumName(
  String id,
  Set<String> names, [
  AppLocalizations? strings,
]) {
  final day = id.substring(4);
  if (!names.contains(day)) return day;
  final base = '$day · ${(strings ?? l10nNow).dailyGalleryLabel}';
  var candidate = base;
  for (var n = 2; names.contains(candidate); n++) {
    candidate = '$base $n';
  }
  return candidate;
}

/// null 是明确的“仅全部作品”；参数本身为 null 才表示读取当前设置。
class GallerySaveTarget {
  const GallerySaveTarget.all() : this._();
  const GallerySaveTarget.album(String id) : this._(albumId: id);
  const GallerySaveTarget.temporary(String canvas, String name)
    : this._(canvasId: canvas, canvasName: name);
  const GallerySaveTarget._({this.albumId, this.canvasId, this.canvasName});
  final String? albumId;
  final String? canvasId;
  final String? canvasName;
}

class GalleryImportOrigin {
  const GalleryImportOrigin({required this.imageId, this.albumId});
  final String imageId;
  final String? albumId;
}

class ImportAlbumChoice {
  const ImportAlbumChoice({
    this.enabled = false,
    this.target,
    this.alsoSave = false,
  });
  final bool enabled;
  final GallerySaveTarget? target;
  final bool alsoSave;
}

class AlbumCover {
  const AlbumCover(this.key, {this.sourceImageId});
  final String key;
  final String? sourceImageId;
  Map<String, Object?> toJson() => {'key': key, 'source': sourceImageId};
  static AlbumCover? parse(Object? raw) {
    if (raw is! Map ||
        raw['key'] is! String ||
        !validGalleryId(raw['key'] as String)) {
      return null;
    }
    return AlbumCover(
      raw['key'] as String,
      sourceImageId: raw['source'] is String ? raw['source'] as String : null,
    );
  }
}

class AlbumGroup {
  const AlbumGroup({
    required this.id,
    required this.name,
    required this.createdAt,
    this.pinned = false,
    this.colorIndex,
  });
  final String id;
  final String name;
  final int createdAt;
  final bool pinned;
  final int? colorIndex;
  AlbumGroup copyWith({String? name, bool? pinned, int? colorIndex}) =>
      AlbumGroup(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt,
        pinned: pinned ?? this.pinned,
        colorIndex: colorIndex ?? this.colorIndex,
      );
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    if (pinned) 'pinned': true,
    if (colorIndex != null) 'colorIndex': colorIndex,
  };
}

class GalleryAlbum {
  const GalleryAlbum({
    required this.id,
    required this.name,
    required this.createdAt,
    this.cover,
    this.groupId,
  });
  final String id;
  final String name;
  final int createdAt;
  final AlbumCover? cover;
  final String? groupId;
  GalleryAlbum copyWith({
    String? name,
    AlbumCover? cover,
    bool clearCover = false,
    String? groupId,
    bool clearGroup = false,
  }) => GalleryAlbum(
    id: id,
    name: name ?? this.name,
    createdAt: createdAt,
    cover: clearCover ? null : (cover ?? this.cover),
    groupId: clearGroup ? null : (groupId ?? this.groupId),
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'cover': cover?.toJson(),
    if (groupId != null) 'groupId': groupId,
  };
}

class AlbumsData {
  AlbumsData({
    Iterable<GalleryAlbum> albums = const [],
    Iterable<AlbumGroup> groups = const [],
    Iterable<String> overviewOrder = const [],
    Map<String, Set<String>> memberships = const {},
    this.allPhotosCover,
  }) : _storedOrder = List.unmodifiable(overviewOrder),
       memberships = Map.unmodifiable({
         for (final e in memberships.entries)
           e.key: Set<String>.unmodifiable(e.value),
       }) {
    final seen = <String>{};
    this.groups = List.unmodifiable(groups.where((g) => seen.add(g.id)));
    this.albums = List.unmodifiable([
      for (final a in albums)
        a.groupId != null && !seen.contains(a.groupId)
            ? a.copyWith(clearGroup: true)
            : a,
    ]);
  }
  late final List<GalleryAlbum> albums;
  late final List<AlbumGroup> groups;
  // Pinning changes presentation only. Unpinning restores the manual order.
  late final List<AlbumGroup> displayGroups = List.unmodifiable([
    ...groups.where((g) => g.pinned),
    ...groups.where((g) => !g.pinned),
  ]);
  late final Map<String?, int> groupCounts = _countGroups();

  Map<String?, int> _countGroups() {
    final counts = <String?, int>{};
    for (final album in albums) {
      counts.update(album.groupId, (n) => n + 1, ifAbsent: () => 1);
    }
    return Map.unmodifiable(counts);
  }

  late final _albumsById = {for (final a in albums) a.id: a};
  late final _groupsById = {for (final g in groups) g.id: g};
  final List<String> _storedOrder;

  /// The All Images entry always precedes these reorderable overview cards.
  late final List<String> overviewOrder = List.unmodifiable(_resolveOrder());
  final Map<String, Set<String>> memberships;
  final AlbumCover? allPhotosCover;

  List<String> _resolveOrder() {
    final ids = [for (final album in albums) album.id];
    final remaining = {favoritesId, savedGalleryId, ...ids, trashId};
    final slots = _storedOrder.where(remaining.remove).toList();
    if (remaining.any(isFixedGallery)) {
      return [favoritesId, savedGalleryId, ...ids, trashId];
    }
    // New albums are prepended to the ordinary albums. Discard deleted IDs
    // and retain the positions of the built-in entries when album data changes.
    var firstAlbum = slots.indexWhere((id) => !isFixedGallery(id));
    if (firstAlbum < 0) firstAlbum = slots.indexOf(trashId);
    slots.insertAll(firstAlbum, ids.where(remaining.contains));
    var i = 0;
    return [for (final slot in slots) isFixedGallery(slot) ? slot : ids[i++]];
  }

  AlbumsData withOverviewOrder(List<String> order) {
    final byId = {for (final album in albums) album.id: album};
    return copyWith(
      albums: [for (final id in order) ?byId[id]],
      overviewOrder: order,
    );
  }

  GalleryAlbum? album(String? id) => id == null ? null : _albumsById[id];
  AlbumGroup? group(String? id) => id == null ? null : _groupsById[id];
  bool groupExists(String? id) => id == null || group(id) != null;
  String groupName(String? id) => group(id)?.name ?? l10nNow.ungroupedAlbums;
  List<GalleryAlbum> albumsInGroup(String? groupId) => [
    for (final a in albums)
      if (a.groupId == groupId) a,
  ];
  bool exists(String? id) => id == null || _albumsById.containsKey(id);
  String name(String? id, [AppLocalizations? strings]) {
    final l = strings ?? l10nNow;
    return switch (id) {
      favoritesId => l.favorites,
      savedGalleryId => l.statusSaved,
      trashId => l.trashName,
      _ => album(id)?.name ?? l.desktopAllImages,
    };
  }

  bool contains(String? albumId, String imageId) =>
      albumId == null ||
      (exists(albumId) && (memberships[imageId]?.contains(albumId) ?? false));
  List<ResultImage> imagesIn(String? id, List<ResultImage> results) =>
      switch (id) {
        null => results,
        favoritesId => results.where((r) => r.favorite).toList(),
        savedGalleryId => results.where((r) => r.saved).toList(),
        _ => results.where((r) => contains(id, r.id)).toList(),
      };
  Set<String> ofImage(String imageId) => memberships[imageId] ?? const {};
  AlbumCover? cover(String? id) =>
      id == null ? allPhotosCover : album(id)?.cover;

  AlbumsData copyWith({
    Iterable<GalleryAlbum>? albums,
    Iterable<AlbumGroup>? groups,
    Iterable<String>? overviewOrder,
    Map<String, Set<String>>? memberships,
    AlbumCover? allPhotosCover,
    bool clearAllCover = false,
  }) => AlbumsData(
    albums: albums ?? this.albums,
    groups: groups ?? this.groups,
    overviewOrder: overviewOrder ?? this.overviewOrder,
    memberships: memberships ?? this.memberships,
    allPhotosCover: clearAllCover
        ? null
        : allPhotosCover ?? this.allPhotosCover,
  );

  AlbumsData withCover(String? id, AlbumCover? cover) => id == null
      ? copyWith(allPhotosCover: cover, clearAllCover: cover == null)
      : copyWith(
          albums: [
            for (final a in albums)
              a.id == id
                  ? a.copyWith(cover: cover, clearCover: cover == null)
                  : a,
          ],
        );

  AlbumsData removeImages(Set<String> ids) {
    bool removed(AlbumCover? cover) =>
        cover != null && ids.contains(cover.sourceImageId);
    // 都不在任何相册里:返回自身,存储那边就不重写
    if (!ids.any(memberships.containsKey) &&
        !removed(allPhotosCover) &&
        !albums.any((a) => removed(a.cover))) {
      return this;
    }
    return copyWith(
      memberships: {
        for (final e in memberships.entries)
          if (!ids.contains(e.key)) e.key: e.value,
      },
      albums: [
        for (final a in albums)
          removed(a.cover) ? a.copyWith(clearCover: true) : a,
      ],
      clearAllCover: removed(allPhotosCover),
    );
  }

  AlbumsData deleteGroup(String id) => group(id) == null
      ? this
      : copyWith(groups: groups.where((g) => g.id != id));

  /// 批量将相册移入指定分组([groupId] 为 null 即移出分组)。
  AlbumsData setAlbumsGroup(Set<String> albumIds, String? groupId) {
    if (groupId != null && group(groupId) == null) {
      throw StateError(l10nNow.albumGroupDeleted);
    }
    final changed = albums.any(
      (a) => albumIds.contains(a.id) && a.groupId != groupId,
    );
    if (!changed) return this;
    return copyWith(
      albums: [
        for (final a in albums)
          albumIds.contains(a.id)
              ? a.copyWith(groupId: groupId, clearGroup: groupId == null)
              : a,
      ],
    );
  }

  /// 分组改按 [groupOrder] 排;顺序没变返回自身。
  AlbumsData reorderGroups(List<String> groupOrder) {
    final byId = {for (final g in groups) g.id: g};
    final seen = <String>{};
    final next = <AlbumGroup>[
      for (final id in groupOrder)
        if (byId.containsKey(id) && seen.add(id)) byId[id]!,
      for (final g in groups)
        if (seen.add(g.id)) g,
    ];
    if (listEquals(
      [for (final g in next) g.id],
      [for (final g in groups) g.id],
    )) {
      return this;
    }
    return copyWith(groups: next);
  }

  AlbumsData deleteAlbum(String id) => copyWith(
    albums: albums.where((a) => a.id != id),
    memberships: {
      for (final e in memberships.entries)
        if (e.value.any((v) => v != id))
          e.key: e.value.where((v) => v != id).toSet(),
    },
  );

  /// sources=null 表示添加；移动仅处理属于明确来源的图片。
  AlbumsData organize(
    Set<String> imageIds,
    Set<String> targets, {
    Set<String>? sources,
  }) {
    if (targets.any((id) => !exists(id)) ||
        sources?.any((id) => !exists(id)) == true) {
      throw StateError(l10nNow.galleryGone);
    }
    if (sources != null &&
        (sources.isEmpty || sources.intersection(targets).isNotEmpty)) {
      throw StateError(l10nNow.chooseDifferentAlbums);
    }
    final next = {...memberships};
    for (final id in imageIds) {
      final old = ofImage(id);
      if (sources != null && old.intersection(sources).isEmpty) continue;
      final value = {...old}
        ..removeAll(sources ?? const {})
        ..addAll(targets);
      if (value.isEmpty) {
        next.remove(id);
      } else {
        next[id] = value;
      }
    }
    return copyWith(memberships: next);
  }

  Map<String, Object?> toJson() => {
    'v': 1,
    'albums': [for (final a in albums) a.toJson()],
    if (groups.isNotEmpty) 'groups': [for (final g in groups) g.toJson()],
    'overviewOrder': overviewOrder,
    'memberships': {
      for (final e in memberships.entries) e.key: e.value.toList(),
    },
    'allPhotosCover': allPhotosCover?.toJson(),
  };

  factory AlbumsData.fromJson(Object? raw) {
    if (raw is! Map ||
        raw['v'] != 1 ||
        raw['albums'] is! List ||
        raw['memberships'] is! Map) {
      throw const FormatException('图库数据格式无效');
    }
    final groups = <AlbumGroup>[];
    final groupIds = <String>{};
    if (raw['groups'] is List) {
      for (final g in raw['groups'] as List) {
        if (g is! Map ||
            g['id'] is! String ||
            g['name'] is! String ||
            !validGalleryId(g['id'] as String) ||
            g['id'] == favoritesId ||
            g['id'] == trashId ||
            (g['name'] as String).trim().isEmpty ||
            !groupIds.add(g['id'] as String)) {
          continue;
        }
        groups.add(
          AlbumGroup(
            id: g['id'] as String,
            name: g['name'] as String,
            pinned: g['pinned'] == true,
            colorIndex: g['colorIndex'] is int ? g['colorIndex'] as int : null,
            createdAt: g['createdAt'] is num
                ? (g['createdAt'] as num).toInt()
                : 0,
          ),
        );
      }
    }
    final albums = <GalleryAlbum>[];
    final ids = <String>{};
    for (final a in raw['albums'] as List) {
      if (a is! Map ||
          a['id'] is! String ||
          a['name'] is! String ||
          !validGalleryId(a['id'] as String) ||
          (a['name'] as String).trim().isEmpty ||
          !ids.add(a['id'] as String)) {
        continue;
      }
      albums.add(
        GalleryAlbum(
          id: a['id'] as String,
          name: a['name'] as String,
          createdAt: a['createdAt'] is num
              ? (a['createdAt'] as num).toInt()
              : 0,
          groupId: groupIds.contains(a['groupId'])
              ? a['groupId'] as String
              : null,
          cover: AlbumCover.parse(a['cover']),
        ),
      );
    }
    // Older versions could create a daily gallery with the name of an
    // existing user gallery. Only disambiguate the generated date label.
    final occupied = {
      for (final a in albums)
        if (!isDailyAlbum(a.id) || a.name != a.id.substring(4)) a.name,
    };
    for (var i = 0; i < albums.length; i++) {
      final a = albums[i];
      if (isDailyAlbum(a.id) && a.name == a.id.substring(4)) {
        final name = dailyAlbumName(a.id, occupied);
        if (name != a.name) albums[i] = a.copyWith(name: name);
        occupied.add(name);
      }
    }
    return AlbumsData(
      albums: albums,
      groups: groups,
      overviewOrder: raw['overviewOrder'] is List
          ? (raw['overviewOrder'] as List).whereType<String>()
          : const [],
      allPhotosCover: AlbumCover.parse(raw['allPhotosCover']),
      memberships: {
        for (final e in (raw['memberships'] as Map).entries)
          if (e.key is String && e.value is List)
            e.key as String: (e.value as List)
                .whereType<String>()
                .where(ids.contains)
                .toSet(),
      },
    );
  }
}

/// 仅撤销本次变化的关系；保留此后新增加的其他归属。
class GalleryTransferChange {
  GalleryTransferChange.moved(this.memberships) : copiedIds = const {};
  GalleryTransferChange.copied(Set<String> ids)
    : copiedIds = Set.unmodifiable(ids),
      memberships = null;
  final AlbumChange? memberships;
  final Set<String> copiedIds;
  int get count => memberships?.count ?? copiedIds.length;
}

class AlbumChange {
  AlbumChange(AlbumsData before, AlbumsData after, Set<String> images)
    : before = {
        for (final id in images)
          if (!setEquals(before.ofImage(id), after.ofImage(id)))
            id: before.ofImage(id),
      },
      after = {
        for (final id in images)
          if (!setEquals(before.ofImage(id), after.ofImage(id)))
            id: after.ofImage(id),
      };
  final Map<String, Set<String>> before, after;
  int get count => before.length;
  AlbumsData undo(AlbumsData current, Set<String> liveImages) {
    final next = {...current.memberships};
    for (final id in before.keys.where(liveImages.contains)) {
      final added = after[id]!.difference(before[id]!);
      final removed = before[id]!.difference(after[id]!);
      final value = {...current.ofImage(id)}
        ..removeAll(added)
        ..addAll(removed.where(current.exists));
      if (value.isEmpty) {
        next.remove(id);
      } else {
        next[id] = value;
      }
    }
    return current.copyWith(memberships: next);
  }
}
