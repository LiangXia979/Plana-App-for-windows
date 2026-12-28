import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/theme_settings.dart';
import '../../../l10n/l10n.dart';
import '../../generate/canvas_state.dart';
import '../editor_state.dart';
import '../prompt_studio.dart';
import '../studio_window.dart';

/// Open a window-filling route above the creation page and its navigation.
Future<void> openPromptStudio(
  BuildContext context, {
  String? charId,
  String? sectionId,
  String? foldName,
  bool positive = true,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  container.read(editorSessionsProvider).flushPending();
  FocusManager.instance.primaryFocus?.unfocus();
  final host = StudioWindowHost.maybeOf(context);
  if (Platform.isWindows &&
      host != null &&
      container.read(themeSettingsProvider).studioSeparateWindow) {
    final opened = await host.open(
      canvasId: container.read(canvasWorkspaceProvider).activeId,
      charId: charId,
      sectionId: sectionId,
      foldName: foldName,
      positive: positive,
    );
    if (opened || !context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(context.l10n.studioWindowUnavailable)),
    );
  }
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => UncontrolledProviderScope(
        container: container,
        child: ProviderScope(
          overrides: [
            editorProvider.overrideWith(
              () => EditorNotifier(immediateWriteBack: true),
            ),
          ],
          child: PromptStudio(
            key: const ValueKey('prompt-fullscreen-dialog'),
            charId: charId,
            sectionId: sectionId,
            foldName: foldName,
            positive: positive,
          ),
        ),
      ),
    ),
  );
}
