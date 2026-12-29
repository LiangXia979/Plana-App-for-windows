import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/app_info.dart';
import '../../../core/auth/extended_access.dart';
import '../../../core/platform/desktop_directory.dart';
import '../../../l10n/l10n.dart';
import '../widgets/settings_ui.dart';
import 'manual_library.dart';
import 'manual_search.dart' show openManualLibrary;

class UserManualEntry extends StatefulWidget {
  const UserManualEntry({
    super.key,
    this.asButton = false,
    this.changelog = false,
    this.article,
    this.initialHeading,
    this.linkBuilder,
  });

  final bool asButton;
  final bool changelog;
  final ({String id, String title})? article;
  final String? initialHeading;
  final Widget Function(VoidCallback open)? linkBuilder;

  @override
  State<UserManualEntry> createState() => _UserManualEntryState();
}

class _UserManualEntryState extends State<UserManualEntry> {
  static const _host = MethodChannel('plana/user_manual');
  ManualLibrary? _library;
  bool _active = false;
  bool _saving = false;

  Future<void> _open() async {
    if (_active || !mounted) return;
    _active = true;
    _host.setMethodCallHandler(_handle);
    final dark = Theme.of(context).brightness == Brightness.dark;
    try {
      final support = await getApplicationSupportDirectory();
      final cache = await getApplicationCacheDirectory();
      final library = await openManualLibrary(
        Directory(p.join(support.path, 'user-manual')),
      );
      await library.prepare();
      if (!mounted) return;
      _library = library;
      await _host.invokeMethod<void>('open', [
        p.join(cache.path, 'manual-webview'),
        library.media.path,
        dark,
        ProviderScope.containerOf(
          context,
          listen: false,
        ).read(extendedAccessProvider),
      ]);
    } catch (e) {
      if (mounted && _active) await _failed(e.toString());
    }
  }

  Future<void> _close() async {
    if (!_active) return;
    _active = false;
    _host.setMethodCallHandler(null);
    final library = _library;
    _library = null;
    try {
      await _host.invokeMethod<void>('close');
    } finally {
      await library?.close();
    }
  }

  Future<void> _failed(String detail) async {
    await _close();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.userManual),
        content: SelectableText(
          '无法打开使用手册。请检查 Microsoft Edge WebView2 运行时及手册文件。\n\n$detail',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
  }

  Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'failed') {
      if (mounted && _active) unawaited(_failed(call.arguments.toString()));
      return null;
    }
    if (call.method != 'request') throw MissingPluginException();
    final message =
        jsonDecode(call.arguments as String) as Map<String, dynamic>;
    final library = _library!;
    Object? value;
    try {
      switch (message['method']) {
        case 'load':
          value = {
            ...await library.load(),
            'version': kAppVersion,
            if (widget.changelog)
              'initialPage': 'release-notes'
            else if (widget.article case final article?)
              'initialPage': article.id,
            if (widget.article != null && widget.initialHeading != null)
              'initialHeading': widget.initialHeading,
            'returnToGuide': widget.asButton,
          };
        case 'save':
          if (_saving) throw const FormatException('正在保存上一份修改。');
          _saving = true;
          try {
            value = await library.save(message['page'] as Map<String, dynamic>);
          } finally {
            _saving = false;
          }
        case 'media':
          final result = await FilePicker.platform.pickFiles(
            dialogTitle: '插入手册素材',
            type: FileType.custom,
            allowedExtensions: [...manualImageTypes, ...manualVideoTypes],
          );
          final path = result?.files.single.path;
          if (mounted && path != null) value = await library.stage(File(path));
        case 'discard':
          await library.discardStaged();
        case 'folder':
          await DesktopDirectoryLauncher().open(
            library.root,
            isCurrent: () => mounted,
          );
        case 'back':
          await _close();
        default:
          throw const FormatException('无法识别手册操作。');
      }
      return jsonEncode({'id': message['id'], 'value': value});
    } catch (e) {
      return jsonEncode({
        'id': message['id'],
        'error': e is FormatException ? e.message : e.toString(),
      });
    }
  }

  @override
  void dispose() {
    unawaited(_close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.linkBuilder?.call(_open) ??
      (widget.article != null
          ? TextButton.icon(
              onPressed: _open,
              icon: const Icon(Icons.menu_book_outlined, size: 16),
              label: Text(
                widget.article!.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            )
          : widget.asButton
          ? OutlinedButton.icon(
              onPressed: _open,
              icon: const Icon(Icons.auto_stories_outlined, size: 18),
              label: Text(context.l10n.guideBrowseManual),
            )
          : SettingsRow(
              icon: widget.changelog
                  ? Icons.history_outlined
                  : Icons.auto_stories_outlined,
              title: widget.changelog
                  ? context.l10n.windowsChangelog
                  : context.l10n.userManual,
              value: widget.changelog ? kAppVersion : null,
              onTap: _open,
            ));
}
