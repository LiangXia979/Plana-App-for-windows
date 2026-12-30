import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/net/backend_config.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'support/automation_notice.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/ui/image_drop.dart';
import 'package:plana_app/core/util/image_pick.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/assistant_feedback.dart';
import 'package:plana_app/features/assistant/app_help.dart';
import 'package:plana_app/features/assistant/credential_guard.dart';
import 'package:plana_app/features/assistant/widgets/feedback_dialog.dart';
import 'package:plana_app/features/assistant/assistant_models.dart';
import 'package:plana_app/features/assistant/assistant_page.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/assistant/preset_rules.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/l10n/l10n.dart';

class _FixtureAssistant extends AssistantNotifier {
  final retries = <(String, String?)>[];
  final sentImages = <Uint8List?>[];
  final routes = <bool>[];
  void seed(AssistantState value) => state = value;

  @override
  Future<void> retryFrom(String userMsgId, {String? text}) async {
    retries.add((userMsgId, text));
  }

  @override
  Future<void> send(
    String text, {
    Uint8List? image,
    List<Uint8List> images = const [],
    bool askPlana = false,
    bool withCanvas = false,
    void Function()? onAccepted,
  }) async {
    sentImages.add(image ?? images.firstOrNull);
    routes.add(askPlana);
    onAccepted?.call();
  }
}

class _TestSession extends BotSessionNotifier {
  _TestSession(this.authorized);
  final bool authorized;
  @override
  Future<BotSession?> build() async =>
      authorized ? const BotSession(sessionId: 'local-test') : null;
}

class _TestSettings extends AssistantSettingsNotifier {
  @override
  Future<AssistantSettings> build() async => const AssistantSettings(
    introVersion: kAssistantIntroVersion,
    libraryScope: LibraryScope.none,
  );
}

class _TestRules extends RulesLibraryNotifier {
  @override
  Future<RulesLibrary> build() async => const RulesLibrary();
}

class _RealHttp extends HttpOverrides {}

