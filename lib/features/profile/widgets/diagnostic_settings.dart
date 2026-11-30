import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_info.dart';
import '../../../core/platform/desktop_directory.dart';
import '../../../core/platform/windows_diagnostics.dart';
import '../../../core/platform/diagnostic_environment.dart';
import '../../../core/platform/windows_incident_report.dart';
import '../../../core/ui/setting_row.dart';
import '../../../l10n/l10n.dart';
import '../../generate/widgets/common.dart' show hintSnack;
import 'settings_ui.dart';

class DiagnosticSettings extends ConsumerStatefulWidget {
  const DiagnosticSettings({super.key});
  @override
  ConsumerState<DiagnosticSettings> createState() => _DiagnosticSettingsState();
}

class _DiagnosticSettingsState extends ConsumerState<DiagnosticSettings> {
  bool _exporting = false;
  @override
  Widget build(BuildContext context) {
    final service = ref.watch(windowsDiagnosticsProvider);
    final strings = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsLabel(strings.diagnosticLogs),
        SettingsCard(
          children: [
            ListenableBuilder(
              listenable: service,
              builder: (context, _) => SettingRow(
                icon: Icons.history,
                title: strings.recentSessionHistory,
                desc: strings.recentSessionHistoryHint,
                value: service.recentEnabled,
                enabled: !service.busy,
                onChanged: (value) async {
                  try {
                    await service.setRecentEnabled(value);
                  } catch (_) {
                    if (context.mounted) {
                      hintSnack(context, strings.diagnosticWriteFailed);
                    }
                  }
                },
              ),
            ),
            SettingNavRow(
              icon: Icons.folder_zip_outlined,
              title: strings.exportIncidentReport,
              desc: strings.exportIncidentReportHint,
              value: _exporting ? strings.loading : 'ZIP',
              onTap: () => _export(context, service, strings),
            ),
            ListenableBuilder(
              listenable: service,
              builder: (context, _) => SettingRow(
                icon: Icons.article_outlined,
                title: strings.writeDiagnosticLogs,
                desc: strings.writeDiagnosticLogsHint,
                value: service.enabled,
                enabled: !service.busy,
                onChanged: (value) async {
                  try {
                    await service.setEnabled(value);
                  } catch (_) {
                    if (context.mounted) {
                      hintSnack(context, strings.diagnosticWriteFailed);
                    }
                  }
                },
              ),
            ),
            ListenableBuilder(
              listenable: service,
              builder: (context, _) => SettingRow(
                icon: Icons.bug_report_outlined,
                title: strings.captureCrashDumps,
                desc: strings.captureCrashDumpsHint,
                value: service.dumpEnabled,
                enabled: !service.busy,
                onChanged: (value) async {
                  try {
                    await service.setDumpEnabled(value);
                  } catch (_) {
                    if (context.mounted) {
                      hintSnack(context, strings.diagnosticWriteFailed);
                    }
                  }
                },
              ),
            ),
            SettingNavRow(
              icon: Icons.folder_open_outlined,
              title: strings.diagnosticDirectory,
              desc: strings.diagnosticDirectoryHint,
              value: strings.diagnosticOpen,
              onTap: () async {
                try {
                  final launcher = ref.read(desktopDirectoryLauncherProvider);
                  final directory = await service.logDirectory();
                  if (!context.mounted) return;
                  await launcher.open(
                    directory,
                    isCurrent: () => context.mounted,
                  );
                } catch (_) {
                  if (context.mounted) {
                    hintSnack(context, strings.diagnosticOpenFailed);
                  }
                }
              },
            ),
            SettingNavRow(
              icon: Icons.content_copy,
              title: strings.copyDiagnostics,
              desc: strings.copyDiagnosticsHint,
              value: strings.copy,
              onTap: () async {
                try {
                  final report = await _report(ref, service, strings);
                  if (!context.mounted) return;
                  await Clipboard.setData(ClipboardData(text: report));
                  if (context.mounted) {
                    hintSnack(context, strings.copied, icon: Icons.copy);
                  }
                } catch (_) {
                  if (context.mounted) {
                    hintSnack(context, strings.diagnosticCopyFailed);
                  }
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  // Read configuration locally. Names, URLs, account identifiers and secrets
  // have no place in the clipboard report; project each result before formatting.
  Future<String> _report(
    WidgetRef ref,
    WindowsDiagnostics service,
    AppLocalizations strings,
  ) async {
    final env = await ref.refresh(diagnosticEnvironmentProvider.future);
    String status(Object? value) => switch (value) {
      'bot' => 'Bot',
      'token' => 'NovelAI Token',
      'configured' => strings.diagnosticConfigured,
      'expired' => strings.diagnosticExpired,
      'unset' => strings.notSet,
      _ => strings.unknown,
    };
    final adapters = env['displayAdapters'] as List<String>?;
    return [
      '$kAppName $kAppVersion (build $kAppBuild)',
      '${strings.diagnosticTimestamp} = ${env['capturedUtc']}',
      '${strings.diagnosticOperatingSystem} = ${env['os']} (${env['abi']})',
      '${strings.diagnosticDisplayAdapters} = ${adapters == null || adapters.isEmpty ? strings.unknown : adapters.join(', ')}',
      '${strings.diagnosticAccountMode} = ${status(env['accountMode'])}',
      '${strings.diagnosticNaiAccount} = ${status(env['naiAccount'])}',
      '${strings.diagnosticBotSession} = ${status(env['botSession'])}',
      '${strings.diagnosticEnabledEndpoints} = ${env['enabledAiEndpoints'] ?? strings.unknown}',
      '${strings.diagnosticHttpProxy} = ${env['proxyEnabled'] == true ? strings.on : strings.off}',
      '${strings.writeDiagnosticLogs} = ${service.enabled ? strings.on : strings.off}',
      '${strings.recentSessionHistory} = ${service.recentEnabled ? strings.on : strings.off}',
    ].join('\n');
  }

  Future<void> _export(
    BuildContext context,
    WindowsDiagnostics service,
    AppLocalizations strings,
  ) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final current = await service.currentReport();
      final previous = await service.previousReports();
      if (!context.mounted) return;
      final incomplete = previous.where((s) => s.incomplete).toSet();
      final sessions = [
        ?current,
        ...incomplete,
        ...previous.where((s) => !incomplete.contains(s)),
      ];
      if (sessions.isEmpty) {
        hintSnack(context, strings.noPreviousSession);
        return;
      }
      final locale = MaterialLocalizations.of(context);
      final report = await showDialog<WindowsIncidentReport>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(strings.chooseIncidentSession),
          children: [
            for (final session in sessions)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, session),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(
                    session.isCurrent ? Icons.monitor : Icons.history,
                  ),
                  title: Text(
                    session.isCurrent
                        ? strings.currentDiagnosticSession
                        : incomplete.contains(session)
                        ? strings.incompleteDiagnosticSession
                        : strings.endedDiagnosticSession,
                  ),
                  subtitle: Text(
                    '${locale.formatMediumDate(session.start.toLocal())}  '
                    '${locale.formatTimeOfDay(TimeOfDay.fromDateTime(session.start.toLocal()))}  ·  PID ${session.processId}',
                  ),
                ),
              ),
          ],
        ),
      );
      if (!context.mounted || report == null) return;
      await exportDiagnosticSession(context, ref, service, report);
    } catch (_) {
      if (context.mounted) hintSnack(context, strings.incidentExportFailed);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
}

Future<void> exportDiagnosticSession(
  BuildContext context,
  WidgetRef ref,
  WindowsDiagnostics service,
  WindowsIncidentReport report,
) async {
  final strings = context.l10n;
  try {
    var includeDump = false;
    if (report.hasDump) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(strings.incidentDumpTitle),
          content: Text(strings.incidentDumpHint),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(strings.incidentWithDump),
            ),
            FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(strings.incidentTextOnly),
            ),
          ],
        ),
      );
      if (!context.mounted || choice == null) return;
      includeDump = choice;
    }
    final target = await FilePicker.platform.saveFile(
      dialogTitle: strings.exportIncidentReport,
      fileName: 'Plana-report-${report.id}.zip',
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (target == null || !context.mounted) return;
    final environment = report.isCurrent
        ? {
            ...await ref.refresh(diagnosticEnvironmentProvider.future),
            'briefHistory': service.recentEnabled,
            'detailedLogs': service.enabled,
          }
        : null;
    await report.export(
      File(target),
      includeDump: includeDump,
      currentEnvironment: environment,
    );
    if (context.mounted) hintSnack(context, strings.incidentExported);
  } catch (_) {
    if (context.mounted) hintSnack(context, strings.incidentExportFailed);
  }
}
