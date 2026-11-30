import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/ui/backup_dialog.dart';
import 'package:plana_app/core/ui/import_picker.dart';
import 'package:plana_app/l10n/l10n.dart';

void main() {
  const options = [
    ImportOption(
      key: 'tag',
      label: '灵感库',
      detail: '128 条',
      uploadBytes: 2 << 20,
      conflict: 14,
    ),
    ImportOption(
      key: 'vibe',
      label: 'Vibe',
      detail: '34 条',
      uploadBytes: 1 << 20,
      conflict: 2,
    ),
  ];
  Future<void> open(
    WidgetTester tester,
    CloudPickerAction? action, {
    bool desktop = true,
    int? free,
    List<ImportOption> choices = options,
    ValueChanged<Set<String>?>? result,
    bool largeText = false,
  }) async {
    final restore =
        action == CloudPickerAction.driveRestore ||
        action == CloudPickerAction.planaRestore;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [desktopModeProvider.overrideWithValue(desktop)],
        child: MaterialApp(
          theme: ThemeData(
            brightness: largeText ? Brightness.dark : Brightness.light,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(largeText ? 1.6 : 1)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                key: const Key('open'),
                onPressed: () async {
                  final picked = await showImportPicker(
                    context,
                    title: '选择内容',
                    options: choices,
                    cloudAction: action,
                    availableBytes: free,
                    mergeHint: restore,
                    notice: action == CloudPickerAction.driveOverwrite
                        ? l10nNow.driveReplaceHint
                        : action == CloudPickerAction.driveBackup
                        ? l10nNow.driveMergeHint
                        : null,
                  );
                  result?.call(picked);
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
  }

  Finder card(String key) => find.byKey(ValueKey('backup-option-$key'));

  for (final action in CloudPickerAction.values) {
    testWidgets(
      '$action opens centrally and only confirms the selected categories',
      (tester) async {
        Set<String>? result;
        await open(tester, action, result: (value) => result = value);
        final l = l10nNow,
            shell = tester.widget<BackupDialog>(find.byType(BackupDialog));
        final restore =
            action == CloudPickerAction.driveRestore ||
            action == CloudPickerAction.planaRestore;
        final danger = action == CloudPickerAction.driveOverwrite;
        expect(shell.width, 508);
        expect(shell.danger, danger);
        expect(
          shell.badge,
          danger
              ? l.backupReplaceWarning
              : [
                  CloudPickerAction.planaBackup,
                  CloudPickerAction.planaRestore,
                ].contains(action)
              ? l.cloudBackup
              : l.backupDriveName,
        );
        final paper = find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(Material),
            )
            .first;
        expect(tester.getRect(paper).center, const Offset(400, 300));
        expect(tester.getSize(paper).width, 508);
        final submit = find.widgetWithText(
          FilledButton,
          danger
              ? l.backupReplaceAction
              : restore
              ? l.backupRestoreAction
              : l.backupStartAction,
        );
        expect(submit, findsOneWidget);
        if (danger) {
          expect(find.text(l.backupCloudOnlyRemoved), findsOneWidget);
          expect(
            tester
                .widget<FilledButton>(submit)
                .style
                ?.backgroundColor
                ?.resolve({}),
            Theme.of(tester.element(submit)).colorScheme.error,
          );
        }
        if (action == CloudPickerAction.driveBackup) {
          expect(find.text(l.backupMergeTitle), findsOneWidget);
        }
        if (restore) {
          expect(find.text(l.mergeWithConflicts(16)), findsOneWidget);
        }
        await tester.tap(card('tag'));
        await tester.pumpAndSettle();
        expect(find.textContaining(l.backupSelection(1, 2)), findsOneWidget);
        expect(find.textContaining('1.0 MB'), findsOneWidget);
        if (restore) expect(find.text(l.mergeWithConflicts(2)), findsOneWidget);
        expect(result, isNull);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(result, {'vibe'});
      },
    );
  }

  testWidgets('combined quota and select-all follow the enabled cards', (
    tester,
  ) async {
    final l = l10nNow;
    await open(
      tester,
      CloudPickerAction.driveBackup,
      free: 2 << 20,
      choices: [
        ...options,
        const ImportOption(
          key: 'empty',
          label: 'empty',
          detail: '0',
          enabled: false,
        ),
      ],
    );
    final submit = find.widgetWithText(FilledButton, l.backupStartAction);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    expect(
      find.text(l.backupDriveRemaining('2.0 MB', '3.0 MB')),
      findsOneWidget,
    );
    await tester.tap(find.text(l.deselectAll));
    await tester.pumpAndSettle();
    expect(find.text(l.backupSelectOne), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(card('empty'));
    await tester.pumpAndSettle();
    expect(find.text(l.backupSelectOne), findsOneWidget);
    await tester.tap(find.text(l.selectAll));
    await tester.pumpAndSettle();
    expect(find.textContaining(l.backupSelection(2, 2)), findsOneWidget);
    await tester.tap(card('vibe'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    expect(find.text(l.backupDriveRemaining('2.0 MB', '3.0 MB')), findsNothing);
  });

  testWidgets(
    'overwrite is cancellable from outside in a short dark large-text window',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(440, 380));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var called = false;
      Set<String>? picked;
      await open(
        tester,
        CloudPickerAction.driveOverwrite,
        largeText: true,
        result: (value) {
          called = true;
          picked = value;
        },
      );
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(3, 4));
      await tester.pumpAndSettle();
      expect(called, isTrue);
      expect(picked, isNull);
      expect(find.byType(BackupDialog), findsNothing);
    },
  );

  testWidgets('mobile cloud and regular file import retain the bottom sheet', (
    tester,
  ) async {
    for (final (desktop, action) in [
      (false, CloudPickerAction.driveBackup),
      (true, null),
    ]) {
      await open(tester, action, desktop: desktop);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(BackupDialog), findsNothing);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
    }
  });
}
