import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../assistant/widgets/desktop_settings_dropdown.dart';
import '../generate/widgets/common.dart' show confirmDialog;
import 'metadata_draft.dart';
import 'metadata_export_templates.dart';

String templateDisplayName(AppLocalizations l, MetadataTemplate template) =>
    template.name.isEmpty ? l.metaDefaultTemplate : template.name;

Future<String?> askMetadataTemplateName(
  BuildContext context,
  MetadataExportTemplates templates, {
  bool rename = false,
}) {
  final l = context.l10n;
  final initial = rename ? templateDisplayName(l, templates.active) : '';
  final taken = {
    for (final (i, entry) in templates.entries.indexed)
      if (!rename || i != templates.selected)
        templateDisplayName(l, entry).toLowerCase(),
  };
  var name = initial;
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final duplicate = taken.contains(name.toLowerCase());
        final canSave = name.isNotEmpty && !duplicate;
        void save() {
          if (canSave) Navigator.pop(context, name);
        }

        return AlertDialog(
          title: Text(rename ? l.metaRenameTemplate : l.metaNewTemplate),
          content: TextFormField(
            key: const ValueKey('metadata-template-name'),
            autofocus: true,
            initialValue: initial,
            decoration: InputDecoration(
              labelText: l.metaTemplateName,
              errorText: duplicate ? l.metaDuplicateTemplate : null,
            ),
            onChanged: (value) => setState(() => name = value.trim()),
            onFieldSubmitted: (_) => save(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.cancel),
            ),
            FilledButton(onPressed: canSave ? save : null, child: Text(l.save)),
          ],
        );
      },
    ),
  );
}

class MetadataTemplateControls extends ConsumerWidget {
  const MetadataTemplateControls({
    super.key,
    required this.templates,
    required this.onChange,
  });

  final MetadataExportTemplates templates;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final store = ref.read(metadataExportTemplatesProvider.notifier);
    Future<void> nameTemplate({bool rename = false}) async {
      final name = await askMetadataTemplateName(
        context,
        templates,
        rename: rename,
      );
      if (!context.mounted || name == null) return;
      if (rename) {
        store.rename(name);
      } else {
        onChange();
        store.add(name, MetadataDraft(fields: MetadataDraft.defaults));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l.metaActiveTemplate,
          style: Theme.of(context).textTheme.labelMedium,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: DesktopSettingsDropdown<int>(
                  id: 'metadata-template-selector',
                  label: l.metaActiveTemplate,
                  value: templates.selected,
                  options: [
                    for (var i = 0; i < templates.entries.length; i++) i,
                  ],
                  labelOf: (i) => templateDisplayName(l, templates.entries[i]),
                  onChanged: (i) {
                    onChange();
                    store.select(i);
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: l.metaNewTemplate,
              icon: const Icon(Icons.add),
              onPressed: () => nameTemplate(),
            ),
            IconButton(
              tooltip: l.metaRenameTemplate,
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => nameTemplate(rename: true),
            ),
            IconButton(
              tooltip: l.metaDeleteTemplate,
              icon: const Icon(Icons.delete_outline),
              onPressed: templates.entries.length < 2
                  ? null
                  : () async {
                      final confirmed = await confirmDialog(
                        context,
                        title: l.metaDeleteTemplate,
                        message: l.metaDeleteTemplateQ(
                          templateDisplayName(l, templates.active),
                        ),
                        confirmLabel: l.delete,
                      );
                      if (!context.mounted || !confirmed) return;
                      onChange();
                      store.removeSelected();
                    },
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(l.metaTemplateUse, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
