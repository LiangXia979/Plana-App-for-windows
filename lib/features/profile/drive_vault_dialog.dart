import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/net/google_drive.dart';
import '../../core/ui/backup_dialog.dart';
import '../../core/util/document_save.dart';
import '../../core/util/file_read.dart';
import '../../l10n/l10n.dart';
import '../generate/widgets/common.dart' show DashedBorderPainter;
import 'drive_crypto.dart';
import 'drive_vault.dart';

part 'drive_vault_fields.dart';

enum _Step {
  loading,
  create,
  code,
  unlock,
  manage,
  change,
  missing,
  recover,
  compatible,
  error,
}

class DriveVaultDialog extends StatefulWidget {
  const DriveVaultDialog({
    super.key,
    required this.repository,
    required this.settings,
    required this.scope,
    this.onWriting,
  });

  final DriveVaultRepository repository;
  final DriveVaultSettings settings;
  final String scope;
  final ValueChanged<Future<void>?>? onWriting;

  static Future<bool> show(
    BuildContext context, {
    required DriveVaultRepository repository,
    required DriveVaultSettings settings,
    required String scope,
  }) async {
    Future<void>? writing;
    try {
      final changed = await showDialog<bool>(
        context: context,
        builder: (_) => DriveVaultDialog(
          repository: repository,
          settings: settings,
          scope: scope,
          onWriting: (pending) => writing = pending,
        ),
      );
      // Closing the UI releases focus immediately. A confirmed write owns its
      // client until the cloud envelope and this device's key agree.
      final pending = writing;
      if (pending != null) {
        await pending;
        return true;
      }
      return changed == true;
    } finally {
      repository.drive.close();
    }
  }

  @override
  State<DriveVaultDialog> createState() => _DriveVaultDialogState();
}

class _DriveVaultDialogState extends State<DriveVaultDialog> {
  final _credential = TextEditingController();
  final _password = TextEditingController(), _repeat = TextEditingController();
  _Step _step = _Step.loading, _landing = _Step.loading;
  bool _busy = true,
      _dismissed = false,
      _useCode = false,
      _savedCode = false,
      _savedFile = false;
  String? _error, _loadError, _offlineName;
  DriveFile? _file;
  DriveVaultHeader? _offline;
  ({DriveVaultKey key, DriveVaultHeader header, String code})? _created;

