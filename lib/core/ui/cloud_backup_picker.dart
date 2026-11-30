part of 'import_picker.dart';

class _DesktopCloudPicker extends StatelessWidget {
  const _DesktopCloudPicker({
    required this.picker,
    required this.action,
    required this.selected,
    required this.totalConflict,
    required this.enabledCount,
    required this.onToggle,
    required this.onToggleAll,
  });
  final _ImportPicker picker;
  final CloudPickerAction action;
  final Set<String> selected;
  final int totalConflict, enabledCount;
  final ValueChanged<String> onToggle;
  final VoidCallback onToggleAll;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n, c = context.scheme;
    final danger = action == CloudPickerAction.driveOverwrite;
    final restore =
        action == CloudPickerAction.driveRestore ||
        action == CloudPickerAction.planaRestore;
    final plana =
        action == CloudPickerAction.planaRestore ||
        action == CloudPickerAction.planaBackup;
    final bytes = picker.options
        .where((o) => selected.contains(o.key))
        .fold(0, (n, o) => n + o.uploadBytes);
    final free = picker.availableBytes;
    final overQuota = free != null && bytes > free;
    final summary = selected.isEmpty
        ? l.backupSelectOne
        : [
            l.backupSelection(selected.length, enabledCount),
            if (bytes > 0) l.backupApproximate(fmtBytes(bytes)),
          ].join(' · ');
    final subtitle = switch (action) {
      CloudPickerAction.planaBackup => l.backupPlanaUploadHint,
      CloudPickerAction.planaRestore => l.backupPlanaRestoreHint,
      CloudPickerAction.driveBackup => l.backupDriveUploadHint,
      CloudPickerAction.driveRestore => l.backupDriveRestoreHint,
      CloudPickerAction.driveOverwrite => l.backupReplaceSubtitle,
    };
    return BackupDialog(
      width: 508,
      title: picker.title,
      subtitle: subtitle,
      badge: danger
          ? l.backupReplaceWarning
          : plana
          ? l.cloudBackup
          : l.backupDriveName,
      icon: danger
          ? Icons.warning_amber_rounded
          : restore
          ? Icons.cloud_download_outlined
          : Icons.cloud_upload_outlined,
      danger: danger,
      leadingAction: Text(
        summary,
        style: context.texts.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: c.onSurfaceVariant,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          style: danger
              ? FilledButton.styleFrom(
                  backgroundColor: c.error,
                  foregroundColor: c.onError,
                )
              : null,
          onPressed: selected.isEmpty || overQuota
              ? null
              : () => Navigator.pop(context, Set.of(selected)),
          child: Text(
            danger
                ? l.backupReplaceAction
                : restore
                ? l.backupRestoreAction
                : l.backupStartAction,
          ),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (picker.notice case final notice?) ...[
            BackupNotice(
              notice,
              danger: danger,
              title: danger
                  ? l.backupCloudOnlyRemoved
                  : action == CloudPickerAction.driveBackup
                  ? l.backupMergeTitle
                  : null,
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  l.backupChooseSections,
                  style: context.texts.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                onPressed: enabledCount == 0 ? null : onToggleAll,
                child: Text(
                  selected.length == enabledCount && enabledCount > 0
                      ? l.deselectAll
                      : l.selectAll,
                ),
              ),
            ],
          ),
          for (final (i, o) in picker.options.indexed) ...[
            if (i > 0) const SizedBox(height: 9),
            _CloudOptionCard(
              option: o,
              selected: selected.contains(o.key),
              danger: danger,
              onTap: o.enabled ? () => onToggle(o.key) : null,
            ),
          ],
          if (picker.mergeHint || overQuota) ...[
            const SizedBox(height: 12),
            BackupPanel(
              danger: overQuota || totalConflict > 0,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5, right: 8),
                    child: Icon(
                      Icons.circle,
                      size: 7,
                      color: overQuota || totalConflict > 0
                          ? c.error
                          : c.primary,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      overQuota
                          ? l.backupDriveRemaining(
                              fmtBytes(free),
                              fmtBytes(bytes),
                            )
                          : totalConflict > 0
                          ? l.mergeWithConflicts(totalConflict)
                          : l.mergeNoLoss,
                      style: context.texts.bodySmall?.copyWith(
                        color: overQuota || totalConflict > 0
                            ? c.error
                            : c.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CloudOptionCard extends StatelessWidget {
  const _CloudOptionCard({
    required this.option,
    required this.selected,
    required this.danger,
    required this.onTap,
  });
  final ImportOption option;
  final bool selected, danger;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.scheme, l = context.l10n;
    final o = option, accent = danger ? c.error : c.primary;
    final facts = [
      ?o.size,
      ?o.note,
      if (danger) l.backupWillReplace,
    ].join(' · ');
    final warn = [
      if (o.conflict > 0) l.overwriteConflicts(o.conflict),
      ?o.warning,
    ].join(' · ');
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(
        width: selected ? 1.5 : 1,
        color: selected ? accent : c.outlineVariant,
      ),
    );
    return Semantics(
      key: ValueKey('backup-option-${o.key}'),
      checked: selected,
      enabled: o.enabled,
      child: Material(
        shape: shape,
        clipBehavior: Clip.antiAlias,
        color: selected
            ? Color.alphaBlend(
                accent.withValues(alpha: .09),
                c.surfaceContainerLowest,
              )
            : c.surfaceContainerLowest,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 18,
                  height: 18,
                  margin: const EdgeInsets.only(top: 2),
                  decoration: BoxDecoration(
                    color: selected ? accent : c.surfaceContainerLowest,
                    border: Border.all(
                      color: selected ? accent : c.outlineVariant,
                      width: 1.5,
                    ),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check,
                          size: 14,
                          color: danger ? c.onError : c.onPrimary,
                        )
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text.rich(
                            TextSpan(
                              children: [
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 7),
                                    child: Icon(
                                      o.key == 'vibe'
                                          ? Icons.palette_outlined
                                          : Icons.lightbulb_outline,
                                      size: 16,
                                      color: o.enabled ? accent : c.outline,
                                    ),
                                  ),
                                ),
                                TextSpan(text: o.label),
                              ],
                            ),
                            style: context.texts.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: o.enabled ? c.onSurface : c.outline,
                            ),
                          ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: selected
                                  ? c.surfaceContainerLowest
                                  : c.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              child: Text(
                                o.detail,
                                style: mono(
                                  context,
                                  size: 12,
                                  color: o.enabled ? c.onSurface : c.outline,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (facts.isNotEmpty || warn.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: facts),
                                if (facts.isNotEmpty && warn.isNotEmpty)
                                  const TextSpan(text: ' · '),
                                if (warn.isNotEmpty)
                                  TextSpan(
                                    text: warn,
                                    style: TextStyle(
                                      color: c.error,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              ],
                            ),
                            style: context.texts.bodySmall?.copyWith(
                              height: 1.45,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
