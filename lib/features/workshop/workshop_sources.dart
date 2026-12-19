import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/bot_session_store.dart';
import '../../core/auth/extended_access.dart';
import '../../core/util/name_query.dart';
import '../assistant/assistant_settings.dart';
import '../assistant/runtime/reference_library.dart';
import '../inspiration/external/oc_blocks.dart';
import '../inspiration/external/oc_sources.dart';
import '../inspiration/public_tag_blocks.dart';
import '../inspiration/public_tags.dart';
import '../inspiration/tag_library.dart';
import '../inspiration/tag_models.dart';

/// An absent selection in an existing workshop remains local-only.
class WorkshopSources {
  const WorkshopSources({
    this.follow = false,
    this.custom = const LibrarySelection(),
    this.mode = 'balanced',
  });

  factory WorkshopSources.read(Object? raw) {
    if (raw is! Map) return const WorkshopSources();
    return WorkshopSources(
      follow: raw['follow'] == true,
      custom: LibrarySelection.read(raw['custom']) ?? const LibrarySelection(),
      mode: switch (raw['mode']) {
        'priority' => 'priority',
        'all' => 'all',
        _ => 'balanced',
      },
    );
  }

  final bool follow;
  final LibrarySelection custom;
  final String mode;
  Map<String, dynamic> toJson() => {
    'follow': follow,
    'custom': custom.toJson(),
    'mode': mode,
  };
}

class WorkshopRoster {
  WorkshopRoster(
    this.entries,
    this.cards,
    this.skipped, {
    this.sources = const {},
    this.pending = const {},
    this.incomplete = const [],
  });

  final List<Map<String, dynamic>> entries;
  final Map<String, TagEntry> cards;
  final List<String> skipped;
  final List<String> incomplete;
  final Map<String, String> sources;
  final Set<String> pending;
  String get warning => [
    if (skipped.isNotEmpty) '已跳过不可用的角色库「${skipped.join('、')}」',
    if (incomplete.isNotEmpty) '「${incomplete.join('、')}」部分角色未能加载',
  ].join('。');

  static Future<WorkshopRoster> load(Ref ref, WorkshopSources settings) =>
      _RosterLoader(ref, settings).read();

  /// Only the picker subscribes to intermediate results. A draw always uses
  /// the final roster, with exactly the same source priorities and block rules.
  static Stream<WorkshopRoster> watch(Ref ref, WorkshopSources settings) {
    final loader = _RosterLoader(ref, settings);
    late final StreamController<WorkshopRoster> controller;
    controller = StreamController(
      onListen: () async {
        try {
          final result = await loader.read(onProgress: controller.add);
          if (!loader.cancelled) controller.add(result);
        } catch (e, stack) {
          if (!loader.cancelled) controller.addError(e, stack);
        } finally {
          loader.cancel();
          await controller.close();
        }
      },
      onCancel: loader.cancel,
    );
    return controller.stream;
  }
}

class _RosterLoader {
  _RosterLoader(this.ref, this.settings);
  static const local = LibrarySelection.local, public = LibrarySelection.public;
  final Ref ref;
  final WorkshopSources settings;
  late final LibrarySelection selection;
  final labels = {local: '本地库', public: '公共库'};
  final pending = <String>{};
  final skipped = <String>[];
  final incomplete = <String>[];
  bool publicAvailable = true;
  List<TagEntry> localEntries = const [], published = const [];
  final forms = <String, Iterable<TagEntry>>{};
  bool cancelled = false;
  Timer? _timer;
  void Function(WorkshopRoster)? _emit;
  bool _first = true;

  void cancel() {
    cancelled = true;
    _timer?.cancel();
  }

  // Coalesce fast cache hits, and bound the cost of merging large libraries.
  void changed() {
    if (_emit == null || _timer != null || cancelled) return;
    _timer = Timer(
      _first ? Duration.zero : const Duration(milliseconds: 120),
      () {
        _timer = null;
        if (!cancelled && ref.mounted && pending.isNotEmpty) {
          _first = false;
          _emit!(_snapshot());
        }
      },
    );
  }

  Future<WorkshopRoster> read({
    void Function(WorkshopRoster)? onProgress,
  }) async {
    _emit = onProgress;
    selection = settings.follow
        ? (await ref.read(assistantSettingsProvider.future)).libraries
        : settings.custom;
    if (!selection.paused) pending.addAll(selection.enabled);
    final outside = pending.difference({local, public});
    if (!cancelled) {
      await Future.wait([
        if (pending.contains(local)) _local(),
        if (pending.contains(public)) _public(),
        if (outside.isNotEmpty) _outside(outside),
      ]);
    }
    _timer?.cancel();
    if (cancelled || !ref.mounted) return WorkshopRoster([], {}, []);
    return _snapshot();
  }

  Future<void> _local() async {
    try {
      final cached = ref.read(tagLibraryProvider);
      if (_emit != null && cached.isRefreshing && cached.value != null) {
        localEntries = cached.value!.of(TagCategory.character);
        changed();
      }
      final library = await ref.read(tagLibraryProvider.future);
      localEntries = library.of(TagCategory.character);
    } catch (_) {
      if (localEntries.isEmpty) {
        skipped.add(labels[local]!);
      } else {
        incomplete.add(labels[local]!);
      }
    } finally {
      pending.remove(local);
      changed();
    }
  }

