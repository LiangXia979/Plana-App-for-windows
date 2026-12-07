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
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/shell/app_shell.dart';
import 'package:plana_app/features/shell/shell_state.dart';
import 'package:plana_app/features/workshop/idea_workspace_provider.dart';
import 'package:plana_app/features/workshop/tarot_card.dart';
import 'idea_studio_screen_test.dart' show TestWorkspace;

void main() {
  testWidgets(
    'one card opens the assistant and submits its brief once without canvas or attachments',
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
      final recorder = _Recorder();
      final container = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(true),
          ideaWorkspaceProvider.overrideWithValue(ManualWorkspace()),
          assistantProvider.overrideWith(() => recorder),
        ],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(theme: AppTheme.light(), home: const AppShell()),
        ),
      );
      await t.pumpAndSettle();
      for (final target in [
        find.byKey(ValueKey('desktop-nav-$kTabWorkshop')),
        find.text('手动抽取'),
        find.text('发送给助手'),
      ]) {
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }
      expect(container.read(shellIndexProvider), kTabAssistant);
      expect(recorder.sent, ['本张委托：月光，轮廓光']);
      await t.pumpWidget(const SizedBox());
      stores.flushNow();
      await t.pump();
      container.dispose();
    },
  );

  testWidgets(
    'workshop opens directly from desktop navigation and keeps its revealed card',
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
      expect(find.byType(TarotCard), findsNWidgets(3));
      await t.tap(find.byType(TarotCard).first);
      await t.pumpAndSettle();
      await t.tap(nav(kTabCreate));
      await t.pumpAndSettle();
      await t.tap(nav(kTabWorkshop));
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
  final sent = <String>[];
  @override
  AssistantState build() => const AssistantState(
    msgs: [AssistantMsg(id: 'old', role: MsgRole.user, text: '上一段聊天', at: 1)],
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
    sent.add(text);
    onAccepted?.call();
  }
}
