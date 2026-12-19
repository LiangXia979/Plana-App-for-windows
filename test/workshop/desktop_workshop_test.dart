import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/assistant/assistant_state.dart';
import 'package:plana_app/features/assistant/agent_model.dart';
import 'package:plana_app/features/shell/app_shell.dart';
import 'package:plana_app/features/shell/shell_state.dart';
import 'package:plana_app/features/workshop/idea_studio_screen.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';
import 'package:plana_app/features/workshop/idea_workspace_provider.dart';
import 'package:plana_app/features/workshop/constellation_desk.dart';
import 'package:plana_app/features/workshop/tarot_card.dart';
import 'package:plana_app/l10n/app_localizations.dart';
import '../support/desktop_capture.dart';
import 'idea_studio_screen_test.dart' show TestWorkspace;
import 'manual_draw_view_test.dart' show ManualWorkspace;
import 'material_split_menu_test.dart' show items;

class _ManualBatch extends ManualWorkspace {
  @override
  IdeaRow get state {
    final batch = super.state;
    final cards = ideaRows(batch['cards']);
    cards.first['characters'] = [
      {'displayName': '女仆凉'},
    ];
    return {
      ...batch,
      'cards': [
        ...cards,
        for (final (id, scene, light) in [
          ('two', '海滨长椅', '微仰视'),
          ('three', '窗边阅读', '柔光'),
        ])
          {
            'id': id,
            'count': 1,
            'characters': [
              if (id == 'two') {'displayName': '凉 · 猫娘常服'},
            ],
            'tokens': [
              {
                'id': scene,
                'group': 'theme',
                'label': scene,
                'categoryName': '场景',
              },
              {
                'id': light,
                'group': 'visual',
                'label': light,
                'categoryName': '画面',
              },
            ],
          },
      ],
    };
  }
}

class _DockWorkspace extends TestWorkspace {
  final manual = _ManualBatch();
  int connections = 0;
  int imageRequests = 0;
  final previews = <String?>[];

  @override
  Future<void> connect() async => connections++;

  @override
  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    if (path.startsWith('constellation/image/')) imageRequests++;
    if (path == 'manual/preview') previews.add(body?['id']);
    if (path == 'ideas/catalog') {
      final result = await manual.request(path) as IdeaRow;
      manual.settings['rulePresetId'] = 'random';
      result['categories'] = items;
      result['rulePresets'] = <IdeaRow>[
        {'name': '通用 · 随手抽', 'id': 'random', 'settings': <String, dynamic>{}},
      ];
      return result;
    }
    if (path == 'manual/find') {
      return {
        'available': <String, dynamic>{
          for (final category in items)
            category['id']: {
              'active': category['id'] != 'pose',
              'examples': category['examples'],
              'count': category['total'],
            },
        },
        'rows': <IdeaRow>[],
        'total': 0,
      };
    }
    if (path.startsWith('manual/')) {
      return manual.request(path, body: body, query: query);
    }
    return super.request(path, body: body, query: query);
  }
}

