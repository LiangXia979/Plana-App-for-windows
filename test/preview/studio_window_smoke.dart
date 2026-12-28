// Windows integration fixture. Run with a profile build, never a real workspace.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:plana_app/core/platform/windows_semantics.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/storage_lifecycle.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/editor/prompt_studio.dart';
import 'package:plana_app/features/editor/studio_window.dart';
import 'package:plana_app/features/editor/widgets/prompt_fullscreen_dialog.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/l10n/l10n.dart';

final _host = GlobalKey<StudioWindowHostState>();
final _anchor = GlobalKey();
final _log = File('build/studio-smoke.log');
void _record(String event) {
  _log.writeAsStringSync('$event\n', mode: FileMode.append, flush: true);
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Window operation timed out');
}

Iterable<Element> _tree(Element parent) sync* {
  yield parent;
  final children = <Element>[];
  parent.visitChildren(children.add);
  for (final child in children) {
    yield* _tree(child);
  }
}

Future<void> _verifyInput(ProviderContainer container) async {
  final root = WidgetsBinding.instance.rootElement!;
  final studio = _tree(
    root,
  ).firstWhere((element) => element.widget is PromptStudio);
  final image = await studio
      .findAncestorRenderObjectOfType<RenderRepaintBoundary>()!
      .toImage();
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File(
      'build/studio-smoke.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  } finally {
    image.dispose();
  }
  final editor = _tree(studio).firstWhere(
    (element) =>
        element.widget is EditableText &&
        (element.widget as EditableText).controller.text == 'blue sky, rain',
  );
  final field = editor.widget as EditableText;
  field.controller.selection = TextSelection.collapsed(
    offset: field.controller.text.length,
  );
  field.focusNode.requestFocus();
  await _until(() => field.focusNode.hasPrimaryFocus);
  _record('ready for input');
  await _until(
    () => container.read(generateProvider).prompt == 'blue sky, rain7',
  );
  _record('native input received');
}

class _ActivationLog with WidgetsBindingObserver {
  @override
  void didChangeViewFocus(ui.ViewFocusEvent event) {
    _record('win ${event.viewId} ${event.state.name}');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _record('app ${state.name}');
  }
}

void main(List<String> arguments) {
  final binding = PlanaWindowsBinding();
  _log.parent.createSync(recursive: true);
  _log.writeAsStringSync('start\n');
  FlutterError.onError = (error) => _record('ERROR $error');
  binding.platformDispatcher.onError = (error, stack) {
    _record('ERROR $error $stack');
    return true;
  };
  final stores = AppStores.ephemeral();
  final container = ProviderContainer(
    overrides: [
      appStoresProvider.overrideWithValue(stores),
      themeInitProvider.overrideWithValue(
        const ThemeSettings(studioSeparateWindow: true),
      ),
    ],
  );
  createStorageLifecycleListener(
    stores,
    beforeExit: () async {
      _record('main exit flushed');
      return true;
    },
  );
  final state = container.read(generateProvider.notifier);
  state.setPrompts(positive: 'blue sky, rain', negative: 'fog');
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.light(const Color(0xffaa4364)),
        locale: const Locale('zh'),
        supportedLocales: kSupportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (_, child) => StudioWindowHost(key: _host, child: child!),
        home: Scaffold(
          body: Center(key: _anchor, child: const Text('Plana window test')),
        ),
      ),
    ),
  );
  binding.addPostFrameCallback((_) async {
    final activation = arguments.contains('--probe-activation');
    if (activation) {
      binding.addObserver(_ActivationLog());
      FocusManager.instance.addListener(() {
        final focus = FocusManager.instance.primaryFocus;
        final context = focus?.context;
        final view = context == null ? null : View.maybeOf(context);
        _record(
          'focus ${view?.viewId} field=${focus?.context?.widget.runtimeType}',
        );
      });
    }
    _record('opening');
    await openPromptStudio(_anchor.currentContext!);
    await _until(() => binding.platformDispatcher.views.length == 2);
    _record('opened ${binding.platformDispatcher.views.length}');
    const channel = MethodChannel('plana/prompt_studio');
    if (activation) {
      final main = binding.platformDispatcher.implicitView!;
      final studio = binding.platformDispatcher.views.singleWhere(
        (v) => v != main,
      );
      _record('views main=${main.viewId} studio=${studio.viewId}');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final root = _tree(binding.rootElement!);
      final editor = root
          .map((e) => e.widget)
          .whereType<EditableText>()
          .firstWhere((w) => w.controller.text == 'blue sky, rain');
      editor.controller.selection = TextSelection.collapsed(
        offset: editor.controller.text.length,
      );
      editor.focusNode.requestFocus();
      _record('switch ready');
      await _until(
        () => container.read(generateProvider).prompt == 'blue sky, rain7',
      );
      _record('switch input received');
      await _until(() => binding.platformDispatcher.views.length == 1);
      _record('switch closed');
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await channel.invokeMethod<void>('fullscreen');
    _record('fullscreen');
    await Future<void>.delayed(const Duration(milliseconds: 650));
    await channel.invokeMethod<void>('fullscreen');
    _record('normal');
    final input = arguments.contains('--probe-input');
    if (input) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _verifyInput(container);
    }
    await _until(() => binding.platformDispatcher.views.length == 1);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    _record('closed');
    final canvas = container.read(canvasWorkspaceProvider).activeId;
    if (!await _host.currentState!.open(canvasId: canvas)) {
      throw StateError('Reopen failed');
    }
    _record('reopened');
    container.read(canvasWorkspaceProvider.notifier).create();
    state.setPrompts(positive: 'second canvas');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (container.read(canvasWorkspaceProvider).find(canvas)?.prompts.prompt !=
        (input ? 'blue sky, rain7' : 'blue sky, rain')) {
      throw StateError('Unexpected canvas write');
    }
    _record('ready to close main');
  });
}
