import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/editable_combo_field.dart';
import '../../l10n/l10n.dart';
import '../generate/models.dart' show noiseSchedules;
import 'metadata_draft.dart';
import 'metadata_sampler_field.dart';

Map<String, String> advancedMetadataLabels(AppLocalizations l) => {
  'noise_schedule': l.desktopNoiseSchedule,
  'cfg_rescale': 'CFG Rescale',
  'strength': l.inpaintStrength,
  'noise': l.metaNoise,
};

class MetadataParametersEditor extends StatefulWidget {
  const MetadataParametersEditor({
    super.key,
    required this.draft,
    required this.enabled,
    required this.errors,
    required this.onEdit,
    required this.onAdvanced,
  });

  final MetadataDraft draft;
  final bool enabled;
  final Map<String, String> errors;
  final ValueChanged<Map<String, dynamic>> onEdit;
  final ValueChanged<bool> onAdvanced;

  @override
  State<MetadataParametersEditor> createState() =>
      _MetadataParametersEditorState();
}

class _MetadataParametersEditorState extends State<MetadataParametersEditor> {
  late final _fields = {
    for (final entry in MetadataDraft.defaults.entries)
      if (entry.value is! bool)
        entry.key: TextEditingController(
          text: widget.draft.fields[entry.key]?.toString() ?? '',
        ),
  };

  @override
  void didUpdateWidget(covariant MetadataParametersEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.draft.fields, oldWidget.draft.fields)) return;
    for (final entry in _fields.entries) {
      final value = widget.draft.fields[entry.key]?.toString() ?? '';
      if (entry.value.text != value) entry.value.text = value;
    }
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Widget _field(
    String name,
    String label, {
    int lines = 1,
    bool labelAbove = false,
  }) {
    final decoration = InputDecoration(
      labelText: labelAbove ? null : label,
      errorText: widget.errors[name],
      border: const OutlineInputBorder(),
      isDense: true,
    );
    void onChanged(String value) {
      widget.onEdit({name: value});
    }

    if (name == 'sampler') {
      return MetadataSamplerField(
        controller: _fields[name]!,
        enabled: widget.enabled,
        decoration: decoration,
        onChanged: onChanged,
      );
    }
    if (name == 'noise_schedule') {
      return EditableComboField(
        fieldKey: ValueKey('metadata-field-$name'),
        controller: _fields[name]!,
        decoration: decoration,
        enabled: widget.enabled,
        options: {
          for (final value in ['native', ...noiseSchedules]) value: value,
        },
        emptyLabel: context.l10n.noMatchingInCat(label),
        onChanged: onChanged,
      );
    }
    return TextField(
      key: ValueKey('metadata-field-$name'),
      controller: _fields[name],
      enabled: widget.enabled,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 3,
      decoration: decoration,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final sm = draft.fields['sm'] == true;
    final smDyn = draft.fields['sm_dyn'] == true;
    final advanced = draft.advanced;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field('prompt', context.l10n.positivePrompt, lines: 4),
        const SizedBox(height: 16),
        _field('uc', context.l10n.negativePrompt, lines: 3),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = (constraints.maxWidth - 12) / 2;
            return Wrap(
              spacing: 12,
              runSpacing: 16,
              children: [
                for (final entry in {
                  'steps': context.l10n.steps,
                  'scale': context.l10n.metaGuidance,
                  'seed': context.l10n.desktopSeed,
                  'sampler': context.l10n.desktopSampler,
                }.entries)
                  SizedBox(width: width, child: _field(entry.key, entry.value)),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        const SizedBox(height: 4),
        OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          children: [
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  backgroundColor: context.scheme.surfaceContainerLow,
                  disabledColor: context.scheme.surfaceContainerLow,
                  label: const Text('SMEA'),
                  selected: sm,
                  onSelected: !widget.enabled
                      ? null
                      : (v) =>
                            widget.onEdit({'sm': v, if (!v) 'sm_dyn': false}),
                ),
                FilterChip(
                  backgroundColor: context.scheme.surfaceContainerLow,
                  disabledColor: context.scheme.surfaceContainerLow,
                  label: const Text('SMEA Dynamic'),
                  selected: sm && smDyn,
                  onSelected: !widget.enabled || !sm
                      ? null
                      : (v) => widget.onEdit({'sm_dyn': v}),
                ),
              ],
            ),
            Semantics(
              expanded: advanced,
              child: TextButton.icon(
                iconAlignment: IconAlignment.end,
                style: TextButton.styleFrom(
                  foregroundColor: context.scheme.onSurface,
                  textStyle: context.texts.titleSmall,
                ),
                onPressed: widget.enabled
                    ? () => widget.onAdvanced(!advanced)
                    : null,
                label: Text(context.l10n.desktopMoreSettings),
                icon: Icon(
                  advanced ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                ),
              ),
            ),
          ],
        ),
        if (advanced) ...[const SizedBox(height: 8), _advancedFields()],
      ],
    );
  }

  Widget _advancedFields() => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 12.0;
      final minWidth = 144 * (MediaQuery.textScalerOf(context).scale(14) / 14);
      final columns = constraints.maxWidth >= minWidth * 4 + gap * 3
          ? 4
          : constraints.maxWidth >= minWidth * 2 + gap
          ? 2
          : 1;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final entry in advancedMetadataLabels(context.l10n).entries)
            SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ExcludeSemantics(
                    child: Text(entry.value, style: context.texts.titleSmall),
                  ),
                  const SizedBox(height: 5),
                  Semantics(
                    label: entry.value,
                    child: _field(entry.key, entry.value, labelAbove: true),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
