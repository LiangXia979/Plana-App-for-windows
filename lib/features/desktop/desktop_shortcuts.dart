import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import '../../l10n/l10n.dart';

const desktopShortcutsKey = 'desktop_shortcuts';

enum DesktopCommand {
  generate(LogicalKeyboardKey.enter, control: true),
  create(LogicalKeyboardKey.keyN, control: true, shift: true),
  rename(LogicalKeyboardKey.f2),
  delete(LogicalKeyboardKey.keyD, control: true),
  assistant(LogicalKeyboardKey.keyA, alt: true),
  inspiration(LogicalKeyboardKey.keyI, alt: true),
  search(LogicalKeyboardKey.keyK, control: true);

  const DesktopCommand(
    this.key, {
    this.control = false,
    this.shift = false,
    this.alt = false,
  });
  final LogicalKeyboardKey key;
  final bool control, shift, alt;

  SingleActivator get standard => SingleActivator(
    key,
    control: control,
    shift: shift,
    alt: alt,
    includeRepeats: false,
  );

  String label(AppLocalizations l) => switch (this) {
    generate => l.generate,
    create => l.newCanvas,
    rename => l.renameCanvas,
    delete => l.desktopDeleteCurrentCanvas,
    assistant => l.aiAssistant,
    inspiration => l.tabInspiration,
    search => l.profileSearch,
  };
}

String shortcutLabel(SingleActivator key) => [
  if (key.control) 'Ctrl',
  if (key.alt) 'Alt',
  if (key.shift) 'Shift',
  key.trigger.keyLabel,
].join('+');

/// Never bind a typing key alone, AltGr, system keys or common editor actions.
bool allowedShortcut(SingleActivator key) {
  if (key.meta || (key.control && key.alt)) return false;
  final trigger = key.trigger;
  if (trigger == LogicalKeyboardKey.f11 &&
      !key.control &&
      !key.shift &&
      !key.alt) {
    return false;
  }
  if (trigger.keyId >= LogicalKeyboardKey.f1.keyId &&
      trigger.keyId <= LogicalKeyboardKey.f12.keyId) {
    return !(key.alt && trigger == LogicalKeyboardKey.f4) &&
        !(key.control && trigger == LogicalKeyboardKey.f4);
  }
  if (trigger == LogicalKeyboardKey.enter) return key.control && !key.shift;
  if (!key.control && !key.alt) return false;
  final label = trigger.keyLabel;
  if (!RegExp(r'^[A-Z0-9]$').hasMatch(label)) return false;
  return !key.control || !'ACVXYZSFW'.contains(label);
}

class DesktopShortcuts {
  const DesktopShortcuts([this._overrides = const {}]);
  final Map<DesktopCommand, SingleActivator?> _overrides;

  bool changed(DesktopCommand action) => _overrides.containsKey(action);
  bool get isDefault => _overrides.isEmpty;
  SingleActivator? operator [](DesktopCommand action) =>
      changed(action) ? _overrides[action] : action.standard;

  // SingleActivator uses identity equality. Compare key + modifiers instead.
  DesktopCommand? conflict(DesktopCommand action, SingleActivator key) {
    for (final other in DesktopCommand.values) {
      final current = this[other];
      if (other != action &&
          current != null &&
          shortcutLabel(current) == shortcutLabel(key)) {
        return other;
      }
    }
    return null;
  }

  DesktopShortcuts replace(DesktopCommand action, SingleActivator? key) {
    if (key != null &&
        (!allowedShortcut(key) || conflict(action, key) != null)) {
      throw ArgumentError('Invalid or duplicate shortcut');
    }
    final next = {..._overrides, action: key};
    if (key != null && shortcutLabel(key) == shortcutLabel(action.standard)) {
      next.remove(action);
    }
    return DesktopShortcuts(next);
  }

  Map<SingleActivator, VoidCallback> bindings(
    Map<DesktopCommand, VoidCallback> commands,
  ) => {for (final entry in commands.entries) ?this[entry.key]: entry.value};

  String encode() => jsonEncode({
    for (final entry in _overrides.entries)
      entry.key.name: switch (entry.value) {
        null => null,
        final k => [k.trigger.keyId, k.control, k.alt, k.shift],
      },
  });

  static DesktopShortcuts decode(String? raw) {
    if (raw == null) return const DesktopShortcuts();
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const DesktopShortcuts();
      final overrides = <DesktopCommand, SingleActivator?>{};
      for (final action in DesktopCommand.values) {
        if (!data.containsKey(action.name)) continue;
        final value = data[action.name];
        if (value == null) {
          overrides[action] = null;
        } else if (value case [int id, bool ctrl, bool alt, bool shift]) {
          final trigger = LogicalKeyboardKey.findKeyByKeyId(id);
          if (trigger == null) continue;
          final key = SingleActivator(
            trigger,
            control: ctrl,
            alt: alt,
            shift: shift,
            includeRepeats: false,
          );
          if (allowedShortcut(key) &&
              shortcutLabel(key) != shortcutLabel(action.standard)) {
            overrides[action] = key;
          }
        }
      }
      // Validate the entire map after decoding so swaps survive a restart.
      final result = DesktopShortcuts(overrides);
      final used = <String>{};
      for (final action in DesktopCommand.values) {
        final key = result[action];
        if (key != null && !used.add(shortcutLabel(key))) {
          return const DesktopShortcuts();
        }
      }
      return result;
    } on FormatException {
      return const DesktopShortcuts();
    }
  }
}

final desktopShortcutsProvider =
    NotifierProvider<DesktopShortcutsNotifier, DesktopShortcuts>(
      DesktopShortcutsNotifier.new,
    );

class DesktopShortcutsNotifier extends Notifier<DesktopShortcuts> {
  @override
  DesktopShortcuts build() {
    try {
      return DesktopShortcuts.decode(
        ref.read(prefsStoreProvider).get(desktopShortcutsKey),
      );
    } catch (_) {
      // Standalone canvas widgets may run without the application's stores.
      return const DesktopShortcuts();
    }
  }

  Future<void> save(DesktopShortcuts next) async {
    final prefs = ref.read(prefsStoreProvider);
    state = next;
    await prefs.write(
      key: desktopShortcutsKey,
      value: next.isDefault ? null : next.encode(),
    );
    await prefs.idle;
  }
}
