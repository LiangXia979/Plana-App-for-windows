import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import '../../core/theme/app_text_scale.dart';
import '../../core/theme/theme_settings.dart';
import '../../core/ui/desktop_text_selection.dart';
import '../../l10n/l10n.dart';
import '../generate/canvas_state.dart';
import '../shell/shell_state.dart';
import 'editor_state.dart';
import 'prompt_studio.dart';
import 'studio_canvas_scope.dart';

/// ViewAnchor separates render trees, but Flutter still inherits the main
/// window's focus scope. Give the editor its own branch so activating it
/// never asks Windows to reactivate the main view.
Widget studioWindowView({required ui.FlutterView view, required Widget child}) {
  return Focus(
    parentNode: FocusManager.instance.rootScope,
    canRequestFocus: false,
    includeSemantics: false,
    child: View(view: view, child: child),
  );
}

/// Owns the editor view alongside the main Navigator, so routes, dialogs and
/// shortcuts in one window do not block interaction with the other window.
class StudioWindowHost extends ConsumerStatefulWidget {
  const StudioWindowHost({super.key, required this.child});
  final Widget child;

  static StudioWindowHostState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<StudioWindowHostState>();

  @override
  StudioWindowHostState createState() => StudioWindowHostState();
}

class StudioWindowHostState extends ConsumerState<StudioWindowHost> {
  static const _channel = MethodChannel('plana/prompt_studio');
  static const _placement = 'studioWindowPlacement';
  ui.FlutterView? _view;
  Widget? _editor;
  String? _canvasId;
  Future<void>? _closing;
  bool _opening = false;
  bool _closeRequested = false;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'requestClose' &&
          (_opening || call.arguments == _view?.viewId)) {
        await close();
      }
    });
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<bool> open({
    required String canvasId,
    String? charId,
    String? sectionId,
    String? foldName,
    bool positive = true,
  }) async {
    if (_opening) return true;
    if (_closing case final closing?) await closing;
    if (!mounted) return true;
    _opening = true;
    var attached = _view != null;
    try {
      final title = 'Plana · ${context.l10n.desktopOpenFullScreenPromptEditor}';
      var view = _view;
      if (view == null) {
        final dispatcher = WidgetsBinding.instance.platformDispatcher;
        final engine = dispatcher.engineId;
        if (engine == null) return false;
        final position = ref.read(prefsStoreProvider).get(_placement) ?? '';
        final id = await _channel.invokeMethod<int>('create', [
          engine,
          title,
          position,
        ]);
        if (id == null) return false;
        attached = true;
        for (var i = 0; i < 4; i++) {
          view = dispatcher.views.where((v) => v.viewId == id).firstOrNull;
          if (view != null) break;
          await WidgetsBinding.instance.endOfFrame;
        }
        if (view == null || view == dispatcher.implicitView) {
          throw PlatformException(code: 'studio-view-missing');
        }
      }
      if (!mounted ||
          ref.read(canvasWorkspaceProvider).find(canvasId) == null) {
        await _channel.invokeMethod<void>('destroy');
        return true;
      }
      ref.read(editorSessionsProvider).flushPending();
      setState(() {
        _view = view;
        _canvasId = canvasId;
        _editor = StudioCanvasScope(
          key: UniqueKey(),
          canvasId: canvasId,
          child: PromptStudio(
            key: const ValueKey('prompt-studio-window'),
            charId: charId,
            sectionId: sectionId,
            foldName: foldName,
            positive: positive,
            onWindowClose: close,
            onReturnToMain: _returnToMain,
            onToggleFullscreen: () => _channel.invokeMethod<void>('fullscreen'),
          ),
        );
      });
      await WidgetsBinding.instance.endOfFrame;
      await _channel.invokeMethod<void>('show', title);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      if (attached) await _detach();
      return false;
    } finally {
      _opening = false;
      if (_closeRequested) {
        _closeRequested = false;
        unawaited(close());
      }
    }
  }

  Future<void> _returnToMain() async {
    if (_closing != null || _view == null) return;
    ref.read(shellIndexProvider.notifier).select(kTabCreate);
    await _channel.invokeMethod<void>('showMain');
  }

  Future<void> close() {
    if (_opening) {
      _closeRequested = true;
      return Future.value();
    }
    return _closing ??= _close().whenComplete(() => _closing = null);
  }

  Future<void> _close() async {
    if (_view == null) return;
    ref.read(editorSessionsProvider).flushPending();
    final prefs = ref.read(prefsStoreProvider);
    try {
      final position = await _channel.invokeMethod<String>('placement');
      if (position != null && position.isNotEmpty) {
        await prefs.write(key: _placement, value: position);
      }
    } finally {
      await _detach();
    }
  }

  Future<void> _detach() async {
    if (mounted && _view != null) {
      setState(() {
        _editor = null;
        _view = null;
        _canvasId = null;
      });
      // Let Flutter release the render tree before the native controller.
      await WidgetsBinding.instance.endOfFrame;
    }
    await _channel.invokeMethod<void>('destroy');
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final editor = _editor;
    if (view == null || editor == null) return ViewAnchor(child: widget.child);
    ref.listen(canvasWorkspaceProvider, (_, workspace) {
      final id = _canvasId;
      if (id != null && workspace.find(id) == null) unawaited(close());
    });
    final scale = ref.watch(themeSettingsProvider.select((s) => s.textScale));
    return ViewAnchor(
      view: studioWindowView(
        view: view,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Plana',
          theme: Theme.of(context),
          locale: Localizations.localeOf(context),
          supportedLocales: kSupportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) => AppTextScale(
            factor: scale,
            child: DesktopTextSelection(child: child!),
          ),
          home: editor,
        ),
      ),
      child: widget.child,
    );
  }
}
