import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../generate/canvas_state.dart';
import '../generate/generate_state.dart';
import '../generate/models.dart';
import '../generate/prompt_presets.dart';
import 'editor_state.dart';

/// The editor follows one canvas even when the main window selects another.
/// Only the original workspace owns persistence, ID allocation and undo archives.
class StudioCanvasScope extends StatelessWidget {
  const StudioCanvasScope({
    super.key,
    required this.canvasId,
    required this.child,
  });

  final String canvasId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final root = ProviderScope.containerOf(context, listen: false);
    return ProviderScope(
      key: ValueKey(canvasId),
      overrides: [
        canvasWorkspaceProvider.overrideWith(
          () => _StudioWorkspace(root, canvasId),
        ),
        generateProvider.overrideWith(() => _StudioGenerate(root, canvasId)),
        countedCharactersProvider.overrideWith(countedCharactersForEditor),
        activePromptPresetProvider.overrideWith(activePromptPresetForEditor),
        editorProvider.overrideWith(
          () => EditorNotifier(immediateWriteBack: true),
        ),
      ],
      child: child,
    );
  }
}

class _StudioWorkspace extends CanvasWorkspaceNotifier {
  _StudioWorkspace(this.root, this.id);
  final ProviderContainer root;
  final String id;

  @override
  CanvasWorkspace build() {
    final subscription = root.listen(canvasWorkspaceProvider, (_, next) {
      if (next.find(id) != null) state = next.copyWith(activeId: id);
    });
    ref.onDispose(subscription.close);
    return root.read(canvasWorkspaceProvider).copyWith(activeId: id);
  }

  @override
  void updatePrompts(
    String canvasId,
    CanvasPrompts Function(CanvasPrompts) change,
  ) {
    if (canvasId == id) {
      root.read(canvasWorkspaceProvider.notifier).updatePrompts(id, change);
    }
  }
}

class _StudioGenerate extends GenerateNotifier {
  _StudioGenerate(this.root, this.id)
    : super(allocateId: root.read(generateProvider.notifier).allocateItemId);
  final ProviderContainer root;
  final String id;
  bool _receiving = false;

  @override
  GenerateState build() {
    final base = root.read(generateProvider);
    final initial = root.read(canvasWorkspaceProvider).find(id)!.prompts;
    // Batch size is a global picker, outside CanvasSampling. Keep the
    // detached button's estimate and submission in sync with that picker.
    final batch = root.listen(
      generateProvider.select((s) => s.params.batchCount),
      (_, count) {
        if (state.params.batchCount == count) return;
        _receiving = true;
        try {
          state = state.copyWith(
            params: state.params.copyWith(batchCount: count),
          );
        } finally {
          _receiving = false;
        }
      },
    );
    ref.onDispose(batch.close);
    final subscription = root.listen(canvasWorkspaceProvider, (_, workspace) {
      final next = workspace.find(id)?.prompts;
      if (next == null || CanvasPrompts.of(state).sameAs(next)) return;
      _receiving = true;
      try {
        state = next.applyTo(state);
      } finally {
        _receiving = false;
      }
    });
    ref.onDispose(subscription.close);
    listenSelf((previous, next) {
      if (_receiving || previous == null) return;
      // Add/remove/reorder and character position changes also use the pinned
      // canvas. Ordinary typing is already routed through updatePrompts.
      root
          .read(canvasWorkspaceProvider.notifier)
          .updatePrompts(id, (_) => CanvasPrompts.of(next));
    });
    return initial.applyTo(base);
  }
}
