import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/net/anlas_provider.dart';
import 'package:plana_app/core/net/backend_client.dart';
import 'package:plana_app/core/net/nai_client.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/ui/image_drop.dart';
import 'package:plana_app/core/util/image_pick.dart';
import 'support/automation_notice.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/util/prompt_block.dart';
import 'package:plana_app/l10n/l10n.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/widgets/generation_cost_pill.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/assistant/custom_endpoint.dart';
import 'package:plana_app/features/assistant/assistant_mode.dart';
import 'package:plana_app/features/assistant/assistant_models.dart';
import 'package:plana_app/features/assistant/assistant_page.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/preset_rules.dart';
import 'package:plana_app/features/assistant/widgets/proposal_actions.dart';
import 'package:plana_app/features/assistant/widgets/proposal_sheet.dart';
import 'package:plana_app/features/assistant/widgets/result_strip.dart';
import 'package:plana_app/features/assistant/widgets/conversation_navigation.dart';
import 'package:plana_app/features/editor/data/suggestions.dart';
import 'package:plana_app/features/editor/data/tag_translation_service.dart';
import 'package:plana_app/features/generate/widgets/anlas_panel.dart';

class _FixtureAssistant extends AssistantNotifier {
  void seed(AssistantState initial) => state = initial;
  Completer<void>? delayedSubmit;
  int delayedCalls = 0;

  @override
  Future<void> submit(
    String text, {
    Uint8List? image,
    List<Uint8List> images = const [],
    bool askPlana = false,
    bool withCanvas = false,
    void Function()? onAccepted,
  }) {
    if (delayedSubmit == null) {
      return super.submit(
        text,
        image: image,
        images: images,
        askPlana: askPlana,
        withCanvas: withCanvas,
        onAccepted: onAccepted,
      );
    }
    delayedCalls++;
    onAccepted?.call();
    return delayedSubmit!.future;
  }
}

class _FixedAnlas extends AnlasNotifier {
  int refreshes = 0;
  @override
  Future<NaiSubscription?> build() async => (
    anlas: 35738,
    fixedAnlas: 0,
    purchasedAnlas: 35738,
    isOpus: true,
    tier: 3,
    usage: (
      purchasedPercent: 0.0,
      percent: 100.0,
      isNegative: false,
      secondsToNextPct: 6000,
      accounts: 1,
    ),
  );
  @override
  Future<void> refresh() async {
    refreshes++;
  }
}

class _NoQuota extends NaiQuotaNotifier {
  @override
  Future<NaiQuota?> build() async => null;
  @override
  Future<void> refresh() async {}
}

const _current = [
  AssistantMsg(id: 'ask', role: MsgRole.user, text: '画一个站在樱花树下的猫娘', at: 1),
  AssistantMsg(
    id: 'reply',
    role: MsgRole.ai,
    text: '樱花树下,微风吹起花瓣。',
    at: 2,
    draw: DrawProposal(
      positive:
          '1girl, cat ears, white hair, red eyes, cherry blossoms, falling petals, outdoors, spring, sunlight',
    ),
  ),
];

ArchivedSession _session(int id, String title) => ArchivedSession(
  id: id,
  at: id,
  msgs: [
    AssistantMsg(id: 'ask-$id', role: MsgRole.user, text: title, at: id),
    AssistantMsg(
      id: 'reply-$id',
      role: MsgRole.ai,
      text: '已经为你整理好了提示词。',
      at: id + 1,
    ),
  ],
);

