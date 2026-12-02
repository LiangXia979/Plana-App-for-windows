import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import 'metadata_draft.dart';

typedef MetadataTemplate = ({String name, MetadataDraft draft});

class MetadataExportTemplates {
  MetadataExportTemplates(List<MetadataTemplate> entries, this.selected)
    : entries = List.unmodifiable(entries);

  final List<MetadataTemplate> entries;
  final int selected;
  MetadataTemplate get active => entries[selected];
}

final metadataExportTemplatesProvider =
    NotifierProvider<MetadataExportTemplateStore, MetadataExportTemplates>(
      MetadataExportTemplateStore.new,
    );

class MetadataExportTemplateStore extends Notifier<MetadataExportTemplates> {
  static const _key = 'desktop_metadata_export_templates';

  @override
  MetadataExportTemplates build() {
    final prefs = ref.watch(prefsStoreProvider);
    final raw = prefs.get(_key);
    if (raw != null) {
      try {
        if (jsonDecode(raw) case {
          'entries': final List rows,
          'selected': final int selected,
        }) {
          final entries = [
            for (final row in rows)
              if (row case {
                'name': final String name,
                'draft': final Map<String, dynamic> draft,
              })
                (
                  name: name,
                  draft: MetadataDraft.fromJson(draft).parametersOnly,
                ),
          ];
          if (entries.isNotEmpty) {
            return MetadataExportTemplates(
              entries,
              selected.clamp(0, entries.length - 1),
            );
          }
        }
      } on FormatException {
        // Restore the previous custom export settings if the record is unreadable.
      }
    }
    return MetadataExportTemplates([
      (name: '', draft: legacyMetadataDraft(prefs).parametersOnly),
    ], 0);
  }

  void _save(List<MetadataTemplate> entries, int selected) {
    state = MetadataExportTemplates(entries, selected);
    ref
        .read(prefsStoreProvider)
        .writeDebounced(
          key: _key,
          value: jsonEncode({
            'entries': [
              for (final e in entries)
                {'name': e.name, 'draft': e.draft.toJson()},
            ],
            'selected': selected,
          }),
        );
  }

  void select(int index) {
    if (index != state.selected) _save(state.entries, index);
  }

  void add(String name, MetadataDraft draft) => _save([
    ...state.entries,
    (name: name, draft: draft.parametersOnly),
  ], state.entries.length);

  void _update({String? name, MetadataDraft? draft}) {
    final entries = [...state.entries];
    entries[state.selected] = (
      name: name ?? state.active.name,
      draft: draft ?? state.active.draft,
    );
    _save(entries, state.selected);
  }

  void rename(String name) => _update(name: name);
  void editFields(Map<String, dynamic> edits) {
    final draft = state.active.draft;
    _update(draft: draft.copyWith(fields: {...draft.fields, ...edits}));
  }

  void setAdvanced(bool expanded) =>
      _update(draft: state.active.draft.copyWith(advanced: expanded));

  void removeSelected() {
    if (state.entries.length == 1) return;
    final entries = [...state.entries]..removeAt(state.selected);
    _save(entries, state.selected.clamp(0, entries.length - 1));
  }
}
