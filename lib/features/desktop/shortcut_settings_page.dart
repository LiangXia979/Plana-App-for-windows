import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/settings_scaffold.dart';
import '../../l10n/l10n.dart';
import '../profile/manual/manual_search.dart';
import '../profile/manual/user_manual_entry.dart';
import '../profile/widgets/settings_anchor.dart';
import '../profile/widgets/settings_ui.dart';
import 'desktop_shortcuts.dart';

class ShortcutSettingsPage extends ConsumerWidget {
  const ShortcutSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keys = ref.watch(desktopShortcutsProvider);
    final l = context.l10n;
    Future<void> save(DesktopShortcuts next) async {
      try {
        await ref.read(desktopShortcutsProvider.notifier).save(next);
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(l.saveFailed)));
        }
      }
    }

    Future<void> edit(DesktopCommand action) async {
      final next = await showDialog<DesktopShortcuts>(
        context: context,
        builder: (_) => _Recorder(action: action, keys: keys),
      );
      if (next != null && context.mounted) await save(next);
    }

    Widget row(DesktopCommand action) {
      final icon = switch (action) {
        DesktopCommand.generate => Icons.auto_awesome_outlined,
        DesktopCommand.create => Icons.add_box_outlined,
        DesktopCommand.rename => Icons.drive_file_rename_outline,
        DesktopCommand.delete => Icons.delete_outline,
        DesktopCommand.assistant => Icons.chat_bubble_outline,
        DesktopCommand.inspiration => Icons.lightbulb_outline,
        DesktopCommand.search => Icons.search,
      };
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(
          children: [
            Icon(icon, size: 20, color: context.scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                action.label(l),
                style: SettingsRowTextTheme.titleStyle(context),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: 174,
                  child: OutlinedButton(
                    key: ValueKey('shortcut-${action.name}'),
                    onPressed: () => edit(action),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                    ),
                    child: Text(switch (keys[action]) {
                      null => l.shortcutUnbound,
                      final key => shortcutLabel(key),
                    }, textAlign: TextAlign.center),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: l.resetSettings,
              icon: const Icon(Icons.restore, size: 19),
              onPressed: !keys.changed(action)
                  ? null
                  : () {
                      final other = keys.conflict(action, action.standard);
                      if (other != null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(l.shortcutConflict(other.label(l))),
                          ),
                        );
                        return;
                      }
                      save(keys.replace(action, action.standard));
                    },
            ),
          ],
        ),
      );
    }

    return SettingsScaffold(
      appBar: AppBar(title: Text(l.desktopShortcuts)),
      body: SettingsList(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
          const SettingsPageHeader(),
          SettingsLabel(l.tabCreate),
          SettingsCard(
            children: [
              for (final command in DesktopCommand.values)
                if (command != DesktopCommand.search) row(command),
            ],
          ),
          const SizedBox(height: 16),
          SettingsLabel(l.tabProfile),
          SettingsCard(children: [row(DesktopCommand.search)]),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: keys.isDefault
                  ? null
                  : () => save(const DesktopShortcuts()),
              icon: const Icon(Icons.settings_backup_restore, size: 18),
              label: Text(l.shortcutRestoreAll),
            ),
          ),
          const SizedBox(height: 8),
          SettingsCard(
            children: [
              SettingsRow(
                key: const ValueKey('fixed-shortcuts'),
                icon: Icons.keyboard_alt_outlined,
                title: l.shortcutFixed,
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => const _ShortcutReference(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ShortcutReference extends ConsumerStatefulWidget {
  const _ShortcutReference();

  @override
  ConsumerState<_ShortcutReference> createState() => _ShortcutReferenceState();
}

class _ShortcutReferenceState extends ConsumerState<_ShortcutReference> {
  final _search = TextEditingController();
  String _scope = '';
  // Keep the same entry in view when resizing changes the page size.
  int _anchor = 0;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _normalize(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[\s+＋]+'), '');

  void _resetPage() => setState(() => _anchor = 0);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = context.scheme;
    final reference = ref.watch(fixedShortcutsProvider);
    final rows = reference.value ?? const <FixedShortcut>[];
    final scopes = {for (final row in rows) row.scope};
    final query = _normalize(_search.text);
    final matches = rows
        .where(
          (row) =>
              (_scope.isEmpty || row.scope == _scope) &&
              [
                row.keys,
                row.action,
                row.scope,
              ].any((text) => _normalize(text).contains(query)),
        )
        .toList();
    final narrow = MediaQuery.sizeOf(context).width < 520;
    final pad = narrow ? 10.0 : 18.0;
    final border = BorderSide(
      color: scheme.outlineVariant.withValues(alpha: .8),
    );
    final field = InputDecoration(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: border,
      ),
    );
    return Dialog(
      key: const ValueKey('fixed-shortcut-dialog'),
      insetPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: border,
      ),
      backgroundColor: scheme.surface,
      child: SizedBox(
        width: 620,
        height: 640,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 12, 10, 12),
              child: Row(
                children: [
                  if (!narrow) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.keyboard_alt_outlined,
                        color: scheme.onPrimaryContainer,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l.shortcutFixed,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.texts.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 17,
                          ),
                        ),
                        if (!narrow)
                          Text(
                            l.shortcutFixedHint,
                            style: context.texts.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const CloseButton(),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ColoredBox(
                color: scheme.surfaceContainer,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: pad, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const ValueKey('fixed-shortcut-search'),
                        autofocus: true,
                        controller: _search,
                        decoration: field.copyWith(
                          hintText: l.shortcutFind,
                          prefixIcon: const Icon(Icons.search, size: 19),
                          suffixIcon: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: l.desktopClearSearch,
                                  onPressed: () {
                                    _search.clear();
                                    _resetPage();
                                  },
                                  icon: const Icon(Icons.close, size: 17),
                                ),
                        ),
                        onChanged: (_) => _resetPage(),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('fixed-shortcut-scope'),
                        initialValue: _scope,
                        isExpanded: true,
                        menuMaxHeight: 340,
                        icon: const Icon(Icons.expand_more),
                        decoration: field.copyWith(
                          prefixIcon: const Icon(
                            Icons.layers_outlined,
                            size: 19,
                          ),
                        ),
                        items: [
                          for (final scope in ['', ...scopes])
                            DropdownMenuItem(
                              value: scope,
                              child: Text(
                                scope.isEmpty ? l.shortcutAllScopes : scope,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.texts.bodyMedium,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          _scope = value ?? '';
                          _resetPage();
                        },
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: Material(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                            side: border,
                          ),
                          clipBehavior: Clip.antiAlias,
                          color: scheme.surfaceContainerLow,
                          child: reference.when(
                            loading: () => const Center(
                              child: CircularProgressIndicator(),
                            ),
                            error: (_, _) =>
                                Center(child: Text(l.backupReadFailed)),
                            data: (_) => matches.isEmpty
                                ? Center(child: Text(l.shortcutNotFound))
                                : _results(matches),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: UserManualEntry(
                        article: (id: 'shortcuts', title: l.userManual),
                        initialHeading: 'global-keys',
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l.close),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _results(List<FixedShortcut> matches) => LayoutBuilder(
    builder: (context, box) {
      // Size each page to the available space. Wrapped rows can still scroll.
      final perPage =
          ((box.maxHeight - 58) /
                  (14 + MediaQuery.textScalerOf(context).scale(37)))
              .floor()
              .clamp(1, 8);
      final start = _anchor.clamp(0, matches.length - 1) ~/ perPage * perPage;
      final end = (start + perPage).clamp(0, matches.length);
      final labels = MaterialLocalizations.of(context);
      return Column(
        children: [
          Expanded(
            child: ListView.builder(
              key: ValueKey((_scope, _search.text, start)),
              primary: false,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: end - start,
              itemBuilder: (context, i) {
                final row = matches[start + i];
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              row.action,
                              style: SettingsRowTextTheme.titleStyle(context),
                            ),
                            Text(
                              row.scope,
                              style: SettingsRowTextTheme.subtitleStyle(
                                context,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            row.keys,
                            style: context.texts.bodyMedium,
                            textAlign: TextAlign.end,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1),
          ColoredBox(
            color: context.scheme.surface,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.l10n.itemsCount(matches.length),
                      style: context.texts.bodySmall,
                    ),
                  ),
                  Text(
                    '${start + 1}–$end / ${matches.length}',
                    style: context.texts.bodySmall,
                  ),
                  IconButton(
                    key: const ValueKey('fixed-shortcut-prev'),
                    tooltip: labels.previousPageTooltip,
                    onPressed: start == 0
                        ? null
                        : () => setState(() => _anchor = start - perPage),
                    icon: const Icon(Icons.chevron_left, size: 20),
                  ),
                  IconButton(
                    key: const ValueKey('fixed-shortcut-next'),
                    tooltip: labels.nextPageTooltip,
                    onPressed: end == matches.length
                        ? null
                        : () => setState(() => _anchor = end),
                    icon: const Icon(Icons.chevron_right, size: 20),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _Recorder extends StatefulWidget {
  const _Recorder({required this.action, required this.keys});
  final DesktopCommand action;
  final DesktopShortcuts keys;
  @override
  State<_Recorder> createState() => _RecorderState();
}

class _RecorderState extends State<_Recorder> {
  SingleActivator? candidate;
  String? error;

  KeyEventResult _record(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.pop(context);
      return KeyEventResult.handled;
    }
    if (LogicalKeyboardKey.collapseSynonyms({key}).any(
      {
        LogicalKeyboardKey.control,
        LogicalKeyboardKey.shift,
        LogicalKeyboardKey.alt,
        LogicalKeyboardKey.meta,
      }.contains,
    )) {
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    final next = SingleActivator(
      key,
      control: keyboard.isControlPressed,
      shift: keyboard.isShiftPressed,
      alt: keyboard.isAltPressed,
      meta: keyboard.isMetaPressed,
      includeRepeats: false,
    );
    final conflict = widget.keys.conflict(widget.action, next);
    final l = context.l10n;
    setState(() {
      candidate = next;
      error = !allowedShortcut(next)
          ? l.shortcutInvalid
          : conflict == null
          ? null
          : l.shortcutConflict(conflict.label(l));
    });
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(widget.action.label(l)),
      scrollable: true,
      content: Focus(
        autofocus: true,
        onKeyEvent: _record,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.shortcutRecord),
            const SizedBox(height: 14),
            Center(
              child: Chip(
                label: Text(
                  candidate == null ? '…' : shortcutLabel(candidate!),
                ),
              ),
            ),
            if (error != null)
              Text(error!, style: TextStyle(color: context.scheme.error)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.pop(context, widget.keys.replace(widget.action, null)),
          child: Text(l.shortcutUnbind),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: candidate == null || error != null
              ? null
              : () => Navigator.pop(
                  context,
                  widget.keys.replace(widget.action, candidate),
                ),
          child: Text(l.save),
        ),
      ],
    );
  }
}