void main() {
  setUpAll(() async {
    await loadDesktopCaptureFonts();
    await (FontLoader('Ma Shan Zheng')
          ..addFont(rootBundle.load('assets/workshop/MaShanZheng-Regular.ttf')))
        .load();
  });
  Finder key(String value) => find.byKey(ValueKey(value));

  testWidgets('one live workshop moves between creation dock and full screen', (
    t,
  ) async {
    t.view.physicalSize = const Size(1480, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final stores = AppStores.ephemeral();
    await t.runAsync(
      () => stores.prefs.write(
        key: 'assistant_settings',
        value: '{"introVersion":$kAssistantIntroVersion}',
      ),
    );
    final api = _DockWorkspace();
    final copies = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copies.add(call.arguments['text']);
        }
        return null;
      },
    );
    final names = ['指尖风蝶', '凌空一踢', '镜中云阶'];
    final cast = ['凉 · 猫娘常服', '女仆凉', '凉'];
    final tags = [
      ['风蝶', '清晨薄雾', '侧逆轮廓光'],
      ['凌空飞踢', '狡黠的神情', '斜切分区'],
      ['正三角构图', '梦境入口', '阁楼'],
    ];
    final reasons = [
      '柔光薄雾衬托指尖轻触风蝶的静谧瞬间，细节聚焦在视线与光斑上。窗外的光线轻轻落在发梢，映出温柔的轮廓。',
      '斜向色块与飞踢分割交叉，俏皮笑意更显从容。',
      '阁楼落地镜与云端阶梯形成梦境纵深，正三角构图稳定而有故事感。',
    ];
    for (final (i, card) in api.deck.indexed) {
      card.addAll({
        'title': names[i],
        'cast': [cast[i]],
        'reason': reasons[i],
        'coverId': [4, 12, 5][i],
        'materials': <IdeaRow>[
          for (final m in tags[i]) {'label': m, 'id': m},
        ],
        'origin': {'randomGirls': true, 'note': '色调清透一点，不要太暗'},
        'audit': <String, dynamic>{
          'initial': 1,
          'variant': 2,
          'events': <IdeaRow>[
            for (final stage in ['构思', '确认'])
              {
                'kind': 'model',
                'stage': stage,
                'usage': {
                  'inputTokens': 1300,
                  'outputTokens': 290,
                  'estimated': true,
                },
              },
          ],
        },
        if (i == 0) ...{
          'styleName': '',
          'brief':
              '在雾中以远景描绘树影。清晨的庭院里，她伸出右手，指尖轻触一只浅蓝色的风蝶。柔和的侧光穿过薄雾和树叶，在画面边缘形成柔和光晕。',
          'image': true,
          'imageWidth': 832,
          'imageHeight': 1216,
          'ratio': 'portrait',
          'written': <String, dynamic>{
            'prompt': 'cached dock test',
            'width': 832,
            'height': 1216,
          },
        },
        'supplements': <String>[],
        if (i == 1) 'canvasId': 'existing',
      });
      if (i == 0) card['written']['brief'] = card['brief'];
    }

    final scope = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        assistantBackendAvailableProvider.overrideWithValue(true),
        ideaWorkspaceProvider.overrideWithValue(api),
      ],
    );
    final capture = GlobalKey();
    final locale = ValueNotifier(const Locale('zh'));
    addTearDown(locale.dispose);
    final base = AppTheme.light();
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: RepaintBoundary(
          key: capture,
          child: ValueListenableBuilder<Locale>(
            valueListenable: locale,
            builder: (context, language, _) => MaterialApp(
              locale: language,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              theme: base.copyWith(
                textTheme: base.textTheme.apply(fontFamily: 'Microsoft YaHei'),
              ),
              debugShowCheckedModeBanner: false,
              home: const AppShell(),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await t.tap(target);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    final dock = key('desktop-workshop-tab');
    final strip = key('desktop-tool-scrollbar');
    final bar = t.widget<Scrollbar>(strip);
    final scroll = bar.controller!;
    Future<void> wheel(double distance) async {
      await t.sendEventToBinding(
        PointerScrollEvent(
          position: t.getCenter(strip),
          scrollDelta: Offset(0, distance),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> openDock() async {
      await wheel(1000);
      expect(dock.hitTestable(), findsOneWidget);
      await tap(dock);
    }

    expect(api.connections, 0);
    expect(bar.thickness, 3);
    expect(
      find.descendant(of: dock, matching: find.text('灵感工坊')),
      findsOneWidget,
    );
    for (final tab in ['ai', 'inspiration', 'codex', 'workshop']) {
      final button = key('desktop-$tab-tab');
      expect(
        t
            .widget<Text>(
              find.descendant(of: button, matching: find.byType(Text)),
            )
            .style
            ?.fontSize,
        12,
      );
      expect(
        t
            .widget<Icon>(
              find.descendant(of: button, matching: find.byType(Icon)),
            )
            .size,
        16,
      );
      expect(
        t.widget<TextButton>(button).style!.padding!.resolve({}),
        const EdgeInsets.symmetric(horizontal: 10),
      );
    }
    await captureDesktop(t, capture, 'w71-sidebar-tabs');
    t.view.physicalSize = const Size(1120, 900);
    await t.pumpAndSettle();
    await wheel(1000);
    expect(scroll.offset, greaterThan(0));
    expect(dock.hitTestable(), findsOneWidget);
    await wheel(-1000);
    expect(scroll.offset, 0);
    expect(api.connections, 0);
    t.view.physicalSize = const Size(1480, 900);
    await t.pumpAndSettle();
    await openDock();
    expect(api.connections, 0);
    expect(key('automation-consent'), findsOneWidget);
    await tap(find.text('暂不使用'));
    expect(api.connections, 0);
    await openDock();
    await t.pump(const Duration(seconds: 10));
    await tap(key('automation-consent'));
    expect(api.connections, 1);
    expect(find.text('本批 3 张 · 点词锁定'), findsOneWidget);
    expect(find.text('素材库'), findsNothing);
    await tap(find.text('月光', findRichText: true));
    expect(api.manual.locked, isTrue);
    Finder onCard(String hint) =>
        find.descendant(of: key('one'), matching: find.byTooltip(hint));
    await tap(find.byTooltip('批量操作'));
    expect(find.text('解除本批锁定'), findsOneWidget);
    expect(find.text('导出本批 TXT'), findsOneWidget);
    await tap(find.text('复制本批'));
    expect(api.previews, [null]);
    await tap(onCard('卡片操作'));
    expect(find.text('锁定素材同步到本批'), findsOneWidget);
    expect(find.text('暂避漫画气泡并重抽'), findsOneWidget);
    await t.tapAt(const Offset(3, 3));
    await t.pumpAndSettle();
    await tap(onCard('编辑委托'));
    expect(find.widgetWithText(TextField, '委托正文'), findsOneWidget);
    await tap(find.text('取消'));
    await tap(onCard('复制委托'));
    expect(api.previews, [null, 'one']);
    expect(copies, ['本张委托：月光，轮廓光', '本张委托：月光，轮廓光']);
    await tap(onCard('选入素材到此张卡'));
    expect(key('material-category'), findsOneWidget);
    await tap(find.text('取消'));
    await tap(onCard('按当前素材做联想'));
    await tap(find.text('日出或日落的金光'));
    await tap(find.text('保留 1 项'));
    expect(api.manual.extras.single['id'], 'stars');
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    await captureDesktop(t, capture, 'z6-manual');
    await tap(find.text('选入素材'));
    await tap(key('material-category'));
    expect(find.text('人物 · 姿势'), findsNothing);
    await tap(find.text('全部分类'));
    expect(find.text('人物 · 姿势'), findsOneWidget);
    await captureDesktop(t, capture, 'z6-filter');
    await tap(find.text('当前规则（仅启用分类）'));
    expect(find.text('人物 · 姿势'), findsNothing);
    await tap(find.text('选入并锁定'));
    expect(key('material-split-panel'), findsNothing);
    await tap(find.text('取消'));
    await tap(find.text('发给助手').first);
    expect(find.text('本张委托：月光，轮廓光'), findsOneWidget);
    expect(scope.read(assistantProvider).msgs, isEmpty);
    (String?, double?, FontWeight?, double?) typography(Finder label) {
      final style = t.renderObject<RenderParagraph>(label).text.style!;
      return (
        style.fontFamily,
        style.fontSize,
        style.fontWeight,
        style.letterSpacing,
      );
    }

    final assistantLabel = typography(find.text('引用画布'));
    final draft = find.ancestor(
      of: find.text('本张委托：月光，轮廓光'),
      matching: find.byType(TextField),
    );
    await t.enterText(draft, '保留我写的要求');
    await openDock();
    await tap(find.text('星座牌'));
    expect(find.byType(StarOverviewTile), findsNWidgets(3));
    expect(find.byType(TarotCard), findsNothing);
    final reason = t.widget<Text>(key('dock-reason-star-0'));
    expect(reason.maxLines, 2);
    expect(reason.overflow, TextOverflow.ellipsis);
    await captureDesktop(t, capture, 'z6-stars');
    await tap(key('dock-star-0'));
    expect(api.imageRequests, 0);
    expect(find.text('提示词已缓存'), findsNothing);
    expect(
      find.textContaining('cached dock test', findRichText: true),
      findsNothing,
    );
    expect(find.text('去创作页微调'), findsNothing);
    expect(find.text('放大查看'), findsNothing);
    expect(find.text('换画风'), findsNothing);
    expect(find.text('写词预览'), findsOneWidget);
    expect(find.text('已自动保存'), findsOneWidget);
    expect(find.textContaining('再画一张'), findsOneWidget);
    expect(find.textContaining('3,180 tokens'), findsOneWidget);
    await captureDesktop(t, capture, 'z6-detail');

    t.view.physicalSize = const Size(1120, 900);
    await t.pumpAndSettle();
    final overview = find.widgetWithText(OutlinedButton, '总览');
    final arrow = find.descendant(of: overview, matching: find.byType(Icon));
    final label = find.text('总览');
    final group = t.getRect(arrow).expandToInclude(t.getRect(label));
    expect(group.center, offsetMoreOrLessEquals(t.getCenter(overview)));
    final firstTab = find.descendant(
      of: find.widgetWithText(OutlinedButton, names.first),
      matching: find.text(names.first),
    );
    expect(t.getCenter(label).dy, t.getCenter(firstTab).dy);
    for (final text in [
      find.text('自由抽牌 · 当前画布'),
      find.text('重新抽牌'),
      label,
      firstTab,
      find.text('发给助手'),
      find.text('写词填画布'),
      find.textContaining('再画一张'),
    ]) {
      expect(typography(text), assistantLabel, reason: text.toString());
    }

    void expectSingleLine(String id) {
      final text = t.widget<Text>(
        find.descendant(of: key(id), matching: find.byType(Text)),
      );
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(find.byTooltip(text.data!), findsOneWidget);
    }

    await tap(key('star-ratio'));
    expectSingleLine('star-ratio-option-square');
    expect(
      t.getRect(key('star-ratio-option-square')).right,
      closeTo(t.getRect(key('star-ratio')).right, 1),
    );
    await captureDesktop(t, capture, 'workshop-dock-ratios');
    await tap(key('star-ratio-option-square'));
    expect(api.deck.first['ratio'], 'square');
    expectSingleLine('star-style');
    expectSingleLine('star-ratio');
    expect(
      t.getRect(key('star-style')).height,
      t.getRect(key('star-ratio')).height,
    );
    await captureDesktop(t, capture, 'workshop-dock-detail');
    t.view.physicalSize = const Size(1480, 900);
    await t.pumpAndSettle();

    await tap(find.text('抽牌记录'));
    expect(find.textContaining('采用素材　风蝶'), findsOneWidget);
    await tap(find.text('抽牌记录'));
    await tap(find.text('发给助手'));
    expect(find.textContaining('在雾中以远景描绘树影'), findsOneWidget);
    expect(find.textContaining('保留我写的要求'), findsOneWidget);
    expect(scope.read(assistantProvider).msgs, isEmpty);
    await openDock();
    await tap(key('star-fill'));
    expect(api.last?['newCanvas'], false);
    expect(api.posts.last, 'constellation/write');
    await tap(key('star-draw'));
    expect(api.last?['newCanvas'], false);
    expect(api.last?['redraw'], true);
    expect(api.posts.last, 'constellation/draw');
    expect(api.imageRequests, 0);
    api.beforeEdit = () async => throw StateError('离线');
    await t.enterText(key('brief-star-0'), '雨后水洼里的倒影');
    await t.pump();
    expect(find.text('保存中…'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 600));
    await t.pumpAndSettle();
    expect(find.text('未保存'), findsOneWidget);
    expect(find.text('已自动保存'), findsNothing);
    expect(api.deck.first['brief'], isNot('雨后水洼里的倒影'));
    api.beforeEdit = null;
    await tap(find.text('重试保存'));
    expect(find.text('已自动保存'), findsOneWidget);
    expect(api.deck.first['brief'], '雨后水洼里的倒影');
    await tap(find.byTooltip('打开完整灵感工坊'));
    expect(api.imageRequests, greaterThan(0));
    expect(
      find.textContaining('cached dock test', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('去创作页微调'), findsOneWidget);
    expect(scope.read(shellIndexProvider), kTabWorkshop);
    expect(find.text('雨后水洼里的倒影'), findsOneWidget);
    expect(find.text('保存修改'), findsNothing);
    expect(find.byType(IdeaStudioScreen, skipOffstage: false), findsOneWidget);
    await captureDesktop(t, capture, 'z7-brief');
    await tap(find.text('再构思'));
    await tap(find.text('保留指定素材'));
    await tap(key('keep-风蝶'));
    await tap(key('keep-清晨薄雾'));
    expect(find.text('已选 2 项'), findsOneWidget);
    await captureDesktop(t, capture, 'z7-explore');
    await tap(find.text('取消'));
    await tap(key('desktop-nav-$kTabCreate'));
    expect(find.text('雨后水洼里的倒影'), findsOneWidget);
    expect(api.deck.first['brief'], '雨后水洼里的倒影');
    await tap(find.text('总览'));
    await tap(find.text('手动抽取'));
    expect(
      find.descendant(
        of: key('one'),
        matching: find.byIcon(Icons.lock_outline),
      ),
      findsOneWidget,
    );
    await tap(key('desktop-nav-$kTabWorkshop'));
    expect(find.text('素材库'), findsOneWidget);
    await tap(find.text('素材库'));
    await tap(find.text('添加素材'));
    await tap(key('material-edit-categories'));
    await captureDesktop(t, capture, 'z6-material-editor');
    await tap(find.byTooltip('关闭分类'));
    await tap(find.text('取消'));
    await tap(key('desktop-nav-$kTabCreate'));
    expect(find.text('本批 3 张 · 点词锁定'), findsOneWidget);
    for (final (w, language) in [
      (1120.0, 'zh'),
      (1000.0, 'zh'),
      (1440.0, 'ja'),
      (1600.0, 'en'),
    ]) {
      t.view.physicalSize = Size(w, 810);
      locale.value = Locale(language);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(dock.hitTestable(), findsOneWidget);
      await tap(find.text('星座牌'));
      await tap(key('dock-star-1'));
      await tap(find.text('总览'));
      await tap(find.text('手动抽取'));
    }
    expect(api.connections, 1);
    await t.pumpWidget(const SizedBox());
    stores.flushNow();
    await t.pump();
    scope.dispose();
  });
}
