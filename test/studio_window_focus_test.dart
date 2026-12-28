import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/windows_semantics.dart';
import 'package:plana_app/features/editor/studio_window.dart';

class _StudioView extends TestFlutterView {
  _StudioView(TestFlutterView main)
    : super(
        view: main,
        platformDispatcher: main.platformDispatcher,
        display: main.display,
      );

  @override
  int get viewId => 42;

  // The test engine only has a surface for the main window.
  @override
  void render(ui.Scene scene, {ui.Size? size}) {}

  @override
  void updateSemantics(ui.SemanticsUpdate update) => update.dispose();
}

class _ActivationBinding extends AutomatedTestWidgetsFlutterBinding
    with WindowsViewFocusBinding {}

void main() {
  _ActivationBinding();
  for (final resume in [false, true]) {
    testWidgets(
      resume
          ? 'returning through the taskbar respects the selected view before app resume'
          : 'taskbar activation keeps the selected window in front',
      (tester) async {
        final binding = tester.binding;
        final dispatcher = binding.platformDispatcher;
        final main = tester.view;
        final studio = _StudioView(main);
        final mainField = FocusNode();
        final studioField = FocusNode();
        addTearDown(mainField.dispose);
        addTearDown(studioField.dispose);
        addTearDown(dispatcher.resetFocusedViewTestValues);
        await tester.pumpWidget(
          ViewAnchor(
            view: studioWindowView(
              view: studio,
              child: Focus(focusNode: studioField, child: const SizedBox()),
            ),
            child: Focus(focusNode: mainField, child: const SizedBox()),
          ),
        );
        void window(TestFlutterView view, ui.ViewFocusState state) {
          binding.handleViewFocusChanged(
            ui.ViewFocusEvent(
              viewId: view.viewId,
              state: state,
              direction: ui.ViewFocusDirection.undefined,
            ),
          );
        }

        window(main, ui.ViewFocusState.focused);
        mainField.requestFocus();
        await tester.pump();
        for (final (previous, selected, field) in [
          (main, studio, studioField),
          (studio, main, mainField),
          (main, studio, studioField),
        ]) {
          dispatcher.resetFocusedViewTestValues();
          // Windows can deliver view focus and app state in the same turn.
          window(previous, ui.ViewFocusState.unfocused);
          if (resume) {
            binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          }
          await tester.pump();
          window(selected, ui.ViewFocusState.focused);
          if (resume) {
            binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          }
          await tester.pump();
          expect(
            View.of(binding.focusManager.primaryFocus!.context!).viewId,
            selected.viewId,
            reason: 'Windows must determine which view is active',
          );
          field.requestFocus();
          await tester.pump();
          expect(field.hasPrimaryFocus, isTrue);
          expect(
            dispatcher.testFocusEvents.map((e) => e.viewId),
            isEmpty,
            reason: 'The other view must not request activation',
          );
        }
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