void main() {
  late AppStores stores;
  late ProviderContainer c;
  late bool authorized;
  final capture = GlobalKey();
  setUpAll(() async {
    if (!Platform.isWindows) return;
    for (final font in [
      ('Microsoft YaHei', r'C:\Windows\Fonts\msyh.ttc'),
      ('Segoe UI', r'C:\Windows\Fonts\segoeui.ttf'),
      ('monospace', r'C:\Windows\Fonts\consola.ttf'),
      (
        'MaterialIcons',
        r'D:\Android\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
      ),
    ]) {
      final file = File(font.$2);
      if (await file.exists()) {
        await (FontLoader(
          font.$1,
        )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
  });
  setUp(() async {
    authorized = true;
    for (final entry in const {
      '1girl': '单人女性',
      'cat ears': '猫耳',
      'white hair': '白发',
      'red eyes': '红瞳',
      'cherry blossoms': '樱花',
      'falling petals': '落花',
      'outdoors': '户外',
      'spring': '春天',
      'sunlight': '阳光',
    }.entries) {
      cacheTagMeta(entry.key, trans: entry.value);
    }
    stores = await storesWithAutomationNotice();
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        assistantBotAuthorizedProvider.overrideWith((ref) => authorized),
        assistantProvider.overrideWith(_FixtureAssistant.new),
        anlasProvider.overrideWith(_FixedAnlas.new),
        naiQuotaProvider.overrideWith(_NoQuota.new),
        tagTranslationServiceProvider.overrideWith((ref) {
          final service = TagTranslationService(enabled: false, baseUrl: '');
          ref.onDispose(service.dispose);
          return service;
        }),
        defaultRulesProvider.overrideWith(
          (ref, family) async => const DefaultRules(
            name: 'Test',
            author: '',
            version: '1',
            rules: [],
          ),
        ),
        agentModelsProvider.overrideWith(
          (ref) async => const AgentModelList(
            active: 'one',
            choices: [
              AgentModelChoice(key: 'one', name: 'DeepSeek v4.1 Flash'),
              AgentModelChoice(key: 'two', name: 'Model Two'),
            ],
          ),
        ),
      ],
    );
    (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
      AssistantState(
        msgs: _current,
        sessions: [
          _session(100, '森林中的小屋'),
          _session(200, '雨天的咖啡馆'),
          _session(300, '星空下的旅行'),
        ],
      ),
    );
  });
  tearDown(() {
    c.dispose();
    stores.flushNow();
  });

  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    bool embedded = false,
    double embeddedWidth = 400,
    double scale = 1,
    bool dark = false,
    Locale? locale,
    Widget? body,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: RepaintBoundary(
          key: capture,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: locale,
            supportedLocales: locale == null
                ? const [Locale('en')]
                : kSupportedLocales,
            localizationsDelegates: locale == null
                ? null
                : AppLocalizations.localizationsDelegates,
            theme: (dark ? AppTheme.dark() : AppTheme.light()).copyWith(
              platform: TargetPlatform.windows,
              textTheme: (dark ? AppTheme.dark() : AppTheme.light()).textTheme
                  .apply(
                    fontFamily: 'Microsoft YaHei',
                    fontFamilyFallback: const ['Segoe UI'],
                  ),
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body:
                  body ??
                  (embedded
                      ? Align(
                          alignment: Alignment.topRight,
                          child: SizedBox(
                            width: embeddedWidth,
                            child: MediaQuery(
                              data: MediaQueryData(
                                size: Size(embeddedWidth, size.height),
                                textScaler: TextScaler.linear(scale),
                              ),
                              child: const AssistantPage(embedded: true),
                            ),
                          ),
                        )
                      : const AssistantPage()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> screenshot(WidgetTester tester, String name) async {
    if (Platform.environment['PLANA_DESKTOP_CAPTURE'] != '1') return;
    final disabled = debugDisableShadows;
    try {
      debugDisableShadows = false;
      for (final render in tester.allRenderObjects) {
        render.markNeedsPaint();
      }
      await tester.pump();
      await tester.runAsync(() async {
        final boundary =
            capture.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/windows-validation/$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    } finally {
      debugDisableShadows = disabled;
    }
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  }

  final options = key('assistant-composer-options');
  void expectInRow(WidgetTester tester, Finder button) {
    expect(
      tester.getCenter(button).dy,
      closeTo(tester.getCenter(options).dy, 1),
    );
  }

  Future<void> wheel(WidgetTester tester, Offset delta, {Offset? at}) async {
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: at ?? tester.getCenter(options),
        kind: PointerDeviceKind.mouse,
        scrollDelta: delta,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> selectComposerModel(
    WidgetTester tester, {
    bool image = false,
  }) async {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    const endpoint = CustomEndpoint(
      id: 'options',
      name: 'Test',
      format: AgentApiFormat.openai,
      baseUrl: 'https://example.invalid/v1',
      apiKey: 'test',
      model: 'example',
      imageModels: ['picture'],
    );
    await tester.runAsync(() async {
      await c.read(customEndpointsProvider.future);
      await c.read(customEndpointsProvider.notifier).put(endpoint);
      final model = image
          ? '$kImageKeyPrefix${customModelKey(endpoint.id, 'picture')}'
          : customModelKey(endpoint.id, endpoint.model);
      await c.read(assistantModelPrefProvider.notifier).set(model);
    });
  }

  for (final embedded in [false, true]) {
    testWidgets(
      'Ask Plana toggle accepts typing immediately without a second click, embedded=$embedded',
      (tester) async {
        await mount(tester, embedded: embedded, embeddedWidth: 320);
        final field = key('assistant-input');
        final editor = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        Future<void> toggle(Finder target) async {
          await tester.tap(target, kind: PointerDeviceKind.mouse);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          final current = tester.state<EditableTextState>(editor);
          expect(current.widget.focusNode.hasPrimaryFocus, isTrue);
          expect(current.widget.controller.selection.isValid, isTrue);
          expect(
            tester.testTextInput.hasAnyClients,
            isTrue,
            reason: 'typing must reach the visible field',
          );
          expect(tester.testTextInput.isVisible, isTrue);
          expect(
            current.cursorCurrentlyVisible,
            isTrue,
            reason: 'caret should start visible',
          );
        }

        for (var cycle = 0; cycle < 3; cycle++) {
          await toggle(key('ask-plana'));
          tester.testTextInput.enterText('问功能$cycle');
          await tester.pumpAndSettle();
          expect(find.text('问功能$cycle'), findsOneWidget);
          await toggle(key(embedded ? 'ask-plana' : 'ask-plana-exit'));
          expect(find.text('问功能$cycle'), findsOneWidget);
          tester.testTextInput.enterText('');
          await tester.pumpAndSettle();
        }
        await finish(tester);
      },
    );

    testWidgets(
      'Ask Plana can take focus with no chat provider, embedded=$embedded',
      (tester) async {
        authorized = false;
        c.invalidate(assistantBotAuthorizedProvider);
        await mount(tester, embedded: embedded, embeddedWidth: 320);
        final field = key('assistant-input');
        expect(tester.widget<TextField>(field).enabled, isFalse);
        await tester.tap(key('ask-plana'), kind: PointerDeviceKind.mouse);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.widget<TextField>(field).enabled, isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        tester.testTextInput.enterText('支持什么');
        await tester.pump();
        expect(find.text('支持什么'), findsOneWidget);
        await finish(tester);
      },
    );

    testWidgets(
      'Ask Plana keeps an active editing selection, embedded=$embedded',
      (tester) async {
        await mount(tester, embedded: embedded, embeddedWidth: 320);
        final field = key('assistant-input');
        await tester.tap(field, kind: PointerDeviceKind.mouse);
        await tester.pump();
        const draft = TextEditingValue(
          text: '继续输入',
          selection: TextSelection.collapsed(offset: 2),
        );
        tester.testTextInput.updateEditingValue(draft);
        await tester.pump();
        for (final target in [
          'ask-plana',
          embedded ? 'ask-plana' : 'ask-plana-exit',
        ]) {
          await tester.tap(key(target), kind: PointerDeviceKind.mouse);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          expect(tester.widget<TextField>(field).controller!.value, draft);
          expect(tester.testTextInput.hasAnyClients, isTrue);
        }
        await finish(tester);
      },
    );

    testWidgets(
      'one mouse click focuses Ask Plana including its inner margins, embedded=$embedded',
      (tester) async {
        await mount(tester, embedded: embedded, embeddedWidth: 340);
        await tester.tap(key('ask-plana'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        final field = find.byType(TextField).last;
        final focus = tester.widget<TextField>(field).focusNode!;
        final composer = tester.getRect(key('assistant-composer'));
        final box = tester.getRect(field);
        final send = tester.getRect(key('assistant-send-action'));
        for (final point in [
          box.center,
          Offset(composer.left + 9, box.center.dy),
          if (!embedded) Offset(box.center.dx, send.center.dy),
          if (!embedded) Offset(box.center.dx, composer.bottom - 4),
          if (embedded) Offset(send.left - 4, send.center.dy),
          if (embedded) Offset(box.center.dx, composer.bottom - 4),
        ]) {
          focus.unfocus();
          await tester.pumpAndSettle();
          expect(focus.hasPrimaryFocus, isFalse);
          await tester.tapAt(point, kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          expect(
            focus.hasPrimaryFocus,
            isTrue,
            reason: 'single click at $point',
          );
          expect(tester.testTextInput.isVisible, isTrue);
        }
        tester.testTextInput.enterText('输入测试');
        await tester.pumpAndSettle();
        expect(find.text('输入测试'), findsOneWidget);
        expect(focus.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('输入测试'), findsOneWidget);
        expect(key('ask-plana-suggestions'), findsNothing);
        final normalField = tester.getRect(key('assistant-input'));
        focus.unfocus();
        await tester.pumpAndSettle();
        await tester.tapAt(
          embedded
              ? normalField.center
              : Offset(normalField.center.dx, send.center.dy),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        await finish(tester);
      },
    );

    testWidgets(
      'Ask Plana survives updates in one conversation, embedded=$embedded',
      (tester) async {
        await mount(tester, embedded: embedded);
        await tester.tap(key('ask-plana'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        final field = find.byType(TextField).last;
        expect(
          tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        final fixture = c.read(assistantProvider.notifier) as _FixtureAssistant;
        final current = c.read(assistantProvider);
        fixture.seed(current.copyWith(changedUnseen: !current.changedUnseen));
        await tester.pumpAndSettle();
        expect(key('ask-plana-suggestions'), findsOneWidget);
        expect(
          tester.widget<TextField>(field).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        fixture.openSession(100);
        await tester.pumpAndSettle();
        expect(key('ask-plana-suggestions'), findsNothing);
        await finish(tester);
      },
    );

    testWidgets(
      'Ask Plana keeps the selected model and draft, embedded=$embedded',
      (tester) async {
        await selectComposerModel(tester, image: embedded);
        final original = c.read(effectiveAssistantModelKeyProvider);
        (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
          const AssistantState(msgs: []),
        );
        await mount(
          tester,
          size: embedded ? const Size(340, 780) : const Size(1160, 740),
          embedded: embedded,
          embeddedWidth: 340,
          scale: embedded ? 1.4 : 1,
        );
        final button = key('ask-plana');
        final start = embedded
            ? null
            : tester.getRect(key('assistant-composer'));
        final before = tester.getRect(button);
        final restingSend = tester.getRect(key('assistant-send-action'));
        if (!embedded) await screenshot(tester, 'ask-plana-off');
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('支持范围'), findsOneWidget);
        expect(find.text('复用提示词'), findsOneWidget);
        expect(find.text('临时图库'), findsOneWidget);
        final composer = tester.getRect(key('assistant-composer'));
        final examples = tester.getRect(key('ask-plana-suggestions'));
        final field = tester.getRect(key('assistant-input'));
        final actions = tester.getRect(key('ask-plana-actions'));
        final send = tester.getRect(key('assistant-send-action'));
        expect(actions.bottom, lessThanOrEqualTo(field.top));
        expect(key('assistant-composer-model'), findsNothing);
        expect(find.text('问 Plana'), findsOneWidget);
        if (embedded) {
          expect(composer.bottom - send.bottom, closeTo(8, 1));
          final status = tester.getRect(key('ask-plana-header'));
          expect(status.top, greaterThanOrEqualTo(composer.top));
          expect(status.bottom, lessThanOrEqualTo(examples.top));
          expect(field.right, lessThanOrEqualTo(send.left));
          expect(field.bottom, closeTo(composer.bottom, 1));
          expect(
            tester.getBottomLeft(key('assistant-paste-image')).dy,
            lessThanOrEqualTo(field.top),
          );
          expect(options, findsNothing);
          expect(
            tester.getSize(find.byType(TextField).last).width,
            greaterThan(220),
          );
          expect(find.text('临时图库').hitTestable(), findsOneWidget);
        } else {
          expect(composer, start);
          expect(send, restingSend);
          expect(key('ask-plana-header'), findsNothing);
          expect(key('ask-plana-exit').hitTestable(), findsOneWidget);
          expect(key('ask-plana-status'), findsOneWidget);
          expectInRow(tester, button);
          expect(tester.getRect(button).left, closeTo(before.left, 1));
          expect(
            tester.getRect(button).bottom,
            lessThanOrEqualTo(examples.top),
          );
          expect(examples.bottom, lessThanOrEqualTo(composer.top));
          expect(tester.getRect(button).height, closeTo(before.height, 1));
          expect(tester.getRect(button).width, lessThan(before.width + 40));
          expect(
            tester.getTopLeft(key('assistant-paste-image')).dy,
            greaterThanOrEqualTo(field.bottom),
          );
          expect(key('assistant-option-canvas').hitTestable(), findsNothing);
          expect(key('assistant-option-mode').hitTestable(), findsNothing);
        }
        expect(tester.takeException(), isNull);
        await screenshot(tester, embedded ? 'ask-plana-sidebar' : 'ask-plana');
        if (embedded) {
          await tester.runAsync(
            () => c
                .read(assistantSettingsProvider.notifier)
                .patch(
                  (s) => s.copyWith(
                    showSidebarImagePicker: false,
                    showSidebarHistoryPicker: false,
                    showSidebarClipboardButton: false,
                  ),
                ),
          );
          await tester.pumpAndSettle();
          expect(key('assistant-paste-image'), findsNothing);
          expect(
            tester.getRect(key('assistant-composer')).height,
            lessThan(composer.height),
          );
          await screenshot(tester, 'ask-plana-compact');
        }
        final drop = tester
            .widget<ImageDropRegion>(key('assistant-image-drop'))
            .onDrop!;
        final png = File('assets/app_icon.png').readAsBytesSync();
        if (Platform.environment['PLANA_DESKTOP_CAPTURE'] == '1') {
          await tester.runAsync(
            () => precacheImage(
              ResizeImage(MemoryImage(png), width: 128),
              tester.element(key('assistant-composer')),
            ),
          );
        }
        await drop([
          PickedImage('plana-ui.png', png),
        ], ImageDropPayload.files(['plana-ui.png']));
        await tester.pumpAndSettle();
        expect(find.text('识别截图').hitTestable(), findsOneWidget);
        expect(find.textContaining('不传原图'), findsOneWidget);
        expect(find.text('支持范围'), findsNothing);
        expect(
          tester.getRect(key('assistant-composer')).bottom,
          closeTo(composer.bottom, 1),
        );
        expect(
          tester.getBottomLeft(find.text('已添加 1 张图片')).dy,
          lessThan(
            tester.getTopLeft(embedded ? key('ask-plana-header') : options).dy,
          ),
        );
        await screenshot(
          tester,
          embedded ? 'ask-plana-image-sidebar' : 'ask-plana-image',
        );
        await tester.enterText(find.byType(TextField).last, '保留我的草稿');
        await tester.pumpAndSettle();
        expect(find.text('支持范围'), findsNothing);
        if (!embedded) expect(tester.getRect(key('assistant-composer')), start);
        await tester.tap(
          embedded ? button : key('ask-plana-exit'),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.text('保留我的草稿'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(key('assistant-input'))
              .focusNode!
              .hasPrimaryFocus,
          isTrue,
        );
        if (!embedded) {
          expect(key('assistant-option-canvas').hitTestable(), findsOneWidget);
          expect(key('assistant-composer-model'), findsOneWidget);
          expect(key('ask-plana-exit'), findsNothing);
        }
        expect(c.read(effectiveAssistantModelKeyProvider), original);
        expect(tester.takeException(), isNull);
        await finish(tester);
      },
    );
  }

  for (final lang in ['en', 'ja']) {
    testWidgets('compact Ask Plana stays tappable at high text scale ($lang)', (
      tester,
    ) async {
      await selectComposerModel(tester);
      await mount(
        tester,
        size: const Size(520, 540),
        locale: Locale(lang),
        scale: 1.4,
      );
      final start = tester.getBottomRight(key('assistant-send-action'));
      await tester.tap(key('ask-plana'));
      await tester.pumpAndSettle();
      expect(key('ask-plana-exit').hitTestable(), findsOneWidget);
      expect(key('ask-plana-suggestions'), findsOneWidget);
      expect(tester.getBottomRight(key('assistant-send-action')), start);
      expect(tester.takeException(), isNull);
      await tester.tap(key('ask-plana-exit'));
      await tester.pumpAndSettle();
      expect(key('assistant-composer-model'), findsOneWidget);
      await finish(tester);
    });

    testWidgets(
      'the $lang sidebar keeps all composer options on one wheel-scrollable row',
      (tester) async {
        await selectComposerModel(tester);
        c.read(generateProvider.notifier).setPrompts(positive: 'forest');
        final locale = Locale(lang);
        Future<void> show(double scale) => mount(
          tester,
          size: const Size(330, 780),
          embedded: true,
          embeddedWidth: 330,
          locale: locale,
          scale: scale,
        );
        await show(1);
        final canvas = key('assistant-option-canvas');
        final mode = key('assistant-option-mode');
        final thinking = key('assistant-option-thinking');
        final l = tester.element(canvas).l10n;
        for (final button in [canvas, mode, thinking]) {
          expectInRow(tester, button);
        }
        expect(canvas.hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: canvas, matching: find.text(l.quoteCanvas)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: thinking, matching: find.text(l.thinkAuto)),
          findsOneWidget,
        );
        expect(find.byTooltip(l.quoteCanvasPrompts), findsOneWidget);
        expect(
          find.byTooltip(l.thinkingLevelTooltip(l.thinkAuto)),
          findsOneWidget,
        );
        await screenshot(tester, 'assistant-composer-options-$lang');
        await tester.tap(canvas);
        await tester.pumpAndSettle();
        expect(tester.widget<InputChip>(canvas).selected, isTrue);
        await wheel(tester, const Offset(0, 800));
        expect(thinking.hitTestable(), findsOneWidget);
        await tester.tap(thinking);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, l.thinkHigh));
        await tester.pumpAndSettle();
        expect(
          c.read(assistantSettingsProvider).requireValue.thinkLevel,
          ThinkLevel.high,
        );
        expect(
          find.byTooltip(l.thinkingLevelTooltip(l.thinkHigh)),
          findsOneWidget,
        );
        await tester.ensureVisible(mode);
        await tester.tap(mode);
        await tester.pumpAndSettle();
        expect(find.widgetWithText(ListTile, l.modeNatural), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        // Large text and the fourth control must not increase the row count.
        (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
          const AssistantState(),
        );
        await show(1.4);
        final temporary = key('assistant-embedded-temporary');
        for (final button in [canvas, mode, thinking, temporary]) {
          expectInRow(tester, button);
        }
        await wheel(tester, const Offset(0, -1200));
        expect(canvas.hitTestable(), findsOneWidget);
        expect(temporary.hitTestable(), findsNothing);
        final left = tester.getTopLeft(canvas);
        await wheel(
          tester,
          const Offset(0, 180),
          at: tester.getCenter(find.byType(TextField).last),
        );
        expect(tester.getTopLeft(canvas), left);
        await wheel(tester, const Offset(0, 1200));
        expect(temporary.hitTestable(), findsOneWidget);
        expect(tester.getTopLeft(canvas).dx, lessThan(left.dx));
        await wheel(tester, const Offset(-1200, 0));
        expect(tester.getTopLeft(canvas), left);
        await finish(tester);
      },
    );

    testWidgets(
      'the $lang image options scroll to the count selector with a plain wheel',
      (tester) async {
        await selectComposerModel(tester, image: true);
        await mount(
          tester,
          embedded: true,
          embeddedWidth: 330,
          size: const Size(330, 780),
          locale: Locale(lang),
          scale: 1.4,
        );
        final l = tester.element(options).l10n;
        expect(find.byTooltip(l.imageModelField), findsOneWidget);
        final size = find.widgetWithText(
          FilterChip,
          l.resolutionChip(l.imageAuto),
        );
        final ratio = find.widgetWithText(
          FilterChip,
          l.aspectChip(l.imageAuto),
        );
        final count = find.widgetWithText(FilterChip, l.imagesN(1));
        for (final button in [size, ratio, count]) {
          expectInRow(tester, button);
        }
        expect(count.hitTestable(), findsNothing);
        await wheel(tester, const Offset(0, 1200));
        expect(count.hitTestable(), findsOneWidget);
        await tester.tap(count);
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.imagesN(2)));
        await tester.pumpAndSettle();
        expect(c.read(assistantSettingsProvider).requireValue.imageCount, 2);
        await wheel(tester, const Offset(0, -1200));
        expect(size.hitTestable(), findsOneWidget);
        await mount(
          tester,
          embedded: true,
          embeddedWidth: 600,
          locale: Locale(lang),
        );
        expect(
          find.descendant(
            of: key('assistant-model-button'),
            matching: find.text(l.imageModelField),
          ),
          findsOneWidget,
        );
        await finish(tester);
      },
    );

    testWidgets(
      'import and undo share the first row in the narrow $lang assistant',
      (tester) async {
        final locale = Locale(lang);
        await mount(tester, embedded: true, embeddedWidth: 330, locale: locale);
        final actions = find.byType(ProposalActions);
        final l = tester.element(actions).l10n;
        Finder action(String label) => find
            .ancestor(
              of: find.descendant(of: actions, matching: find.text(label)),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            )
            .first;
        Rect rect(String label) => tester.getRect(action(label));
        expect(
          find.descendant(of: actions, matching: find.text(l.undo)),
          findsNothing,
        );
        expect(
          rect(l.importLabel).center.dy,
          closeTo(rect(l.generate).center.dy, 1),
        );
        await tester.tap(action(l.importLabel));
        await tester.pumpAndSettle();
        void expectPaired() {
          final imported = rect(l.imported);
          final undo = rect(l.undo);
          final generate = rect(l.generate);
          expect(imported.center.dy, closeTo(undo.center.dy, 1));
          expect(undo.left - imported.right, greaterThanOrEqualTo(7.9));
          expect(generate.top - imported.bottom, greaterThanOrEqualTo(7.9));
          expect(generate.left, closeTo(imported.left, 1));
          expect(undo.right, closeTo(tester.getRect(actions).right, 1));
        }

        expectPaired();
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        await screenshot(tester, 'assistant-proposal-narrow-$lang');
        await mount(
          tester,
          embedded: true,
          embeddedWidth: 330,
          locale: locale,
          scale: 1.3,
        );
        expectPaired();
        await mount(tester, locale: locale);
        expect(
          rect(l.imported).center.dy,
          closeTo(rect(l.generate).center.dy, 1),
        );
        expect(rect(l.generate).center.dy, closeTo(rect(l.undo).center.dy, 1));
        expect(rect(l.generate).left, greaterThan(rect(l.imported).right));
        expect(rect(l.undo).left, greaterThan(rect(l.generate).right));
        await tester.tap(action(l.undo));
        await tester.pumpAndSettle();
        expect(action(l.importLabel), findsOneWidget);
        expect(
          find.descendant(of: actions, matching: find.text(l.undo)),
          findsNothing,
        );
        await finish(tester);
      },
    );
  }

  testWidgets('sidebar message menus open at the long-press position', (
    tester,
  ) async {
    (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
      AssistantState(
        msgs: _current,
        queue: [
          QueuedAsk(
            id: 'waiting',
            text: 'Queued message',
            at: 3,
            images: [img.encodePng(img.Image(width: 2, height: 2))],
            sourceCanvasId: 'test-canvas',
            sourceState: c.read(generateProvider),
            mode: AssistantMode.normal,
          ),
        ],
      ),
    );
    await mount(tester, embedded: true, size: const Size(1440, 880));
    final reply = tester.getRect(
      find.text(_current.last.text, findRichText: true),
    );
    for (final point in [
      tester.getCenter(find.text(_current.first.text)),
      reply.centerLeft + const Offset(3, 0),
      reply.centerRight - const Offset(3, 0),
      tester.getCenter(find.text('Queued message')),
      tester.getCenter(key('assistant-queued-image-waiting-0')),
    ]) {
      await tester.longPressAt(point, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final items = find.byType(PopupMenuItem<String>);
      expect(items, findsAtLeastNWidgets(2));
      final bounds = tester
          .getRect(items.first)
          .expandToInclude(tester.getRect(items.last));
      expect(
        bounds.inflate(10).contains(point),
        isTrue,
        reason: 'Long press at $point opened the menu at $bounds',
      );
      expect(
        [bounds.left, bounds.right].any((edge) => (edge - point.dx).abs() <= 2),
        isTrue,
        reason: 'Menu must open beside the press at $point',
      );
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
    }
    await finish(tester);
  });

  for (final language in ['en', 'ja']) {
    for (final inline in [false, true]) {
      testWidgets(
        'proposal details, controls and live estimate in $language, inline=$inline',
        (tester) async {
          final locale = Locale(language);
          final l = lookupAppLocalizations(locale);
          const msg = AssistantMsg(
            id: 'changes',
            role: MsgRole.ai,
            text: '',
            at: 2,
            draw: DrawProposal(
              section: '凉的场景',
              positive: 'cat ears, sunlight',
              characters: [AgentCharacter(name: '凉', positive: '')],
              blocks: [
                PromptBlock(
                  kind: PromptBlockKind.style,
                  name: 'D33',
                  text: 'sunlight',
                  start: 10,
                ),
              ],
            ),
          );
          (c.read(assistantProvider.notifier) as _FixtureAssistant).seed(
            const AssistantState(msgs: [msg]),
          );
          await mount(
            tester,
            locale: locale,
            scale: 1.2,
            size: const Size(440, 820),
            body: SingleChildScrollView(
              child: SizedBox(
                width: 290,
                child: ResultStrip(
                  msg: msg,
                  prev: const DrawProposal(positive: 'cat ears, red eyes'),
                  inlineDetails: inline,
                  showInlineActions: true,
                ),
              ),
            ),
          );
          await tester.tap(find.text(l.expand));
          await tester.pumpAndSettle();
          expect(find.text(l.proposalAddedCount(1)), findsOneWidget);
          expect(find.text(l.proposalRemovedCount(1)), findsOneWidget);
          expect(find.text(l.fullPrompt), findsOneWidget);
          expect(find.text(l.emptyParen), findsOneWidget);
          expect(find.text('D33 · ${l.catStyle}'), findsOneWidget);
          expect(find.text('凉的场景'), findsOneWidget);
          expect(find.text('凉'), findsOneWidget);
          final pills = find.byType(GenerationCostPill);
          expect(
            tester
                .widgetList<GenerationCostPill>(pills)
                .every((p) => p.cost == 0),
            isTrue,
          );
          final gen = c.read(generateProvider.notifier);
          gen.applyParams(c.read(generateProvider).params.copyWith(steps: 40));
          await tester.pumpAndSettle();
          expect(tester.widgetList<GenerationCostPill>(pills), isNotEmpty);
          expect(
            tester
                .widgetList<GenerationCostPill>(pills)
                .every((p) => p.cost > 0),
            isTrue,
          );
          expect(tester.takeException(), isNull);
          await screenshot(
            tester,
            'bot-proposal-$language-${inline ? 'inline' : 'sheet'}',
          );
          await finish(tester);
        },
      );
    }
  }

  testWidgets(
    'main assistant keeps history at left and model inside the composer',
    (tester) async {
      await mount(tester);
      expect(find.text('AI 助手'), findsNothing);
      expect(
        tester.widget<Text>(key('assistant-conversation-title')).data,
        _current.first.text,
      );
      expect(
        tester.getRect(key('assistant-main-settings')).right,
        greaterThan(1180),
      );
      expect(key('assistant-tick-navigation'), findsOneWidget);
      final sidebar = key('assistant-history-sidebar');
      expect(sidebar, findsOneWidget);
      expect(tester.getRect(sidebar).left, 0);
      final composer = find.widgetWithText(TextField, '想画什么、想改哪里…');
      final model = key('assistant-composer-model');
      final box = tester.getRect(key('assistant-composer'));
      expect(box.contains(tester.getRect(model).topLeft), isTrue);
      expect(box.contains(tester.getRect(model).bottomRight), isTrue);
      expect(box.contains(tester.getRect(composer).center), isTrue);
      final longModel = tester.getRect(key('assistant-model-button'));
      final send = tester.getRect(
        find.byTooltip('发送 (Enter) · Shift + Enter 换行'),
      );
      expect(longModel.width, lessThan(220));
      expect(send.left - longModel.right, closeTo(8, 1));
      await tester.enterText(composer, '还没发送的草稿');
      await tester.enterText(key('assistant-history-search'), '森林');
      await tester.pumpAndSettle();
      expect(key('assistant-session-100'), findsOneWidget);
      expect(key('assistant-session-200'), findsNothing);
      await tester.enterText(key('assistant-history-search'), '');
      await tester.tap(key('assistant-session-100'));
      await tester.pumpAndSettle();
      expect(c.read(assistantProvider).msgs.first.text, '森林中的小屋');
      expect(
        tester.widget<Text>(key('assistant-conversation-title')).data,
        '森林中的小屋',
      );
      expect(
        c.read(assistantProvider).sessions.any((s) => s.msgs.first.id == 'ask'),
        isTrue,
      );
      expect(tester.widget<TextField>(composer).controller!.text, '还没发送的草稿');
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.text('DeepSeek v4.1 Flash'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(key('assistant-model-two')).bottom,
        lessThanOrEqualTo(800),
      );
      await tester.tap(key('assistant-model-two'));
      await tester.pumpAndSettle();
      expect(c.read(assistantModelProvider)?.key, 'two');
      final shortModel = tester.getRect(key('assistant-model-button'));
      expect(shortModel.width, lessThan(longModel.width));
      expect(shortModel.right, longModel.right);
      await screenshot(tester, 'windows13-assistant-model');
      await tester.tap(find.widgetWithText(FilledButton, '新对话'));
      await tester.pumpAndSettle();
      expect(c.read(assistantProvider).msgs, isEmpty);
      expect(
        tester.widget<Text>(key('assistant-conversation-title')).data,
        '新对话',
      );
      expect(
        c.read(assistantProvider).sessions.any((s) => s.title == '森林中的小屋'),
        isTrue,
      );
      await finish(tester);
    },
  );

  for (final embedded in [false, true]) {
    testWidgets(
      'history has stable rows, external pins and anchored actions: embedded=$embedded',
      (tester) async {
        await mount(tester, embedded: embedded);
        Future<void> showHistory() async {
          if (embedded) {
            await tester.tap(find.byTooltip('历史会话'));
            await tester.pumpAndSettle();
          }
        }

        await showHistory();
        expect(
          key('assistant-session-1'),
          findsOneWidget,
        ); // Current is in the same list.
        expect(find.byTooltip('删除会话'), findsNothing);
        final beforeY = tester.getTopLeft(key('assistant-session-200')).dy;
        await tester.tap(key('assistant-session-200'));
        await tester.pumpAndSettle();
        await showHistory();
        expect(tester.getTopLeft(key('assistant-session-200')).dy, beforeY);
        Future<void> rightClickSession() async {
          final point =
              tester.getTopLeft(key('assistant-session-100')) +
              const Offset(22, 15);
          await tester.tapAt(
            point,
            buttons: kSecondaryMouseButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          final firstItem = tester.getRect(key('assistant-session-pin'));
          expect(
            point.dx,
            inInclusiveRange(firstItem.left - 10, firstItem.right + 10),
          );
          expect(firstItem.top, closeTo(point.dy, 10));
          expect(key('assistant-session-rename'), findsOneWidget);
          expect(key('assistant-session-delete'), findsOneWidget);
        }

        await rightClickSession();
        expect(c.read(assistantProvider).currentSession?.id, 200);
        await tester.tap(key('assistant-session-pin'));
        await tester.pumpAndSettle();
        await rightClickSession();
        expect(
          find.descendant(
            of: key('assistant-session-pin'),
            matching: find.text('取消置顶'),
          ),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(key('assistant-session-rename'), findsNothing);
        await rightClickSession();
        await tester.tap(key('assistant-session-pin'));
        await tester.pumpAndSettle();
        // The separate pin button still acts on the row without opening it.
        await tester.tap(key('assistant-session-pin-100'));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(key('assistant-session-100')).dy,
          lessThan(tester.getTopLeft(key('assistant-session-300')).dy),
        );
        final anchor = tester.getRect(key('assistant-session-menu-100'));
        await tester.tap(key('assistant-session-menu-100'));
        await tester.pumpAndSettle();
        final popovers = key('desktop-popover');
        final panel = tester.getRect(popovers.last);
        expect(panel.top, closeTo(anchor.bottom + 8, 1));
        expect(panel.width, 200);
        expect(key('assistant-session-rename'), findsOneWidget);
        expect(key('assistant-session-delete'), findsOneWidget);
        await screenshot(
          tester,
          'assistant-history-actions-${embedded ? 'sidebar' : 'main'}-20261110',
        );
        await tester.tap(key('assistant-session-rename'));
        await tester.pumpAndSettle();
        await tester.enterText(key('assistant-session-name'), '重命名的猫猫会话');
        await tester.tap(find.widgetWithText(FilledButton, '保存'));
        await tester.pumpAndSettle();
        await tester.tap(key('assistant-session-100'));
        await tester.pumpAndSettle();
        expect(c.read(assistantProvider).conversationTitle, '重命名的猫猫会话');
        if (!embedded) {
          expect(
            tester.widget<Text>(key('assistant-conversation-title')).data,
            '重命名的猫猫会话',
          );
        }
        await showHistory();
        await rightClickSession();
        await tester.tap(key('assistant-session-delete'));
        await tester.pumpAndSettle();
        expect(key('assistant-session-100'), findsNothing);
        expect(c.read(assistantProvider).msgs, isEmpty);
        await finish(tester);
      },
    );

    testWidgets(
      'temporary controls exist only in blank chat and leave no history: embedded=$embedded',
      (tester) async {
        final notifier =
            c.read(assistantProvider.notifier) as _FixtureAssistant;
        await mount(tester, embedded: embedded);
        final button = key(
          embedded
              ? 'assistant-embedded-temporary'
              : 'assistant-main-temporary',
        );
        expect(button, findsNothing);
        notifier.archiveCurrent();
        await tester.pumpAndSettle();
        expect(button, findsOneWidget);
        final neighbor = embedded
            ? find.widgetWithText(FilterChip, '模式')
            : key('assistant-main-settings');
        expect(
          tester.getRect(button).left,
          greaterThanOrEqualTo(tester.getRect(neighbor).right),
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(c.read(assistantProvider).temporary, isTrue);
        expect(find.textContaining('离开后聊天消失'), findsOneWidget);
        await screenshot(
          tester,
          'assistant-temporary-${embedded ? 'sidebar' : 'main'}-20261110',
        );
        notifier.seed(
          c
              .read(assistantProvider)
              .copyWith(
                msgs: const [
                  AssistantMsg(
                    id: 'temporary-user',
                    role: MsgRole.user,
                    text: '临时问候',
                    at: 900,
                  ),
                ],
              ),
        );
        await tester.pumpAndSettle();
        expect(button, findsNothing);
        final input = find.widgetWithText(TextField, '想画什么、想改哪里…');
        await tester.enterText(input, '临时未发草稿');
        if (embedded) {
          await tester.tap(find.byTooltip('历史会话'));
          await tester.pumpAndSettle();
        }
        expect(key('assistant-session-900'), findsNothing);
        await tester.tap(key('assistant-session-100'));
        await tester.pumpAndSettle();
        expect(c.read(assistantProvider).temporary, isFalse);
        expect(c.read(assistantProvider).msgs.first.text, '森林中的小屋');
        expect(tester.widget<TextField>(input).controller!.text, isEmpty);
        expect(button, findsNothing);
        await finish(tester);
      },
    );
  }

  for (final (embedded, dark) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets(
      'conversation outline seeks lazy messages and returns to bottom: embedded=$embedded dark=$dark',
      (tester) async {
        final notifier =
            c.read(assistantProvider.notifier) as _FixtureAssistant;
        final msgs = <AssistantMsg>[
          for (var i = 0; i < 70; i++) ...[
            AssistantMsg(
              id: 'question-$i',
              role: MsgRole.user,
              text: '第 ${i + 1} 轮：请描绘森林中的小屋与星空 $i',
              at: i * 2 + 1,
            ),
            AssistantMsg(
              id: 'answer-$i',
              role: MsgRole.ai,
              text: List.filled(
                1 + (i % 7) * 4,
                '月光下的小屋，周围是茂密的森林。',
              ).join('\n\n'),
              at: i * 2 + 2,
            ),
          ],
        ];
        notifier.seed(AssistantState(msgs: msgs));
        await mount(
          tester,
          embedded: embedded,
          dark: dark,
          scale: dark ? 1.4 : 1,
          embeddedWidth: dark ? 330 : 400,
          size: dark ? const Size(820, 700) : const Size(1200, 800),
        );
        final frame = tester.widget<ConversationNavigation>(
          find.byType(ConversationNavigation),
        );
        final nav = frame.controller;
        expect(nav.scroll.offset, 0);
        expect(nav.entries.length, 70);
        expect(nav.keyFor('question-0').currentContext, isNull);
        if (embedded) {
          expect(key('assistant-conversation-title'), findsNothing);
        } else {
          expect(
            tester.getRect(key('assistant-message-list')).center.dx,
            closeTo(tester.getRect(key('assistant-composer')).center.dx, 1),
          );
        }
        final outline = tester.getRect(key('assistant-tick-navigation'));
        final body = tester.getRect(find.byType(ConversationNavigation));
        expect(outline.center.dy, closeTo(body.center.dy, 1));
        expect(outline.right, closeTo(body.right, 1));
        expect(find.text('对话目录'), findsNothing);
        expect(key('assistant-outline-drawer'), findsNothing);
        expect(key('assistant-outline-toggle'), findsNothing);
        await screenshot(
          tester,
          'assistant-taper-long-${embedded ? 'sidebar' : 'main'}${dark ? '-dark' : ''}-20261110',
        );
        final rail = tester.getRect(key('assistant-tick-navigation'));
        await tester.tapAt(Offset(rail.right - 18, rail.center.dy));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.pumpAndSettle();
        expect(nav.keyFor('question-0').currentContext, isNotNull);
        final oldest = tester.getRect(find.byKey(nav.keyFor('question-0')));
        final viewport = tester.getRect(find.byKey(nav.viewportKey));
        expect(oldest.overlaps(viewport), isTrue);
        expect(nav.activeId, 'question-0');
        expect(key('assistant-to-bottom'), findsOneWidget);
        expect(
          tester.getCenter(key('assistant-to-bottom')).dx,
          closeTo(
            tester.getRect(find.byType(ConversationNavigation)).center.dx,
            1,
          ),
        );
        await screenshot(
          tester,
          'assistant-bottom-${embedded ? 'embedded' : 'main'}${dark ? '-dark' : ''}-20261110',
        );

        // Streaming and queued turns must not pull a reader away from old messages.
        final before = nav.scroll.offset;
        notifier.seed(
          AssistantState(msgs: msgs, running: true, liveText: '正在续写新回复'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(nav.scroll.offset, closeTo(before, 1));
        notifier.seed(AssistantState(msgs: msgs));
        await tester.pumpAndSettle();
        await tester.tap(key('assistant-to-bottom'));
        await tester.pumpAndSettle();
        expect(nav.scroll.offset, closeTo(0, .1));
        expect(key('assistant-to-bottom'), findsNothing);

        {
          // A held pointer at the rail edge scrolls the tick window; releasing
          // outside must stop that timer and leave the selected turn alone.
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          final rail = tester.getRect(key('assistant-tick-navigation'));
          await mouse.addPointer(location: const Offset(10, 10));
          final edge = Offset(rail.right - 18, rail.top + 3);
          await mouse.moveTo(edge);
          await tester.pumpAndSettle();
          await mouse.down(edge);
          await tester.pump();
          final startedAt = nav.activeId!;
          for (var i = 0; i < 5; i++) {
            await tester.pump(const Duration(milliseconds: 110));
          }
          expect(
            int.parse(nav.activeId!.split('-').last),
            lessThan(int.parse(startedAt.split('-').last)),
          );
          await mouse.up();
          await mouse.moveTo(const Offset(10, 10));
          await tester.pumpAndSettle();
          final selected = nav.activeId;
          await tester.pump(const Duration(seconds: 1));
          expect(nav.activeId, selected);
          expect(tester.getSize(key('assistant-tick-navigation')).width, 44);
          await mouse.removePointer();
        }

        {
          final rail = tester.getRect(key('assistant-tick-navigation'));
          await tester.tapAt(Offset(rail.right - 18, rail.center.dy));
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.home);
          for (var i = 0; i < 35; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          }
        }
        await tester.pumpAndSettle();
        expect(nav.activeId, 'question-35');
        expect(nav.keyFor('question-35').currentContext, isNotNull);
        expect(
          tester
              .getRect(find.byKey(nav.keyFor('question-35')))
              .overlaps(viewport),
          isTrue,
        );
        expect(nav.activeId, 'question-35');

        await tester.runAsync(
          () => c
              .read(assistantSettingsProvider.notifier)
              .patch((s) => s.copyWith(introVersion: kAssistantIntroVersion)),
        );
        notifier.delayedSubmit = Completer<void>();
        await tester.enterText(
          find.widgetWithText(TextField, '想画什么、想改哪里…'),
          '继续画',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('发送 (Enter) · Shift + Enter 换行'));
        await tester.pumpAndSettle();
        expect(notifier.delayedCalls, 1);
        final reading = nav.reveal('question-35');
        await tester.pumpAndSettle();
        expect(await reading, isTrue);
        final readingOffset = nav.scroll.offset;
        notifier.delayedSubmit!.complete();
        await tester.pumpAndSettle();
        expect(
          nav.scroll.offset,
          closeTo(readingOffset, 1),
          reason:
              'Completing a delayed send must preserve the reader’s older turn.',
        );

        // Changing sessions cancels stale navigation and returns to the new chat.
        final inFlight = nav.reveal('question-0');
        notifier.seed(const AssistantState(msgs: _current));
        await tester.pumpAndSettle();
        expect(await inFlight, isFalse);
        expect(nav.entries.single.id, 'ask');
        expect(nav.scroll.offset, closeTo(0, .1));
        expect(tester.takeException(), isNull);
        await finish(tester);
      },
    );
  }

  for (final (embedded, dark) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'fisheye hovers, scrubs, steps and folds: embedded=$embedded dark=$dark',
      (tester) async {
        final notifier =
            c.read(assistantProvider.notifier) as _FixtureAssistant;
        notifier.seed(
          AssistantState(
            msgs: [
              for (var i = 0; i < 12; i++) ...[
                AssistantMsg(
                  id: 'tick-$i',
                  role: MsgRole.user,
                  text: '第 ${i + 1} 轮：森林小屋与星空，保留温暖的灯光',
                  at: i * 2 + 1,
                ),
                AssistantMsg(
                  id: 'text-$i',
                  role: MsgRole.ai,
                  text: List.filled(
                    12 + i % 3,
                    '窗边洒满月光，院子里有一只正在打盹的小猫。',
                  ).join('\n\n'),
                  at: i * 2 + 2,
                ),
              ],
            ],
          ),
        );
        await mount(
          tester,
          dark: dark,
          embedded: embedded,
          embeddedWidth: dark ? 330 : 400,
          scale: dark ? 1.4 : 1,
          size: dark ? const Size(1000, 820) : const Size(1600, 900),
        );
        final nav = tester
            .widget<ConversationNavigation>(find.byType(ConversationNavigation))
            .controller;
        final body = tester.getRect(find.byType(ConversationNavigation));
        final list = tester.getRect(key('assistant-message-list'));
        final input = embedded
            ? body
            : tester.getRect(key('assistant-composer'));
        expect(list.center.dx, closeTo(body.center.dx, 1));
        expect(input.center.dx, closeTo(body.center.dx, 1));
        expect(list.width, lessThanOrEqualTo(960));
        expect(find.text('对话目录'), findsNothing);
        expect(key('assistant-outline'), findsNothing);
        expect(tester.getSize(key('assistant-tick-navigation')).width, 44);
        final resting = <int, Offset>{
          for (var i = 0; i < 12; i++)
            i: tester.getCenter(key('assistant-tick-tick-$i')),
        };
        final idleWidth = tester.getSize(key('assistant-tick-tick-5')).width;
        await screenshot(
          tester,
          'assistant-taper-idle-${embedded ? 'sidebar' : 'main'}${dark ? '-dark' : ''}-20261110',
        );
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(10, 10));
        await mouse.moveTo(resting[5]!);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(key('assistant-tick-tick-5')).width,
          greaterThan(idleWidth + 15),
        );
        final lengths = [
          for (var i = 0; i <= 5; i++)
            tester.getSize(key('assistant-tick-tick-${5 - i}')).width,
        ];
        expect(
          lengths[0] - lengths[1],
          greaterThan(8),
          reason: 'The focus tick must stand out from its neighbors.',
        );
        for (var i = 1; i < lengths.length; i++) {
          expect(lengths[i], lessThan(lengths[i - 1]));
          expect(
            tester.getSize(key('assistant-tick-tick-${5 + i}')).width,
            closeTo(lengths[i], .1),
          );
        }
        expect(key('assistant-tick-label-tick-5'), findsOneWidget);
        expect(key('assistant-tick-label-tick-0'), findsNothing);
        final labels = [
          for (var i = 3; i <= 7; i++)
            tester.getRect(key('assistant-tick-label-tick-$i')),
        ];
        for (final label in labels) {
          expect(label.left, greaterThanOrEqualTo(body.left));
          expect(label.right, lessThan(body.right));
        }
        for (var i = 1; i < labels.length; i++) {
          expect(
            labels[i - 1].bottom,
            lessThanOrEqualTo(labels[i].top + 2),
            reason: 'Hover labels must remain legible at large text sizes.',
          );
        }
        await screenshot(
          tester,
          'assistant-taper-hover-${embedded ? 'sidebar' : 'main'}${dark ? '-dark' : ''}-20261110',
        );
        await mouse.down(resting[5]!);
        await tester.pump(const Duration(milliseconds: 20));
        await mouse.moveTo(resting[8]!);
        await tester.pump(const Duration(milliseconds: 20));
        await mouse.up();
        await tester.pumpAndSettle();
        expect(nav.activeId, 'tick-8');
        expect(nav.keyFor('tick-8').currentContext, isNotNull);
        expect(
          tester.getRect(find.byKey(nav.keyFor('tick-8'))).overlaps(list),
          isTrue,
        );
        expect(
          tester.getCenter(key('assistant-to-bottom')).dx,
          closeTo(input.center.dx, 1),
        );
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: resting[8]!,
            kind: PointerDeviceKind.mouse,
            scrollDelta: const Offset(0, -120),
          ),
        );
        await tester.pumpAndSettle();
        expect(nav.activeId, 'tick-7');
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.pumpAndSettle();
        expect(nav.activeId, 'tick-0');
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pumpAndSettle();
        expect(nav.activeId, 'tick-11');
        await mouse.moveTo(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(tester.getSize(key('assistant-tick-navigation')).width, 44);
        expect(key('assistant-tick-label-tick-11'), findsNothing);
        await tester.tap(key('assistant-to-bottom'));
        await tester.pumpAndSettle();
        expect(nav.scroll.offset, 0);
        expect(key('assistant-to-bottom'), findsNothing);
        // Releasing outside the rail must also stop scrubbing and hide the lens.
        await mouse.moveTo(resting[5]!);
        await tester.pumpAndSettle();
        await mouse.down(resting[5]!);
        await mouse.moveTo(const Offset(10, 10));
        await mouse.up();
        await tester.pumpAndSettle();
        expect(tester.getSize(key('assistant-tick-navigation')).width, 44);
        await mouse.removePointer();
        await finish(tester);
      },
    );
  }

  testWidgets('main proposal expands inside its message and survives resize', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ResultStrip),
        matching: find.byType(ProposalDetails),
      ),
      findsOneWidget,
    );
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(ProposalActions), findsOneWidget);
    await screenshot(tester, 'assistant-main-inline-windows12');
    tester.view.physicalSize = const Size(820, 640);
    await tester.pumpAndSettle();
    expect(key('assistant-history-sidebar'), findsOneWidget);
    expect(key('assistant-inline-proposal'), findsOneWidget);
    await screenshot(tester, 'assistant-main-compact-windows12');
    await tester.ensureVisible(find.text('收起'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.byType(ProposalDetails), findsNothing);
    tester.view.physicalSize = const Size(650, 540);
    await tester.pumpAndSettle();
    expect(key('assistant-history-sidebar'), findsNothing);
    expect(find.byTooltip('历史会话'), findsOneWidget);
    expect(key('assistant-composer-model'), findsOneWidget);
    await finish(tester);
  });

  testWidgets(
    'embedded history opens by its button in global window coordinates',
    (tester) async {
      await mount(tester, embedded: true);
      expect(key('assistant-history-sidebar'), findsNothing);
      expect(key('assistant-composer-model'), findsNothing);
      final button = find.widgetWithIcon(IconButton, Icons.history);
      final anchor = tester.getRect(button);
      final composer = find.widgetWithText(TextField, '想画什么、想改哪里…');
      await tester.enterText(composer, '保留这段草稿');
      await tester.tap(button);
      await tester.pumpAndSettle();
      final panel = tester.getRect(key('desktop-popover'));
      expect(panel.width, 380);
      expect(panel.top, closeTo(anchor.bottom + 8, 1));
      expect(panel.right, closeTo(anchor.right, 1));
      expect(panel.height, lessThan(460));
      expect(find.byType(BottomSheet), findsNothing);
      await screenshot(tester, 'assistant-history-popover-windows11');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('desktop-popover'), findsNothing);
      expect(tester.widget<TextField>(composer).controller!.text, '保留这段草稿');
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(key('assistant-session-200'));
      await tester.pumpAndSettle();
      expect(c.read(assistantProvider).msgs.first.text, '雨天的咖啡馆');
      expect(key('desktop-popover'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'quota is a small anchored panel with refresh and outside dismissal',
    (tester) async {
      await mount(
        tester,
        body: const Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: EdgeInsets.fromLTRB(200, 60, 0, 0),
            child: AnlasChip(),
          ),
        ),
      );
      final chip = find.byType(AnlasChip);
      final anchor = tester.getRect(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      final panel = tester.getRect(key('desktop-popover'));
      expect(panel.width, 370);
      expect(panel.top, closeTo(anchor.bottom + 8, 1));
      expect(panel.left, greaterThanOrEqualTo(12));
      expect(panel.height, lessThan(460));
      expect(find.text('NAI 5 额度'), findsOneWidget);
      expect(find.text('0+35,738'), findsOneWidget);
      final notifier = c.read(anlasProvider.notifier) as _FixedAnlas;
      expect(notifier.refreshes, 1);
      await tester.tap(find.byTooltip('刷新'));
      await tester.pumpAndSettle();
      expect(notifier.refreshes, 2);
      await screenshot(tester, 'quota-popover-windows11');
      await tester.tapAt(const Offset(1000, 400));
      await tester.pumpAndSettle();
      expect(key('desktop-popover'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'quota flips above a low anchor and scrolls within a short window',
    (tester) async {
      await mount(
        tester,
        size: const Size(620, 330),
        body: const Align(
          alignment: Alignment.bottomRight,
          child: Padding(padding: EdgeInsets.all(20), child: AnlasChip()),
        ),
      );
      final anchor = tester.getRect(find.byType(AnlasChip));
      await tester.tap(find.byType(AnlasChip));
      await tester.pumpAndSettle();
      final panel = tester.getRect(key('desktop-popover'));
      expect(panel.bottom, lessThanOrEqualTo(anchor.top - 8));
      expect(panel.top, greaterThanOrEqualTo(12));
      expect(panel.right, lessThanOrEqualTo(608));
      await tester.drag(
        find.byType(SingleChildScrollView).last,
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      expect(find.text('已充满').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await finish(tester);
    },
  );
}
