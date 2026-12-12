import 'package:flutter/material.dart';
import 'dart:typed_data';
import 'package:plana_app/features/assistant/assistant_models.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'manual_draw_view_test.dart' show ManualWorkspace;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/ui_prefs.dart';
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/shell/app_shell.dart';
import 'package:plana_app/features/shell/shell_state.dart';
import 'package:plana_app/features/workshop/idea_workspace_provider.dart';
import 'package:plana_app/features/workshop/tarot_card.dart';
import 'idea_studio_screen_test.dart' show TestWorkspace;

void main() {
  for (final (newCanvas, temporary) in [
    (true, false),
    (false, false),
    (true, true),
  ]) {
    testWidgets(
      temporary
          ? 'a pending temporary chat blocks sending before creating a canvas'
          : 'one card sends the brief once to the selected canvas (new: $newCanvas)',
      (t) async {
        t.view.physicalSize = const Size(1400, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final stores = AppStores.ephemeral();
        await t.runAsync(
          () => stores.prefs.write(
            key: 'assistant_settings',
            value: '{"introVersion":$kAssistantIntroVersion}',
          ),
        );
        final recorder = _Recorder(temporary: temporary);
        final container = ProviderContainer(
          overrides: [
            appStoresProvider.overrideWithValue(stores),
            desktopModeProvider.overrideWithValue(true),
            ideaWorkspaceProvider.overrideWithValue(ManualWorkspace()),
            assistantProvider.overrideWith(() => recorder),
          ],
        );
        const style = PromptSection(
          id: 's',
          name: '水彩',
          artist: true,
          positive: 'watercolor',
        );
        container
            .read(generateProvider.notifier)
            .applyCanvas(
              const CanvasPrompts(
                prompt: 'rainy street',
                promptPresetId: 'previous',
                sections: [
                  style,
                  PromptSection.main(),
                  PromptSection(id: 'extra', name: '旧背景'),
                ],
                characters: [CharacterPrompt(id: 'c', name: '原角色')],
                vibes: [VibeItem(id: 'v')],
              ),
            );
        final original = container.read(canvasWorkspaceProvider).active;
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(theme: AppTheme.light(), home: const AppShell()),
          ),
        );
        await t.pumpAndSettle();
        for (final target in [
          find.byKey(ValueKey('desktop-nav-$kTabWorkshop')),
          if (!newCanvas) find.text('覆盖当前画布'),
          find.text('发送给助手'),
        ]) {
          await t.ensureVisible(target);
          await t.tap(target);
          await t.pumpAndSettle();
        }
        final canvases = container.read(canvasWorkspaceProvider);
        if (temporary) {
          expect(container.read(shellIndexProvider), kTabWorkshop);
          expect(recorder.sent, isEmpty);
          expect(container.read(assistantProvider).msgs.single.text, '上一段聊天');
          expect(canvases.canvases, hasLength(1));
          expect(find.textContaining('发送委托会清空临时聊天'), findsOneWidget);
        } else {
          expect(container.read(shellIndexProvider), kTabAssistant);
          expect(recorder.sent, ['本张委托：月光，轮廓光']);
          expect(recorder.target, canvases.activeId);
          expect(canvases.canvases, hasLength(newCanvas ? 2 : 1));
          expect(canvases.find(original.id)!.prompts.prompt, 'rainy street');
          expect(
            canvases.find(original.id)!.prompts.characters.single.name,
            '原角色',
          );
          final destination = canvases.active.prompts;
          expect(destination.promptPresetId, 'previous');
          expect(destination.sections.first.positive, 'watercolor');
          if (newCanvas) {
            expect(canvases.activeId, isNot(original.id));
            expect(destination.prompt, isEmpty);
            expect(destination.characters, isEmpty);
            expect(destination.vibes, isEmpty);
            expect(destination.sections, hasLength(2));
          }
        }
        container.invalidate(uiPrefsProvider);
        expect(container.read(uiPrefsProvider).workshopNewCanvas, newCanvas);
        await t.pumpWidget(const SizedBox());
        stores.flushNow();
        await t.pump();
        container.dispose();
      },
    );
  }

  testWidgets(
    'workshop defaults to manual on each visit and keeps the revealed star card',
    (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final stores = AppStores.ephemeral();
      final container = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(true),
          ideaWorkspaceProvider.overrideWithValue(TestWorkspace()),
        ],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(theme: AppTheme.light(), home: const AppShell()),
        ),
      );
      await t.pumpAndSettle();
      Finder nav(int id) => find.byKey(ValueKey('desktop-nav-$id'));
      expect(
        t.getCenter(nav(kTabInspiration)).dx,
        lessThan(t.getCenter(nav(kTabWorkshop)).dx),
      );
      expect(
        t.getCenter(nav(kTabWorkshop)).dx,
        lessThan(t.getCenter(nav(kTabTools)).dx),
      );
      await t.tap(nav(kTabWorkshop));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('manual-rule-picker')), findsOneWidget);
      expect(
        t.getCenter(find.text('手动抽取')).dx,
        lessThan(t.getCenter(find.text('星座牌')).dx),
      );
      await t.tap(find.text('覆盖当前画布'));
      await t.pumpAndSettle();
      await t.tap(find.text('星座牌'));
      await t.pumpAndSettle();
      expect(
        t
            .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
            .selected,
        {false},
      );
      expect(container.read(canvasWorkspaceProvider).canvases, hasLength(1));
      expect(find.byType(TarotCard), findsNWidgets(3));
      await t.tap(find.byType(TarotCard).first);
      await t.pumpAndSettle();
      await t.tap(nav(kTabCreate));
      await t.pumpAndSettle();
      await t.tap(nav(kTabWorkshop));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('manual-rule-picker')), findsOneWidget);
      await t.tap(find.text('星座牌'));
      await t.pumpAndSettle();
      expect(
        t.widget<TarotCard>(find.byType(TarotCard).first).selected,
        isTrue,
      );
      await t.pumpWidget(const SizedBox());
      stores.flushNow();
      await t.pump();
      container.dispose();
    },
  );
}

class _Recorder extends AssistantNotifier {
  _Recorder({required this.temporary});
  final bool temporary;
  final sent = <String>[];
  String? target;
  @override
  AssistantState build() => AssistantState(
    temporary: temporary,
    msgs: const [
      AssistantMsg(id: 'old', role: MsgRole.user, text: '上一段聊天', at: 1),
    ],
  );
  @override
  Future<void> send(
    String text, {
    Uint8List? image,
    List<Uint8List> images = const [],
    bool withCanvas = false,
    void Function()? onAccepted,
  }) async {
    expect(state.msgs, isEmpty);
    expect(state.sessions.single.msgs.single.text, '上一段聊天');
    expect(withCanvas, isFalse);
    expect(images, isEmpty);
    expect(image, isNull);
    target = ref.read(canvasWorkspaceProvider).activeId;
    sent.add(text);
    onAccepted?.call();
  }
}