  bool get _visible => mounted && !_dismissed;
  bool get _enabled => widget.settings.selected(widget.scope) != null;
  bool get _validPassword =>
      _password.text.runes.length >= 12 && _password.text == _repeat.text;
  bool get _validCode =>
      DriveVaultHeader.recoveryDigits(_credential.text) != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _credential.dispose();
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final repo = widget.repository,
        settings = widget.settings,
        scope = widget.scope;
    _Step next;
    String? error;
    try {
      final selected = await settings.active(scope);
      if (!_visible) return;
      _file = await repo.discover(selected);
      if (!_visible) return;
      next = _file == null ? _Step.create : _Step.unlock;
      if (selected != null && _file != null) {
        final header = await repo.read(_file!);
        try {
          await header.verify(await settings.keyFor(scope, selected));
          next = _Step.manage;
        } on VaultProblem catch (e) {
          if (e != VaultProblem.locked) rethrow;
        }
      }
    } catch (e) {
      next = e == VaultProblem.missing ? _Step.missing : _Step.error;
      if (next == _Step.error) {
        error = e is DriveException || e is VaultProblem
            ? vaultErrorText(e)
            : l10nNow.backupCloudReadFailed;
      }
    }
    if (_visible) {
      setState(() {
        _landing = _step = next;
        _loadError = error;
        _busy = false;
      });
    }
  }

  void _go(_Step step) => setState(() {
    _step = step;
    _error = null;
    _useCode = _savedFile = _savedCode = false;
    _offline = null;
    _offlineName = null;
    if (step != _Step.code) _created = null;
    _credential.clear();
    _password.clear();
    _repeat.clear();
  });

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !_visible) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (_visible) setState(() => _error = vaultErrorText(e));
    } finally {
      if (_visible) setState(() => _busy = false);
    }
  }

  Future<void> _commit(Future<void> Function() write) async {
    if (!_visible) return;
    final report = widget.onWriting;
    final pending = write();
    report?.call(pending);
    try {
      await pending;
      if (mounted && !_dismissed) Navigator.of(context).pop(true);
    } finally {
      if (_visible) report?.call(null);
    }
  }

  Future<void> _saveRecovery() async {
    final repo = widget.repository,
        settings = widget.settings,
        scope = widget.scope;
    final created = _created;
    final header = created?.header ?? await repo.read(_file!);
    if (created == null) {
      await header.verify(await settings.keyFor(scope, header.id));
    }
    if (!_visible) return;
    final dir = await Directory.systemTemp.createTemp('plana-recovery-');
    final file = File('${dir.path}/recovery.json');
    try {
      await file.writeAsBytes(header.encode(recoveryOnly: true), flush: true);
      if (!_visible) return;
      final saved = await saveFileAs(
        file,
        fileName: 'plana-recovery-${header.id}.json',
        mime: 'application/json',
      );
      if (_visible && saved != null) setState(() => _savedFile = true);
    } finally {
      if (await file.exists()) await file.delete();
      await dir.delete();
    }
  }

  Future<void> _chooseRecovery() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final file = result?.files.singleOrNull;
    if (!_visible || file == null) return;
    setState(() {
      _offline = null;
      _offlineName = null;
    });
    if (file.size > DriveVaultHeader.maxBytes) throw VaultProblem.invalid;
    final header = DriveVaultHeader.parse(
      await readPickedBytes(file),
      recoveryOnly: true,
    );
    if (_visible) {
      setState(() {
        _offline = header;
        _offlineName = file.name;
      });
    }
  }

  bool get _canSubmit => switch (_step) {
    _Step.create => _validPassword,
    _Step.code => _savedCode,
    _Step.unlock => _useCode ? _validCode : _credential.text.isNotEmpty,
    _Step.change =>
      _validPassword && (_useCode ? _validCode : _credential.text.isNotEmpty),
    _Step.recover => _validPassword && _validCode && _offline != null,
    _Step.compatible => true,
    _ => false,
  };

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final repo = widget.repository,
        settings = widget.settings,
        scope = widget.scope;
    final password = _password.text,
        credential = _credential.text,
        useCode = _useCode;
    switch (_step) {
      case _Step.create:
        final created = await DriveVaultHeader.create(password);
        if (!_visible) return;
        _created = created;
        _go(_Step.code);
      case _Step.code:
        final created = _created!;
        await _commit(() async {
          await repo.create(created.header);
          await settings.enable(scope, created.key);
        });
      case _Step.unlock:
      case _Step.change:
        final change = _step == _Step.change, file = _file!;
        final header = await repo.read(file);
        if (!_visible) return;
        final key = await header.unlock(credential, recovery: useCode);
        await _commit(() async {
          if (change) await repo.replacePassword(file, header, key, password);
          await settings.enable(scope, key);
        });
      case _Step.recover:
        final offline = _offline!;
        final key = await offline.unlock(credential, recovery: true);
        await _commit(() async {
          await repo.recover(offline, key, password);
          await settings.enable(scope, key);
        });
      case _Step.compatible:
        await _commit(() => settings.disable(scope));
      default:
        return;
    }
  }

  void _typed(String _) => setState(() => _error = null);
  void _close() => Navigator.of(context).pop();
  void _back() => _go(_landing);

  Widget _passwordFields() {
    final l = context.l10n, count = _password.text.runes.length;
    final matches = _repeat.text == _password.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _VaultField(
          key: ValueKey((_step, 'password')),
          controller: _password,
          label: _step == _Step.create
              ? l.vaultSetupPassword
              : l.vaultNewPassword,
          hint: l.vaultPasswordHint,
          badge: '$count / 12',
          enabled: !_busy,
          onChanged: _typed,
        ),
        const SizedBox(height: 12),
        _VaultField(
          key: ValueKey((_step, 'repeat')),
          controller: _repeat,
          label: _step == _Step.create ? l.vaultSetupRepeat : l.vaultRepeat,
          hint: l.vaultRepeatHint,
          enabled: !_busy,
          onChanged: _typed,
        ),
        if (_repeat.text.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              matches ? l.vaultMatch : l.vaultMismatch,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: matches
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.error,
              ),
            ),
          ),
      ],
    );
  }

  Widget _credentialField({required bool code}) {
    final l = context.l10n;
    return _VaultField(
      key: ValueKey((_step, code)),
      controller: _credential,
      label: code ? l.vaultCode : l.vaultPassword,
      hint: code ? l.vaultCodeHint : null,
      enabled: !_busy,
      onChanged: _typed,
    );
  }

  List<Widget> _content() {
    final l = context.l10n;
    switch (_step) {
      case _Step.loading:
        return [Text(l.desktopLoading)];
      case _Step.missing:
        final explanation = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l.vaultNoFile,
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(
              l.vaultSwitchHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
        final compatible = TextButton(
          onPressed: _enabled ? () => _go(_Step.compatible) : _close,
          child: Text(_enabled ? l.vaultSwitch : l.vaultContinueCompatible),
        );
        return [
          BackupNotice(
            l.vaultMissingBody,
            title: l.vaultMissingTitle,
            danger: true,
          ),
          BackupPanel(
            child: LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth <
                    MediaQuery.textScalerOf(context).scale(340)) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [explanation, compatible],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: explanation),
                    const SizedBox(width: 8),
                    compatible,
                  ],
                );
              },
            ),
          ),
        ];
      case _Step.create:
        return [
          BackupNotice(l.vaultFirstBody, title: l.vaultFirstTitle),
          _passwordFields(),
        ];
      case _Step.recover:
        return [
          _VaultSection(
            number: 1,
            title: l.vaultRecoveryStep,
            children: [
              _RecoveryFileTile(
                name: _offlineName,
                onTap: _busy ? null : () => _run(_chooseRecovery),
              ),
              _credentialField(code: true),
            ],
          ),
          _VaultSection(
            number: 2,
            title: l.vaultNewPassStep,
            children: [_passwordFields()],
          ),
        ];
      case _Step.code:
        return [
          BackupNotice(l.vaultKeepCode),
          SelectableText(
            _created!.code,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          _saveButton(),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.vaultSavedCode),
            value: _savedCode,
            onChanged: _busy
                ? null
                : (v) => setState(() => _savedCode = v == true),
          ),
        ];
      case _Step.unlock:
      case _Step.change:
        return [
          BackupNotice(
            _step == _Step.change ? l.vaultChangeHint : l.vaultIntro,
          ),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(l.vaultPassword)),
              ButtonSegment(value: true, label: Text(l.vaultCode)),
            ],
            selected: {_useCode},
            onSelectionChanged: _busy
                ? null
                : (v) => setState(() {
                    _useCode = v.first;
                    _credential.clear();
                    _error = null;
                  }),
          ),
          _credentialField(code: _useCode),
          if (_step == _Step.change) _passwordFields() else _managementLinks(),
        ];
      case _Step.manage:
        return [
          BackupNotice(l.vaultDeviceHint, title: l.vaultOn),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _go(_Step.change),
            icon: const Icon(Icons.key),
            label: Text(l.vaultChange),
          ),
          _saveButton(),
          _managementLinks(),
        ];
      case _Step.compatible:
        return [BackupNotice(l.vaultSwitchHint, title: l.vaultSwitch)];
      case _Step.error:
        return [
          BackupNotice(_loadError!, danger: true),
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () {
                    setState(() {
                      _busy = true;
                      _step = _Step.loading;
                    });
                    _load();
                  },
            icon: const Icon(Icons.refresh),
            label: Text(l.retry),
          ),
          _managementLinks(),
        ];
    }
  }

  Widget _saveButton() {
    final l = context.l10n;
    return OutlinedButton.icon(
      onPressed: _busy ? null : () => _run(_saveRecovery),
      icon: Icon(_savedFile ? Icons.check : Icons.save_alt),
      label: Text(_savedFile ? l.vaultSavedRecovery : l.vaultSaveRecovery),
    );
  }

  Widget _managementLinks() {
    final l = context.l10n;
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        TextButton(
          onPressed: _busy ? null : () => _go(_Step.recover),
          child: Text(l.vaultRecover),
        ),
        if (_enabled)
          TextButton(
            onPressed: _busy ? null : () => _go(_Step.compatible),
            child: Text(l.vaultSwitch),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final (title, subtitle, badge) = switch (_step) {
      _Step.create => (
        l.vaultSetupTitle,
        l.vaultSetupSubtitle,
        l.vaultFirstSetup,
      ),
      _Step.missing => (
        l.vaultTitle,
        l.vaultMissingSubtitle,
        l.vaultMissingBadge,
      ),
      _Step.recover => (l.vaultRecoverTitle, l.vaultRecoverSubtitle, null),
      _Step.change => (l.vaultChange, null, null),
      _Step.code => (l.vaultCode, null, null),
      _Step.unlock => (l.vaultUnlock, null, null),
      _ => (l.vaultTitle, null, null),
    };
    final submit = switch (_step) {
      _Step.create => l.vaultSetupAction,
      _Step.code => l.vaultEnable,
      _Step.unlock => l.vaultUnlock,
      _Step.change => l.vaultChange,
      _Step.recover => l.vaultResetAction,
      _Step.compatible => l.vaultSwitch,
      _ => null,
    };
    final subpage = {
      _Step.recover,
      _Step.change,
      _Step.compatible,
      _Step.code,
    }.contains(_step);
    final close = TextButton(
      onPressed: _close,
      child: Text(submit == null ? l.close : l.cancel),
    );
    final body = _content();
    return PopScope<bool>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _dismissed = true;
      },
      child: BackupDialog(
        title: title,
        subtitle: subtitle,
        badge: badge,
        icon: _step == _Step.missing
            ? Icons.gpp_maybe_outlined
            : Icons.lock_outline,
        danger: _step == _Step.missing,
        onBack: subpage && !_busy ? _back : null,
        leadingAction: subpage
            ? TextButton(
                onPressed: _busy ? null : _back,
                child: Text(l.desktopBack),
              )
            : close,
        actions: [
          if (subpage) close,
          if (_step == _Step.missing)
            FilledButton.icon(
              onPressed: () => _go(_Step.recover),
              icon: const Icon(Icons.folder_open_outlined, size: 17),
              label: Text(l.vaultRecover),
            ),
          if (submit != null)
            FilledButton(
              style: FilledButton.styleFrom(
                disabledBackgroundColor: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: .36),
                disabledForegroundColor: Theme.of(
                  context,
                ).colorScheme.onPrimary,
              ),
              onPressed: !_busy && _canSubmit ? () => _run(_submit) : null,
              child: Text(submit),
            ),
        ],
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: LinearProgressIndicator(),
              ),
            for (final (index, child) in body.indexed) ...[
              if (index > 0) const SizedBox(height: 14),
              child,
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: BackupNotice(_error!, danger: true),
              ),
          ],
        ),
      ),
    );
  }
}
