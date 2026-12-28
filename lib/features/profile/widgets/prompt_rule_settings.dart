import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/store/gen_settings.dart';
import '../../../core/theme/theme_settings.dart';
import '../../../l10n/l10n.dart';
import '../../generate/canvas_state.dart';
import '../../generate/widgets/common.dart' show confirmDialog;
import 'settings_anchor.dart';
import 'settings_ui.dart';

List<Widget> promptRuleSettings(
  BuildContext context,
  WidgetRef ref, {
  required bool desktop,
}) {
  final ts = ref.watch(themeSettingsProvider);
  final notifier = ref.read(themeSettingsProvider.notifier);
  final sections = SettingsSwitchRow(
    key: const ValueKey('appearance-prompt-sections'),
    icon: Icons.layers_outlined,
    title: context.l10n.promptSections,
    subtitle: context.l10n.promptSectionsHint,
    value: ref.watch(promptSectionsEnabledProvider),
    onChanged: (enabled) => _togglePromptSections(context, ref, enabled),
  );
  return [
    if (desktop) SettingAnchor(SettingId.promptSections, child: sections),
    SettingAnchor(
      SettingId.foldLibraryImports,
      child: SettingsSwitchRow(
        key: const ValueKey('appearance-fold-library-imports'),
        icon: Icons.library_add_outlined,
        title: context.l10n.foldLibraryImports,
        subtitle: context.l10n.foldLibraryImportsHint,
        value: ts.foldLibraryImports,
        onChanged: (enabled) => notifier.patch(
          (settings) => settings.copyWith(foldLibraryImports: enabled),
        ),
      ),
    ),

    SettingAnchor(
      SettingId.foldImageImports,
      child: SettingsSwitchRow(
        key: const ValueKey('appearance-fold-image-imports'),
        icon: Icons.add_photo_alternate_outlined,
        title: context.l10n.foldImageImports,
        subtitle: context.l10n.foldImageImportsHint,
        value: ts.foldImageImports,
        onChanged: (enabled) => notifier.patch(
          (settings) => settings.copyWith(foldImageImports: enabled),
        ),
      ),
    ),

    if (desktop)
      SettingAnchor(
        SettingId.foldAfterInspirationSave,
        child: SettingsSwitchRow(
          key: const ValueKey('appearance-fold-after-inspiration-save'),
          icon: Icons.view_module_outlined,
          title: context.l10n.foldAfterInspirationSave,
          subtitle: context.l10n.foldAfterInspirationSaveHint,
          value: ts.foldAfterInspirationSave,
          onChanged: (enabled) => notifier.patch(
            (settings) => settings.copyWith(foldAfterInspirationSave: enabled),
          ),
        ),
      ),

    if (!desktop) sections,
  ];
}

Future<void> _togglePromptSections(
  BuildContext context,
  WidgetRef ref,
  bool enabled,
) async {
  await ref.read(genSettingsProvider.future);
  if (!context.mounted || enabled == ref.read(promptSectionsEnabledProvider)) {
    return;
  }
  if (!enabled) {
    final canvases = ref.read(canvasWorkspaceProvider.notifier);
    if (canvases.hasAnySections) {
      final ok = await confirmDialog(
        context,
        title: context.l10n.disablePromptSectionsQ,
        message: context.l10n.disablePromptSectionsBody,
        confirmLabel: context.l10n.turnOff,
        danger: false,
      );
      if (!ok || !context.mounted) return;
      canvases.flattenAllSections();
    }
  }
  await ref
      .read(genSettingsProvider.notifier)
      .patch((s) => s.copyWith(promptSections: enabled));
}
