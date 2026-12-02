import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/ui_prefs.dart';
import '../../l10n/l10n.dart';
import '../shell/shell_state.dart';

enum MetadataSection { single, batch, templates }

final metadataSectionProvider =
    NotifierProvider<MetadataSectionSelection, MetadataSection>(
      MetadataSectionSelection.new,
    );

class MetadataSectionSelection extends Notifier<MetadataSection> {
  @override
  MetadataSection build() => MetadataSection.single;
  void select(MetadataSection value) => state = value;
}

/// Set the destination before the toolbox mounts. Repeated requests also bring
/// a retained toolbox back from a detail route and scroll it to the selector.
final exportTemplateRequestProvider =
    NotifierProvider<ExportTemplateRequest, int>(ExportTemplateRequest.new);

class ExportTemplateRequest extends Notifier<int> {
  @override
  int build() => 0;

  void open() {
    ref
        .read(metadataSectionProvider.notifier)
        .select(MetadataSection.templates);
    ref.read(uiPrefsProvider.notifier).patch((p) => p.copyWith(toolsTab: 1));
    state++;
    ref.read(shellIndexProvider.notifier).select(kTabTools);
  }
}

class MetadataToolLink extends ConsumerWidget {
  const MetadataToolLink({super.key, this.beforeOpen});
  final VoidCallback? beforeOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    leading: const Icon(Icons.document_scanner_outlined),
    title: Text(context.l10n.customMetadata),
    subtitle: Text(context.l10n.toolboxMetadataSource),
    trailing: const Icon(Icons.chevron_right),
    onTap: () {
      final request = ref.read(exportTemplateRequestProvider.notifier);
      beforeOpen?.call();
      request.open();
    },
  );
}