const _messages = [
  AssistantMsg(id: 'u1', role: MsgRole.user, text: '第一条提问', at: 1),
  AssistantMsg(id: 'a1', role: MsgRole.ai, text: '第一条回复\n完整的第二行', at: 2),
  AssistantMsg(id: 'u2', role: MsgRole.user, text: '后续提问', at: 3),
  AssistantMsg(id: 'a2', role: MsgRole.ai, text: '后续回复', at: 4),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final family in RulesFamily.values) {
      await bundledDefaultRules(family);
    }
  });
  late AppStores stores;
  late ProviderContainer c;
  final feedback = <AssistantFeedback>[];

  setUp(() async {
    feedback.clear();
    stores = await storesWithAutomationNotice();
    stores.assistant.initialCurrent = _messages;
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        sendFeedbackProvider.overrideWithValue((request) async {
          feedback.add(request);
          return FeedbackStatus.sent;
        }),
        desktopModeProvider.overrideWithValue(true),
        assistantBotAuthorizedProvider.overrideWithValue(true),
        assistantProvider.overrideWith(_FixtureAssistant.new),
        assistantSettingsProvider.overrideWith(_TestSettings.new),
        rulesLibraryProvider.overrideWith(_TestRules.new),
        agentModelsProvider.overrideWith((ref) async => const AgentModelList()),
      ],
    );
  });

  tearDown(() async {
    c.dispose();
    stores.flushNow();
    await stores.assistant.idle;
  });

  Future<void> mount(WidgetTester tester, {bool desktop = true}) async {
    tester.view.physicalSize = const Size(880, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (!desktop) {
      c.dispose();
      c = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(stores),
          desktopModeProvider.overrideWithValue(false),
          assistantBotAuthorizedProvider.overrideWithValue(true),
          assistantProvider.overrideWith(_FixtureAssistant.new),
          assistantSettingsProvider.overrideWith(_TestSettings.new),
          rulesLibraryProvider.overrideWith(_TestRules.new),
          agentModelsProvider.overrideWith(
            (ref) async => const AgentModelList(),
          ),
        ],
      );
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: AssistantPage(embedded: true)),
        ),
      ),
    );
    if (c.read(assistantProvider).running) {
      await tester.pump(const Duration(milliseconds: 400));
    } else {
      await tester.pumpAndSettle();
    }
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Finder menu(String id) => find.byKey(ValueKey('assistant-message-menu-$id'));
  Finder editor() => find.byKey(const ValueKey('assistant-message-editor'));

  Future<void> openFeedback(WidgetTester tester) async {
    await mount(tester);
    await tester.tap(menu('a1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('反馈这条回答'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('没有理解我的意思'));
    await tester.pumpAndSettle();
  }

  testWidgets('Ask Plana is cancellable and only marks one submitted turn', (
    tester,
  ) async {
    final fixture = c.read(assistantProvider.notifier) as _FixtureAssistant;
    fixture.seed(const AssistantState(msgs: []));
    await mount(tester);
    expect(find.text(l10nNow.suggest1), findsOneWidget);
    final chip = find.byKey(const ValueKey('ask-plana'));
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.text('支持范围'), findsOneWidget);
    expect(find.text(l10nNow.suggest1), findsNothing);
    expect(find.byTooltip(l10nNow.askPlanaPrivacy), findsOneWidget);
    expect(find.text(l10nNow.askPlanaLocalFirst), findsOneWidget);
    expect(find.byTooltip(l10nNow.askPlanaExit), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(chip).selected, isFalse);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    await tester.tap(find.text('支持范围'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      'Plana 支持范围',
    );
    expect(fixture.routes, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(fixture.routes, [true]);
    expect(find.text(l10nNow.suggest1), findsOneWidget);
    expect(tester.widget<FilterChip>(chip).selected, isFalse);
    await tester.enterText(find.byType(TextField).last, '帮我画个圆');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(fixture.routes, [true, false]);
    await finish(tester);
  });

  for (final temporary in [false, true]) {
    testWidgets(
      'miss feedback uses the preview and respects temporary=$temporary',
      (tester) async {
        (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
          AssistantState(
            temporary: temporary,
            msgs: const [
              AssistantMsg(
                id: 'u',
                role: MsgRole.user,
                text: '假想工具在哪里？',
                at: 1,
                appHelp: AppHelp(explicitAsk: true),
              ),
              AssistantMsg(
                id: 'a',
                role: MsgRole.ai,
                text: '没查到',
                at: 2,
                appHelp: AppHelp(missed: true),
              ),
            ],
          ),
        );
        await mount(tester);
        final button = find.text('反馈未解决的问题');
        if (temporary) {
          expect(button, findsNothing);
        } else {
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<CheckboxListTile>(find.byType(CheckboxListTile))
                .value,
            false,
          );
          await tester.tap(find.text('没有理解我的意思'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('预览反馈'));
          await tester.pumpAndSettle();
          expect(find.text('未附带问答内容'), findsOneWidget);
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
        }
        expect(feedback, isEmpty);
        await finish(tester);
      },
    );
  }

  testWidgets('no content by default, preview and cancel send nothing', (
    tester,
  ) async {
    await openFeedback(tester);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      false,
    );
    await tester.tap(find.text('预览反馈'));
    await tester.pumpAndSettle();
    expect(find.text('未附带问答内容'), findsOneWidget);
    expect(feedback, isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(feedback, isEmpty);
    await finish(tester);
  });

  testWidgets('only the reviewed pair is sent, edits leave the chat alone', (
    tester,
  ) async {
    await openFeedback(tester);
    await tester.tap(find.text('附带本轮问题与回答'));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(AssistantFeedbackDialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(fields.at(1)).controller!.text, '第一条提问');
    expect(
      tester.widget<TextField>(fields.at(2)).controller!.text,
      '第一条回复\n完整的第二行',
    );
    await tester.enterText(fields.at(1), '删改后的问题');
    await tester.tap(find.text('预览反馈'));
    await tester.pumpAndSettle();
    expect(feedback, isEmpty);
    expect(find.text('删改后的问题'), findsOneWidget);
    await tester.tap(find.text('确认发送'));
    await tester.pumpAndSettle();
    expect(feedback.single.question, '删改后的问题');
    expect(feedback.single.answer, _messages[1].text);
    expect(feedback.single.toJson().toString(), isNot(contains('后续')));
    expect(c.read(assistantProvider).msgs, _messages);
    await finish(tester);
  });

  testWidgets('back then uncheck strips both fields even after preview', (
    tester,
  ) async {
    await openFeedback(tester);
    for (final label in [
      '附带本轮问题与回答',
      '预览反馈',
      '返回修改',
      '附带本轮问题与回答',
      '预览反馈',
      '确认发送',
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(
      feedback.single.toJson().keys,
      unorderedEquals(['v', 'build', 'source', 'reason']),
    );
    await finish(tester);
  });

  testWidgets('rechecking attachments keeps the edits made for privacy', (
    tester,
  ) async {
    await openFeedback(tester);
    final attach = find.text('附带本轮问题与回答');
    final fields = find.descendant(
      of: find.byType(AssistantFeedbackDialog),
      matching: find.byType(TextField),
    );
    await tester.tap(attach);
    await tester.pumpAndSettle();
    await tester.enterText(fields.at(1), '已删改的问题');
    await tester.enterText(fields.at(2), '已删改的回答');
    for (var i = 0; i < 2; i++) {
      await tester.tap(attach);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('预览反馈'));
    await tester.pumpAndSettle();
    expect(feedback, isEmpty);
    await tester.tap(find.text('确认发送'));
    await tester.pumpAndSettle();
    expect(feedback.single.question, '已删改的问题');
    expect(feedback.single.answer, '已删改的回答');
    expect(c.read(assistantProvider).msgs, _messages);
    await finish(tester);
  });

  test('invisible formatting does not hide private fields from preview', () {
    for (final text in [
      'user@\u200bexample.net',
      'C:\u200b\\private\\photo.png',
    ]) {
      final snapshot = AssistantFeedback(
        reason: FeedbackReason.other,
        help: false,
        note: text,
      );
      expect(snapshot.sensitive, isTrue);
      expect(snapshot.toJson, throwsFormatException);
    }
  });

  testWidgets('temporary conversations have no feedback action', (
    tester,
  ) async {
    (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
      const AssistantState(msgs: _messages, temporary: true),
    );
    await mount(tester);
    await tester.tap(menu('a1'));
    await tester.pumpAndSettle();
    expect(find.text('反馈这条回答'), findsNothing);
    await finish(tester);
  });

  test(
    'pasted credentials blocked in all feedback fields, normal prompts pass',
    () {
      final samples =
          jsonDecode(
                File(
                  'test/fixtures/assistant_credential_samples.json',
                ).readAsStringSync(),
              )
              as Map;
      for (final value in (samples['block'] as List).cast<String>()) {
        expect(containsAssistantCredential(value), isTrue, reason: value);
        for (final info in [
          AssistantFeedback(
            reason: FeedbackReason.other,
            help: true,
            note: value,
          ),
          AssistantFeedback(
            reason: FeedbackReason.other,
            help: false,
            question: value,
            answer: '示例',
          ),
          AssistantFeedback(
            reason: FeedbackReason.other,
            help: true,
            question: '示例',
            answer: value,
          ),
        ]) {
          expect(info.toJson, throwsFormatException);
        }
      }
      for (final value in (samples['allow'] as List).cast<String>()) {
        expect(containsAssistantCredential(value), isFalse, reason: value);
        expect(
          AssistantFeedback(
            reason: FeedbackReason.other,
            help: true,
            note: value,
          ).sensitive,
          isFalse,
          reason: value,
        );
      }
      expect(
        containsAssistantCredential('这个 API 的地址是 https://example.invalid/v1'),
        isFalse,
      );
    },
  );

  const withKey = '这个 txxapi 在哪填？ sk-proj-DEMO_ONLY_ab12xy34';
  testWidgets(
    'Enter blocks pasted API key before sending and preserves draft',
    (tester) async {
      await mount(tester);
      final input = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '想画什么、想改哪里…',
      );
      await tester.enterText(input, withKey);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('疑似包含密钥或令牌'), findsOneWidget);
      expect(tester.widget<TextField>(input).controller!.text, withKey);
      final notifier = c.read(assistantProvider.notifier) as _FixtureAssistant;
      expect(notifier.sentImages, isEmpty);
      expect(c.read(assistantProvider).msgs, _messages);
      await tester.tap(find.byType(AlertDialog).first);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.enterText(input, '这个 txxapi 在哪填？');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(notifier.sentImages, hasLength(1));
      await finish(tester);
    },
  );

  testWidgets('blocked feedback requires editing or opting out of the pair', (
    tester,
  ) async {
    await openFeedback(tester);
    await tester.tap(find.text('附带本轮问题与回答'));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(AssistantFeedbackDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(1), withKey);
    await tester.tap(find.text('预览反馈'));
    await tester.pumpAndSettle();
    expect(find.textContaining('发现疑似凭据'), findsOneWidget);
    expect(find.text('确认发送'), findsNothing);
    expect(feedback, isEmpty);
    await tester.ensureVisible(find.text('附带本轮问题与回答'));
    await tester.tap(find.text('附带本轮问题与回答'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('预览反馈'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认发送'));
    await tester.pumpAndSettle();
    expect(feedback.single.toJson().containsKey('question'), isFalse);
    expect(feedback.single.toJson().containsKey('answer'), isFalse);
    await finish(tester);
  });

  test('invalid or sensitive text never serializes', () {
    for (final value in [
      'api_key: abc',
      r'C:\private\photo.png',
      'user@example.net',
      'Bearer token',
      'sk-0123456789012',
      'x' * 601,
    ]) {
      expect(
        () => AssistantFeedback(
          reason: FeedbackReason.intent,
          help: true,
          note: value,
        ).toJson(),
        throwsFormatException,
      );
    }
    expect(
      () => const AssistantFeedback(
        reason: FeedbackReason.other,
        help: true,
        question: 'q',
      ).toJson(),
      throwsFormatException,
    );
  });

  testWidgets(
    'a saved JSON reply can become a proposal without a request, canvas change or automatic image job',
    (tester) async {
      const old = AssistantMsg(
        id: 'old',
        role: MsgRole.ai,
        at: 2,
        text:
            '画好了。\n```json\n{"section":"海边","positive":"sea","negative":"","characters":[{"name":"猫娘","description":"cat ears"}]}\n```',
      );
      final assistant = c.read(assistantProvider.notifier) as _FixtureAssistant;
      assistant.seed(AssistantState(msgs: [_messages.first, old]));
      await mount(tester);
      await tester.tap(menu('old'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('识别为绘图方案'));
      await tester.pumpAndSettle();
      final recovered = c.read(assistantProvider).msgs.last;
      expect(recovered.text, '画好了。');
      expect(recovered.draw!.characters.single.positive, 'cat ears');
      expect(AssistantMsg.fromJson(recovered.toJson()).draw!.section, '海边');
      expect(recovered.change, isNull);
      expect(c.read(assistantProvider).jobs, isEmpty);
      expect(assistant.recoverDrawProposal('old'), isFalse);
      await tester.runAsync(() async {
        stores.assistant.flush();
        await stores.assistant.idle;
      });
      await finish(tester);
    },
  );

  testWidgets(
    'desktop right click copies the complete reply and its proposal',
    (tester) async {
      const reply = AssistantMsg(
        id: 'a2',
        role: MsgRole.ai,
        text: '完整回复\n第二行',
        at: 4,
        noDraw: true,
        draw: DrawProposal(positive: 'white hair', negative: 'blurry'),
      );
      (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
        AssistantState(msgs: [_messages[0], reply]),
      );
      String? clipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard = (call.arguments as Map)['text'] as String;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await mount(tester);
      await tester.tap(
        find.byKey(const ValueKey('assistant-message-a2')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.text('复制内容'));
      await tester.pumpAndSettle();
      expect(clipboard, replayText(reply));
      expect(find.text('编辑该信息'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets('cancel editing keeps the conversation and unsent draft intact', (
    tester,
  ) async {
    await mount(tester);
    final input = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '想画什么、想改哪里…',
    );
    await tester.enterText(input, '尚未发送的草稿');
    await tester.tap(menu('u1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑该信息'));
    await tester.pumpAndSettle();
    await tester.enterText(editor(), '取消掉的编辑');
    expect(c.read(assistantProvider).msgs, _messages);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(c.read(assistantProvider).msgs, _messages);
    expect(tester.widget<TextField>(input).controller!.text, '尚未发送的草稿');
    expect(
      (c.read(assistantProvider.notifier) as _FixtureAssistant).retries,
      isEmpty,
    );
    await finish(tester);
  });

  testWidgets('confirmed user edit regenerates from that question', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(menu('u1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑该信息'));
    await tester.pumpAndSettle();
    expect(find.textContaining('替换之后的对话'), findsOneWidget);
    await tester.enterText(editor(), '确认后的新提问');
    await tester.tap(find.text('保存并重新回答'));
    await tester.pumpAndSettle();
    expect((c.read(assistantProvider.notifier) as _FixtureAssistant).retries, [
      ('u1', '确认后的新提问'),
    ]);
    await finish(tester);
  });

  testWidgets(
    'AI editing persists only the changed reply and retains later turns',
    (tester) async {
      await mount(tester);
      await tester.tap(menu('a1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑该信息'));
      await tester.pumpAndSettle();
      await tester.enterText(editor(), '已修正的回复');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(c.read(assistantProvider).msgs.map((m) => m.text), [
        '第一条提问',
        '已修正的回复',
        '后续提问',
        '后续回复',
      ]);
      await tester.runAsync(() async {
        stores.assistant.flush();
        await stores.assistant.idle;
        await stores.assistant.load();
      });
      expect(stores.assistant.initialCurrent[1].text, '已修正的回复');
      expect(stores.assistant.initialCurrent.last.id, 'a2');
      await finish(tester);
    },
  );

  testWidgets(
    'running replies allow copying but disable edits and regeneration',
    (tester) async {
      (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
        const AssistantState(msgs: _messages, running: true),
      );
      await mount(tester);
      await tester.tap(menu('a2'));
      await tester.pump(const Duration(milliseconds: 400));
      final choices = tester
          .widgetList<PopupMenuItem<String>>(find.byType(PopupMenuItem<String>))
          .toList();
      expect(choices.singleWhere((m) => m.value == 'copy').enabled, isTrue);
      expect(choices.singleWhere((m) => m.value == 'edit').enabled, isFalse);
      expect(choices.singleWhere((m) => m.value == 'retry').enabled, isFalse);
      expect(
        c.read(assistantProvider.notifier).editReply('a1', '不应保存'),
        isFalse,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
        const AssistantState(msgs: _messages),
      );
      await finish(tester);
    },
  );

  testWidgets('older reply regeneration asks before replacing later turns', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(menu('a1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从这里重新生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      (c.read(assistantProvider.notifier) as _FixtureAssistant).retries,
      isEmpty,
    );
    await tester.tap(menu('a1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从这里重新生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('丢掉'));
    await tester.pumpAndSettle();
    expect((c.read(assistantProvider.notifier) as _FixtureAssistant).retries, [
      ('u1', null),
    ]);
    await finish(tester);
  });

  testWidgets('mobile keeps its long press sheet', (tester) async {
    await mount(tester, desktop: false);
    expect(find.byTooltip('消息操作'), findsNothing);
    await tester.longPress(find.text('后续提问'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('复制内容'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await finish(tester);
  });

  testWidgets(
    'composer drops stay pending until send and remain enabled for queueing',
    (tester) async {
      await mount(tester);
      final notifier = c.read(assistantProvider.notifier) as _FixtureAssistant;
      final png = Uint8List.fromList(
        img.encodePng(img.Image(width: 4, height: 4)),
      );
      final drop = find.byKey(const ValueKey('assistant-image-drop'));
      final receiver = tester.widget<ImageDropRegion>(drop);
      expect(receiver.enabled, isTrue);
      expect(receiver.multiple, isTrue);
      await receiver.onDrop!([
        PickedImage('canvas.png', png),
      ], ImageDropPayload.image(name: 'canvas.png', load: () async => png));
      await tester.pump();
      expect(notifier.sentImages, isEmpty);
      await tester.tap(find.byTooltip('发送 (Enter) · Shift + Enter 换行'));
      await tester.pump();
      expect(notifier.sentImages.single, png);
      notifier.seed(const AssistantState(msgs: _messages, running: true));
      await tester.pump();
      expect(tester.widget<ImageDropRegion>(drop).enabled, isTrue);
      await tester.widget<ImageDropRegion>(drop).onDrop!([
        PickedImage('queued.png', png),
      ], ImageDropPayload.image(name: 'queued.png', load: () async => png));
      await tester.pump();
      expect(find.text('已添加 1 张图片'), findsOneWidget);
      notifier.seed(const AssistantState(msgs: _messages));
      await finish(tester);
    },
  );

  Future<void> bootState({bool authorized = true, String? base}) async {
    c.dispose();
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        botSessionProvider.overrideWith(() => _TestSession(authorized)),
        assistantEndpointProvider.overrideWithValue(null),
        agentModelsProvider.overrideWith((_) async => const AgentModelList()),
        assistantSettingsProvider.overrideWith(_TestSettings.new),
        rulesLibraryProvider.overrideWith(_TestRules.new),
      ],
    );
    await c.read(assistantSettingsProvider.future);
    if (base != null) await c.read(backendBaseProvider.notifier).save(base);
  }

  test(
    'credentials never enter a queue, retry, history, attachments or the trace',
    () async {
      await bootState();
      final n = c.read(assistantProvider.notifier);
      final before = c.read(assistantProvider);
      var accepted = false;
      await n.send(withKey, onAccepted: () => accepted = true);
      await n.submit(
        withKey,
        images: [Uint8List(0)],
        onAccepted: () => accepted = true,
      );
      await n.retryFrom('u1', text: withKey);
      expect(n.editReply('a1', withKey), isFalse);
      expect(c.read(assistantProvider), same(before));
      expect(accepted, isFalse);
      expect(n.traceCount, 0);
    },
  );

  test(
    'a later safe question cannot replay keys from a legacy conversation',
    () async {
      stores.assistant.initialCurrent = [
        ..._messages,
        const AssistantMsg(
          id: 'old1',
          role: MsgRole.user,
          text: withKey,
          at: 5,
        ),
        const AssistantMsg(
          id: 'old2',
          role: MsgRole.ai,
          text: 'paired response',
          at: 6,
        ),
        const AssistantMsg(
          id: 'old3',
          role: MsgRole.user,
          text: 'paired request',
          at: 7,
        ),
        const AssistantMsg(id: 'old4', role: MsgRole.ai, text: withKey, at: 8),
      ];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = Completer<String>();
      server.listen((request) async {
        if (request.uri.path == '/api/agent/channel') {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          final body = await utf8.decoder.bind(request).join();
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.write('event: final\ndata: {"thinking":"ok"}\n\n');
          if (!received.isCompleted) received.complete(body);
        }
        await request.response.close();
      });
      await bootState(base: 'http://127.0.0.1:${server.port}');
      final n = c.read(assistantProvider.notifier);
      final finished = Completer<void>();
      final subscription = c.listen(assistantProvider, (previous, next) {
        if (previous?.running == true &&
            !next.running &&
            !finished.isCompleted) {
          finished.complete();
        }
      });
      addTearDown(subscription.close);
      await HttpOverrides.runWithHttpOverrides(() async {
        await n.retryFrom('old1');
        expect(c.read(assistantProvider).msgs, hasLength(8));
        await n.send('画一朵花');
        await n.submit(withKey);
        expect(c.read(assistantProvider).queue, isEmpty);
      }, _RealHttp());
      final payload = await received.future.timeout(
        const Duration(seconds: 10),
      );
      await finished.future.timeout(const Duration(seconds: 10));
      expect(payload, isNot(contains('DEMO_ONLY')));
      expect(payload, isNot(contains('paired request')));
      expect(payload, isNot(contains('paired response')));
      expect(payload, contains('第一条提问'));
    },
  );

  test(
    'missing authorization or missing attachment never truncates old messages',
    () async {
      await bootState(authorized: false);
      await c.read(assistantProvider.notifier).retryFrom('u1', text: '新的问题');
      expect(c.read(assistantProvider).msgs.take(4), _messages);
      expect(c.read(assistantProvider).msgs.last.role, MsgRole.error);
      c.dispose();
      stores.assistant.initialCurrent = [
        const AssistantMsg(
          id: 'missing',
          role: MsgRole.user,
          text: '图片问题',
          at: 1,
          imageHash: 'missing-attachment',
        ),
        _messages[1],
      ];
      c = ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(stores)],
      );
      await c.read(assistantProvider.notifier).retryFrom('missing');
      expect(
        c.read(assistantProvider).msgs.take(2),
        stores.assistant.initialCurrent,
      );
      expect(c.read(assistantProvider).msgs.last.text, contains('附件无法读取'));
    },
  );

  test(
    'retry uses only earlier context, keeps attachments, recovers from failure and persists',
    () async {
      final image = Uint8List.fromList([1, 2, 3, 4]);
      final hash = await stores.assistant.putImage(image);
      const resources = {
        'artists': {'A1': 'soft light'},
      };
      stores.assistant.initialCurrent = [
        _messages[0],
        const AssistantMsg(
          id: 'a1',
          role: MsgRole.ai,
          text: '先前回复',
          at: 2,
          resources: resources,
        ),
        AssistantMsg(
          id: 'u2',
          role: MsgRole.user,
          text: '原提问',
          at: 3,
          imageHash: hash,
          withCanvas: true,
        ),
        _messages[3],
        const AssistantMsg(
          id: 'u3',
          role: MsgRole.user,
          text: '不应发出的后续提问',
          at: 5,
        ),
        const AssistantMsg(
          id: 'a3',
          role: MsgRole.ai,
          text: '不应发出的后续回答',
          at: 6,
        ),
      ];
      final requests = <Map<String, dynamic>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.uri.path == '/api/agent/channel') {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        requests.add(
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>,
        );
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        request.response.write(
          requests.length == 1
              ? 'event: error\ndata: {"message":"本地模拟失败"}\n\n'
              : 'event: final\ndata: {"thinking":"重新回答成功"}\n\n',
        );
        await request.response.close();
      });
      await bootState(base: 'http://127.0.0.1:${server.port}');
      c.read(generateProvider.notifier).setPrompts(positive: '当前画布');
      Future<void> waitTurn(Future<void> Function() start) async {
        final finished = Completer<void>();
        final subscription = c.listen(assistantProvider, (previous, next) {
          if (previous?.running == true &&
              !next.running &&
              !finished.isCompleted) {
            finished.complete();
          }
        });
        try {
          await HttpOverrides.runWithHttpOverrides(start, _RealHttp());
          await finished.future.timeout(const Duration(seconds: 10));
        } finally {
          subscription.close();
        }
      }

      await waitTurn(
        () => c.read(assistantProvider.notifier).retryFrom('u2', text: '改后的提问'),
      );
      expect(requests.single['history'], [
        {'role': 'user', 'content': '第一条提问'},
        {'role': 'assistant', 'content': '先前回复'},
      ]);
      final wireText = requests.single['user_request'] as String;
      expect(wireText.split('\n').first, '改后的提问');
      expect(wireText, contains('全局负面提示词已锁定'));
      expect(requests.single['image_b64'], base64Encode(image));
      expect(requests.single['current_positive'], '当前画布');
      // The reference scope is off. Keep the ordinary dialogue, but do
      // not resend the earlier lookup when retrying or restoring a chat.
      expect((requests.single['resources'] as Map?)?['artists'] ?? {}, isEmpty);
      expect(jsonEncode(requests.single), isNot(contains('soft light')));
      expect(c.read(assistantProvider).msgs.map((m) => m.text), [
        '第一条提问',
        '先前回复',
        '改后的提问',
        '本地模拟失败',
      ]);
      await waitTurn(() => c.read(assistantProvider.notifier).retryLast());
      expect(requests.last['history'], requests.first['history']);
      expect(requests.last['image_b64'], base64Encode(image));
      stores.assistant.flush();
      await stores.assistant.idle;
      await stores.assistant.load();
      expect(stores.assistant.initialCurrent.last.text, '重新回答成功');
      expect(stores.assistant.initialCurrent[2].imageHash, hash);
      expect(
        stores.assistant.initialCurrent.map((m) => m.id),
        isNot(contains('u3')),
      );
    },
  );
}