  Future<void> _public() async {
    try {
      if (!ref.read(extendedAccessProvider) ||
          await ref.read(botSessionProvider.future) == null) {
        publicAvailable = false;
        skipped.add(labels[public]!);
      } else if (!cancelled) {
        final provider = publicTagsProvider(TagCategory.character);
        final cached = ref.read(provider);
        // A session change reloads the provider. Only reuse previous results
        // during an explicit refresh under the current authorization.
        if (_emit != null && cached.isRefreshing && cached.value != null) {
          published = cached.value!;
          changed();
        }
        if (cached.hasError && !cached.isLoading) ref.invalidate(provider);
        published = await ref.read(provider.future);
      }
    } catch (_) {
      publicAvailable = false;
      published = const [];
      skipped.add(labels[public]!);
    } finally {
      pending.remove(public);
      changed();
    }
  }

  Future<void> _outside(Set<String> enabled) async {
    List<OcSource> sources;
    try {
      final previous = ref.read(ocSourcesProvider);
      if (previous.hasError && !previous.isLoading) {
        ref.invalidate(ocSourcesProvider);
      }
      sources = await ref.read(ocSourcesProvider.future);
    } catch (_) {
      pending.removeAll(enabled);
      skipped.add('外部库');
      changed();
      return;
    }
    if (cancelled || !ref.mounted) return;
    final selected = sources.where((s) => enabled.contains(s.id)).toList();
    for (final source in selected) {
      labels[source.id] = source.label;
      forms[source.id] = const [];
    }
    final missing = enabled.difference(forms.keys.toSet());
    if (missing.isNotEmpty) {
      pending.removeAll(missing);
      skipped.add('已移除的外部库');
    }
    changed();
    await Future.wait(selected.map(_external));
  }

  Future<void> _external(OcSource source) async {
    final id = source.id;
    final blocked = ref.read(ocBlocksProvider)[id];
    try {
      var partial = false;
      forms[id] = await ref
          .read(ocRepositoryProvider)
          .referenceEntries(
            source,
            matches: (c) => blocked?.hides(c) != true,
            cancelled: () => cancelled || !ref.mounted,
            onIncomplete: () => partial = true,
            onProgress: _emit == null
                ? null
                : (ready) {
                    forms[id] = ready;
                    changed();
                  },
          );
      if (partial && forms[id]!.isEmpty) {
        forms.remove(id);
        skipped.add(source.label);
      } else if (partial) {
        incomplete.add(source.label);
      }
    } catch (_) {
      forms.remove(id);
      skipped.add(source.label);
    } finally {
      pending.remove(id);
      changed();
    }
  }

  WorkshopRoster _snapshot() {
    final external = {for (final e in forms.entries) e.key: e.value.toList()};
    final order = selection.active(
      external.keys,
      botAuthorized: publicAvailable,
    );
    final rule =
        ref.read(publicTagBlocksProvider)[TagCategory.character] ??
        const PublicTagRule();
    // A linked copy may inherit a blocked author from the public catalog.
    final mine = pending.contains(public) && rule.active
        ? localEntries
              .where((e) => e.publicId == null && e.origin == TagOrigin.local)
              .toList()
        : localEntries;
    // Match assistant priority for names, aliases, linked local copies and blocks.
    final refs = AssistantReferences(
      TagCategory.character,
      mine,
      published,
      rule,
      order: order,
      external: external,
    );
    final baseNames = {
      for (final forms in external.values)
        for (final form in forms)
          form.id: form.aliases.firstOrNull ?? form.name,
    };
    final sourceOf = {
      for (final id in order.reversed)
        for (final entry in switch (id) {
          local => mine,
          public => published,
          _ => external[id]!,
        })
          entry.id: id,
    };
    final entries = <Map<String, dynamic>>[];
    final cards = <String, TagEntry>{};
    final owners = <String, String>{};
    for (final entry in refs.entries) {
      if (entry.positive.trim().isEmpty || cards.containsKey(entry.id)) {
        continue;
      }
      final id = sourceOf[entry.id]!;
      // All forms of an external character share the first alias.
      final name = baseNames[entry.id] ?? entry.name;
      if (owners.putIfAbsent(normalizeName(name), () => id) != id) continue;
      cards[entry.id] = entry;
      entries.add({
        'id': entry.id,
        'name': entry.name,
        'content': entry.positive,
        'sourceId': id,
        'sourceLabel': labels[id],
        'baseName': name,
        if (id != local) ...{
          'negative': entry.negative,
          'preview': ?entry.previewUrl,
        },
        'tags': [
          'OC',
          entry.name,
          ...entry.aliases,
          if ((entry.createdBy ?? '').isNotEmpty) '归属：${entry.createdBy}',
        ],
      });
    }
    return WorkshopRoster(
      entries,
      cards,
      [...skipped],
      sources: {for (final id in order) id: labels[id]!},
      pending: {...pending},
      incomplete: [...incomplete],
    );
  }
}
