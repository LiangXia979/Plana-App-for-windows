import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/telemetry.dart';
import '../../../core/ui/setting_row.dart';
import '../../../l10n/l10n.dart';
import '../../generate/widgets/common.dart' show hintSnack;
import 'settings_ui.dart';

class TelemetrySettings extends ConsumerWidget {
  const TelemetrySettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.watch(telemetryProvider);
    final l = context.l10n;
    Widget toggle(
      TelemetryKind kind,
      IconData icon,
      String title,
      String desc,
    ) => SettingRow(
      icon: icon,
      title: title,
      desc: desc,
      enabled: service.ready,
      value: service.enabled(kind),
      onChanged: (value) async {
        try {
          await service.setEnabled(kind, value);
        } catch (_) {
          if (context.mounted) hintSnack(context, l.telemetryWriteFailed);
        }
      },
    );
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsLabel(l.telemetryTitle),
          SettingsCard(
            children: [
              toggle(
                TelemetryKind.crash,
                Icons.bug_report_outlined,
                l.telemetryCrash,
                l.telemetryCrashHint,
              ),
              toggle(
                TelemetryKind.performance,
                Icons.speed_outlined,
                l.telemetryPerformance,
                l.telemetryPerformanceHint,
              ),
              toggle(
                TelemetryKind.help,
                Icons.manage_search_outlined,
                l.telemetryHelp,
                l.telemetryHelpHint,
              ),
              SettingNavRow(
                icon: Icons.privacy_tip_outlined,
                title: l.telemetryPreview,
                desc: l.telemetryPreviewHint,
                value: '',
                onTap: () => _preview(context, service.preview),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _preview(BuildContext context, List<String> pending) {
    final l = context.l10n;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(l.telemetryPreview),
        content: SizedBox(
          width: 470,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.telemetryPreviewHint),
              const SizedBox(height: 8),
              Text(l.telemetryPrivacy),
              const SizedBox(height: 12),
              const SelectableText(Telemetry.endpoint),
              const SizedBox(height: 20),
              Text(
                l.telemetryPending,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              if (pending.isEmpty)
                Text(l.telemetryEmpty)
              else
                SelectableText(
                  pending.join('\n\n'),
                  style: const TextStyle(fontFamily: 'Consolas'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }
}
