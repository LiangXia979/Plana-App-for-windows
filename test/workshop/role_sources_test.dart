import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/auth/extended_access.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/inspiration/external/oc_blocks.dart';
import 'package:plana_app/features/inspiration/external/oc_catalog.dart';
import 'package:plana_app/features/inspiration/external/oc_sources.dart';
import 'package:plana_app/features/inspiration/public_tags.dart';
import 'package:plana_app/features/inspiration/public_tag_blocks.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'package:plana_app/features/workshop/draw_setting_controls.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';
import 'package:plana_app/features/workshop/idea_workspace_provider.dart';
import 'package:plana_app/features/workshop/idea_studio_screen.dart';
import 'package:plana_app/features/workshop/workshop_sources.dart';
import 'package:plana_app/l10n/l10n.dart';

import '../support/desktop_capture.dart';
import 'manual_draw_view_test.dart' show ManualWorkspace;

final _external = OcSource(
  Uri.file('D:/test/roles.json'),
  '星空图鉴',
  OcCatalog(
    '星空图鉴',
    const [
      OcCharacter('fox', '小狐', '作者', [], [], [
        OcForm('a', '冬装', '1girl, winter', 'snow', [], []),
        OcForm('b', '夏装', '1girl, summer', 'heat', [], []),
      ]),
      OcCharacter('blocked', '已屏蔽', '作者', [], [], [
        OcForm('a', '', 'girl, piano', '', [], []),
      ]),
    ],
    false,
    '',
  ),
  false,
);
final _badSource = OcSource(
  Uri.file('D:/test/offline.json'),
  '离线图鉴',
  OcCatalog(
    '',
    const [
      OcCharacter('x', '没有内容', '', [], [], [OcForm('x', '', null, '', [], [])]),
    ],
    false,
    '',
  ),
  false,
);
const _pub = [
  TagEntry(
    id: 'pub_cloud',
    name: '云朵',
    positive: 'girl, sky',
    negative: 'wind',
    publicId: 'cloud',
    category: TagCategory.character,
  ),
  TagEntry(
    id: 'pub_leaf',
    name: '青叶',
    positive: '1girl, public',
    publicId: 'leaf',
    category: TagCategory.character,
  ),
  TagEntry(
    id: 'pub_hidden',
    name: '已屏蔽',
    positive: 'girl, hidden',
    publicId: 'hidden',
    category: TagCategory.character,
  ),
];

class _Roles extends TagLibrary {
  @override
  Future<TagLibraryState> build() async => const TagLibraryState(
    entries: [
      TagEntry(
        id: 'own',
        category: TagCategory.character,
        name: '青叶',
        positive: '1girl, local',
      ),
    ],
  );
}

class _Bot extends BotSessionNotifier {
  @override
  Future<BotSession?> build() async =>
      const BotSession(sessionId: 'offline-test');
}

class _Blocked extends OcBlocks {
  @override
  Map<String, OcBlockRule> build() => {
    _external.id: const OcBlockRule(characters: {'blocked': '已屏蔽'}),
  };
}

class _PublicBlocks extends PublicTagBlocks {
  @override
  Map<TagCategory, PublicTagRule> build() => {
    TagCategory.character: const PublicTagRule(items: {'hidden'}),
  };
}

class _Stars extends OcFavorites {
  @override
  Set<String> build() {
    final fox = _external.catalog.characters.first;
    final entries = groupOcForms(_external.id, fox, [
      for (final f in fox.forms)
        (positive: f.positive!, negative: f.negative, images: <String>[]),
    ]);
    return {entries.first.id};
  }
}

class _Assistant extends AssistantSettingsNotifier {
  @override
  Future<AssistantSettings> build() async => AssistantSettings(
    sourceSelection: LibrarySelection(
      order: ['local', _external.id, 'public'],
      enabled: {'local', _external.id, 'public'},
    ),
  );
}

ProviderContainer _container({
  bool extended = true,
  Future<List<TagEntry>> Function()? published,
  OcRepository? repository,
  List<OcSource>? external,
}) {
  final c = ProviderContainer(
    overrides: [
      appStoresProvider.overrideWithValue(AppStores.ephemeral()),
      desktopModeProvider.overrideWithValue(true),
      initialExtendedAccessProvider.overrideWithValue(extended),
      assistantSettingsProvider.overrideWith(_Assistant.new),
      botSessionProvider.overrideWith(_Bot.new),
      ocSourcesProvider.overrideWith(
        (ref) async => external ?? [_external, _badSource],
      ),
      if (repository != null)
        ocRepositoryProvider.overrideWithValue(repository),
      tagLibraryProvider.overrideWith(_Roles.new),
      publicTagsProvider.overrideWith(
        (ref, cat) async => published == null ? _pub : await published(),
      ),
      ocBlocksProvider.overrideWith(_Blocked.new),
      ocFavoritesProvider.overrideWith(_Stars.new),
      publicTagBlocksProvider.overrideWith(_PublicBlocks.new),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

class _SlowRepository extends OcRepository {
  _SlowRepository(super.root)
    : super(
        readSecret: (_) async => null,
        saveSecret: (_, _) async {},
        deleteSecret: (_) async {},
      );
  final gate = Completer<void>();
  final reads = <String>[];

  @override
  Future<List<TagEntry>> character(
    OcSource source,
    OcCharacter character, {
    bool withImages = true,
    String? coverEntryId,
    OcRead? schedule,
  }) async {
    reads.add(character.id);
    if (character.id.startsWith('cold')) {
      await gate.future;
      return groupOcForms(source.id, character, [
        (positive: 'girl, ${character.name}', negative: '', images: <String>[]),
      ]);
    }
    return super.character(
      source,
      character,
      withImages: withImages,
      coverEntryId: coverEntryId,
      schedule: schedule,
    );
  }
}

class _Desk extends ManualWorkspace {
  _Desk(this._actual) {
    settings.addAll({
      'useOC': true,
      'categories': <String, dynamic>{},
      'rulePresetId': 'r',
    });
  }
  final IdeaWorkspace _actual;
  Completer<void>? idsReady;
  int modelReads = 0;
  @override
  Stream<WorkshopRoster> Function(WorkshopSources) get watchLibraries =>
      _actual.watchLibraries!;
  @override
  Future<WorkshopRoster> Function(WorkshopSources) get readLibraries =>
      _actual.readLibraries!;
  IdeaRow? stars;
  @override
  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) async {
    if (path == 'workshop/models') {
      modelReads++;
      return <IdeaRow>[];
    }
    if (path == 'constellation/options') return {'options': stars = body!};
    if (path == 'ideas/oc-ids') {
      await idsReady?.future;
      return <String, dynamic>{'pub_cloud': 'legacy-cloud'};
    }
    if (path == 'ideas/ocs') {
      fail('The live picker must not send the whole roster to the worker.');
    }
    final response = await super.request(path, body: body, query: query);
    if (path == 'ideas/catalog') {
      response['rulePresets'] = [
        {'id': 'r', 'name': '通用 · 随手抽', 'settings': <String, dynamic>{}},
      ];
    }
    return response;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadDesktopCaptureFonts);
  test(
    'a slow visitor cannot block memory or disk hits, closing stops queued reads',
    () async {
      final dir = await Directory.systemTemp.createTemp('picker-cache-');
      addTearDown(() => dir.delete(recursive: true));
      final repo = _SlowRepository(dir);
      addTearDown(repo.close);
      final source = OcSource(
        Uri.parse('https://test.invalid/'),
        '外部图鉴',
        OcCatalog(
          '外部图鉴',
          [
            for (var i = 0; i < 20; i++)
              OcCharacter('cold$i', '角色$i', '', [], [], [
                OcForm('f$i', '', null, '', [], []),
              ]),
            const OcCharacter('disk', '磁盘', '', [], [], [
              OcForm('cached', '', null, '', [], []),
            ]),
            const OcCharacter('memory', '内存', '', [], [], [
              OcForm('inline', '', 'girl, cat', '', [], []),
            ]),
          ],
          true,
          'today',
        ),
        false,
      );
      final key = ocKey('https://test.invalid/api/forms/cached?release=today');
      final form = File('${dir.path}/${source.id}/forms/$key.json');
      await form.parent.create(recursive: true);
      await form.writeAsString('{"id":"cached","prompt":"girl, flowers"}');
      await repo.referenceEntries(source, matches: (c) => c.id == 'memory');
      final c = _container(repository: repo, external: [source]);
      final api = c.read(ideaWorkspaceProvider);
      final scope = WorkshopSources(
        custom: LibrarySelection(enabled: {source.id}),
      );
      final partial = await api.watchLibraries!(scope)
          .firstWhere((r) => r.cards.length == 2)
          .timeout(const Duration(seconds: 5));
      expect(partial.pending, {source.id});
      expect(partial.cards.values.map((e) => e.name), ['磁盘', '内存']);
      expect(repo.reads.where((id) => id == 'memory'), hasLength(1));
      repo.gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(
        repo.reads.where((id) => id.startsWith('cold')).length,
        lessThanOrEqualTo(3),
      );
      final complete = await api.watchLibraries!(scope).last;
      expect(complete.pending, isEmpty);
      expect(complete.cards, hasLength(22));
      expect(complete.cards.values.first.name, '角色0');
      final again = await api.readLibraries!(scope);
      expect(again.entries, complete.entries);
      expect(repo.reads, hasLength(22));
    },
  );

  test('a large inline library yields before all forms are ready', () async {
    final bulk = OcSource(
      Uri.file('D:/test/many.json'),
      '大图鉴',
      OcCatalog(
        '大图鉴',
        [
          for (var i = 0; i < 4096; i++)
            OcCharacter('entry-$i', '人物$i', '作者', [], [], [
              OcForm('item-$i', '', '1girl, theme $i', '', [], []),
            ]),
        ],
        false,
        '',
      ),
      false,
    );
    final c = _container(external: [bulk]);
    final scope = WorkshopSources(custom: LibrarySelection(enabled: {bulk.id}));
    final api = c.read(ideaWorkspaceProvider);
    final sizes = await api.watchLibraries!(scope)
        .map((page) => page.cards.length)
        .toList();
    expect(sizes.last, 4096);
    expect(sizes.any((n) => n > 0 && n < 4096), isTrue);
    final warm = await api.watchLibraries!(scope).last;
    expect(warm.cards.length, 4096);
    expect(warm.pending, isEmpty);
    expect(bulk.characterForEntry(warm.cards.keys.last)?.name, '人物4095');
  });

  test(
    'an unavailable form does not discard usable roles in the same library',
    () async {
      final mixed = OcSource(
        Uri.file('D:/test/mixed.json'),
        '混合图鉴',
        OcCatalog(
          '混合图鉴',
          [
            _external.catalog.characters.first,
            _badSource.catalog.characters.first,
          ],
          false,
          '',
        ),
        false,
      );
      final c = _container(external: [mixed]);
      final scope = WorkshopSources(
        custom: LibrarySelection(enabled: {mixed.id}),
      );
      final api = c.read(ideaWorkspaceProvider);
      final finalPage = await api.watchLibraries!(scope).last;
      expect(finalPage.incomplete, ['混合图鉴']);
      expect(finalPage.cards, hasLength(2));
      final deal = await api.readLibraries!(scope);
      expect(finalPage.entries, deal.entries);
    },
  );

  test(
    'the inspiration public cache stays visible during an authorized refresh',
    () async {
      var reads = 0;
      final gate = Completer<List<TagEntry>>();
      final c = _container(
        published: () async => ++reads == 1 ? _pub : await gate.future,
      );
      final provider = publicTagsProvider(TagCategory.character);
      await c.read(provider.future);
      final api = c.read(ideaWorkspaceProvider);
      const scope = WorkshopSources(
        custom: LibrarySelection(enabled: {'public'}),
      );
      final warm = await api.watchLibraries!(scope).last;
      expect(warm.cards.keys, ['pub_cloud', 'pub_leaf']);
      expect(reads, 1);
      c.invalidate(provider);
      final pages = StreamIterator(api.watchLibraries!(scope));
      addTearDown(pages.cancel);
      expect(
        await pages.moveNext().timeout(const Duration(seconds: 5)),
        isTrue,
      );
      expect(pages.current.pending, {'public'});
      expect(pages.current.cards.keys, ['pub_cloud', 'pub_leaf']);
      gate.complete([_pub.first]);
      expect(await pages.moveNext(), isTrue);
      expect(pages.current.cards.keys, ['pub_cloud']);
      expect(pages.current.pending, isEmpty);
      expect(await pages.moveNext(), isFalse);
      expect(reads, 2);
    },
  );

  test(
    'follow uses assistant order, blocks, distinct identities and offline fallback',
    () async {
      final c = _container();
      final read = c.read(ideaWorkspaceProvider).readLibraries!;
      final old = await read(WorkshopSources.read(null));
      expect(old.cards.keys, ['own']);
      final roles = await read(const WorkshopSources(follow: true));
      expect(roles.entries.map((e) => e['baseName']), ['青叶', '小狐', '小狐', '云朵']);
      expect(roles.entries.map((e) => e['sourceLabel']), [
        '本地库',
        '星空图鉴',
        '星空图鉴',
        '公共库',
      ]);
      final reversed = await read(
        WorkshopSources(
          custom: LibrarySelection(
            enabled: {'local', 'public', _badSource.id},
            order: ['public', 'local', _badSource.id],
          ),
        ),
      );
      expect(reversed.cards.keys, ['pub_cloud', 'pub_leaf']);
      expect(reversed.skipped, ['离线图鉴']);
      expect(
        (await read(
          const WorkshopSources(custom: LibrarySelection(paused: true)),
        )).entries,
        isEmpty,
      );
      final limited = _container(extended: false);
      final available = await limited
          .read(ideaWorkspaceProvider)
          .readLibraries!(const WorkshopSources(follow: true));
      expect(available.cards, isNot(contains('pub_cloud')));
      expect(available.skipped, ['公共库']);
    },
  );

  test(
    'real worker deals a public OC and a fixed external form, retaining scope and source IDs',
    () async {
      final c = _container();
      final temp = await Directory.systemTemp.createTemp(
        'workshop-source-test-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final worker = File(
        Platform.environment['PLANA_WORKSHOP_TEST_WORKER'] ??
            'windows/workshop/worker.py',
      ).absolute;
      final api = IdeaWorkspace(
        worker: worker,
        dataDirectory: Directory('${temp.path}/workshop'),
        readLibraries: c.read(ideaWorkspaceProvider).readLibraries,
      );
      addTearDown(api.close);
      await api.request('ideas/builtin');
      expect(await api.request('ideas/oc-ids'), isEmpty);
      final initial = await api.request('manual/state');
      final selection = WorkshopSources(
        mode: 'priority',
        custom: LibrarySelection(
          enabled: {'public', _external.id},
          order: ['public', _external.id],
        ),
      ).toJson();
      final choices = await api.roleChoices({'roleSources': selection});
      final records = ideaRows(choices['records']);
      expect(records.where((r) => r['name'] == '小狐'), hasLength(2));
      final fixed = records.firstWhere((r) => r['negative'] == 'heat');
      expect(fixed['entry'], isA<TagEntry>());
      final saved = await api.request(
        'manual/settings',
        body: {
          'revision': initial['revision'],
          'settings': {
            'count': 2,
            'batchCount': 1,
            'useOC': true,
            'selected': [fixed['id']],
            'roleSources': selection,
          },
        },
      );
      expect(saved['settings']['roleSources'], selection);
      final legacy = await api.roleChoices({});
      expect(ideaRows(legacy['records']).single['entryId'], 'own');
      final result = await api.request(
        'manual/deal',
        body: {'revision': saved['revision'], 'useOC': true},
      );
      final cast = ideaRows(result['cards'].first['characters']);
      expect(cast.map((e) => e['sourceLabel']), ['星空图鉴', '公共库']);
      expect(cast.first['prompt'], '1girl, summer');
      expect(cast.first['negative'], 'heat');
      final stars = await api.request(
        'constellation/options',
        body: {
          'roleSources': selection,
          'cast': [fixed['id']],
        },
      );
      expect(stars['options']['roleSources'], selection);
    },
  );
  for (final dock in [false, true]) {
    testWidgets(
      'manual and star library controls in ${dock ? "dock" : "full view"}',
      (t) async {
        final published = Completer<List<TagEntry>>();
        final c = _container(published: () => published.future);
        final api = _Desk(c.read(ideaWorkspaceProvider));
        final key = GlobalKey();
        final theme = AppTheme.light(
          const ThemeSettings(seedKey: 'teal').seed.color,
        );
        t.view.physicalSize = dock
            ? const Size(896, 750)
            : const Size(1310, 920);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                locale: const Locale('zh'),
                supportedLocales: kSupportedLocales,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                theme: theme.copyWith(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textTheme: theme.textTheme.apply(
                    fontFamily: 'Microsoft YaHei',
                  ),
                ),
                home: Scaffold(
                  body: Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: dock ? 322 : double.infinity,
                      child: IdeaStudioScreen(embedded: dock, workspace: api),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        Finder by(String id) => find.byKey(ValueKey(id));
        void checkSourceTabs(String active) {
          final scheme = theme.colorScheme;
          for (final id in ['all', 'local', 'public', _external.id]) {
            final tab = by('quick-source-$id');
            final button = t.widget<TextButton>(tab);
            final line = by('quick-source-underline-$id');
            expect(button.style!.backgroundColor, isNull);
            expect(
              button.style!.foregroundColor!.resolve(const {}),
              id == active ? scheme.primary : scheme.onSurfaceVariant,
            );
            expect(line, id == active ? findsOneWidget : findsNothing);
            if (id == active) {
              expect(t.getSize(tab).height, lessThanOrEqualTo(38));
              expect(t.getBottomLeft(line).dy, t.getBottomLeft(tab).dy);
            }
          }
        }

        Future<void> tap(Finder target) async {
          await t.ensureVisible(target);
          await t.pumpAndSettle();
          await t.tap(target);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        }

        final quick = by('manual-quick-cast');
        expect(quick, findsOneWidget);
        if (dock) {
          expect(
            t.getCenter(quick).dy,
            greaterThan(t.getCenter(find.byTooltip('抽取设置')).dy),
          );
          expect(
            t.getCenter(quick).dy,
            lessThan(t.getCenter(find.text('选入素材')).dy),
          );
          await captureDesktop(t, key, 'sources-dock');
        }
        await tap(find.byTooltip('增加画面人数'));
        await tap(dock ? find.byTooltip('抽取设置') : find.text('抽取设置'));
        final picker = by('assistant-library-dropdown');
        await tap(picker);
        await tap(by('library-check-public'));
        await tap(by('library-check-${_external.id}'));
        final handle = by('library-handle-public');
        final start = t.getCenter(handle);
        final mouse = await t.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        for (var step = 1; step <= 12; step++) {
          await mouse.moveTo(start + Offset(0, -12.0 * step));
          await t.pump(const Duration(milliseconds: 24));
        }
        await t.pump(const Duration(milliseconds: 300));
        await mouse.up();
        await t.pumpAndSettle();
        if (!dock) await captureDesktop(t, key, 'sources-manual');
        await t.tapAt(const Offset(6, 6));
        await t.pumpAndSettle();
        await tap(find.text('优先顺序'));
        await tap(find.text('应用设置'));
        final manual = WorkshopSources.read(api.settings['roleSources']);
        expect(manual.mode, 'priority');
        expect(
          manual.custom.enabled,
          containsAll(['local', 'public', _external.id]),
        );
        expect(manual.custom.order.first, 'public');
        await t.tap(quick);
        await t.pump();
        expect(find.textContaining('快捷灵感库 · 选择角色'), findsOneWidget);
        await t.pump(const Duration(milliseconds: 320));
        await t.pump();
        expect(by('own'), findsOneWidget);
        expect(by('pub_cloud'), findsNothing);
        expect(by('quick-source-public'), findsOneWidget);
        expect(by('quick-source-local'), findsOneWidget);
        expect(by('quick-source-${_external.id}'), findsOneWidget);
        expect(by('quick-source-${_badSource.id}'), findsNothing);
        expect(find.text('加载中…'), findsOneWidget);
        checkSourceTabs('all');
        if (dock) await captureDesktop(t, key, 'quick-loading');
        await t.tap(by('quick-source-${_external.id}'));
        await t.pump();
        expect(by('own'), findsNothing);
        final fox = await api.readLibraries(
          WorkshopSources(custom: LibrarySelection(enabled: {_external.id})),
        );
        final winter = fox.entries.first['id'] as String;
        await t.tap(by(winter));
        await t.pump();
        expect(find.text('确定 · 1/2 人'), findsOneWidget);
        published.complete(_pub);
        await t.pumpAndSettle();
        expect(find.text('加载中…'), findsNothing);
        expect(by('pub_cloud'), findsNothing);
        await tap(by('quick-source-public'));
        checkSourceTabs('public');
        expect(by(winter), findsNothing);
        await tap(by('pub_cloud'));
        await t.enterText(by('quick-picker-search'), '云朵');
        await t.pumpAndSettle();
        expect(by('pub_leaf'), findsNothing);
        await tap(by('quick-source-all'));
        expect(by(winter), findsNothing);
        expect(by('pub_cloud'), findsOneWidget);
        await tap(by('quick-picker-confirm'));
        expect(api.settings['selected'], [winter, 'legacy-cloud']);
        await tap(quick);
        expect(find.text('确定 · 2/2 人'), findsOneWidget);
        expect(by('own'), findsNothing);
        if (!dock) await captureDesktop(t, key, 'quick-all');
        await tap(by('quick-picker-confirm'));
        expect(api.settings['selected'], [winter, 'legacy-cloud']);
        await tap(find.text('星座牌'));
        await tap(dock ? find.byTooltip('抽牌设置') : find.text('抽牌设置'));
        expect(find.text('本地库 › 星空图鉴 › 公共库'), findsOneWidget);
        api.idsReady = Completer<void>();
        await tap(find.text('指定 OC'));
        final choose = find.text('从快捷灵感库选择');
        await t.ensureVisible(choose);
        await t.pumpAndSettle();
        await t.tap(choose);
        await t.pump();
        expect(find.textContaining('快捷灵感库 · 选择角色'), findsOneWidget);
        expect(find.text('正在加载角色…'), findsOneWidget);
        api.idsReady!.complete();
        await t.pumpAndSettle();
        expect(by('own'), findsOneWidget);
        await tap(by('quick-source-${_external.id}'));
        checkSourceTabs(_external.id);
        expect(by('own'), findsNothing);
        final roster = await api.readLibraries(
          const WorkshopSources(follow: true),
        );
        final form =
            roster.entries.singleWhere((e) => e['negative'] == 'heat')['id']
                as String;
        final favorites = find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(ChoiceChip, '收藏'),
        );
        await tap(favorites);
        expect(by(form), findsNothing);
        expect(by(winter), findsOneWidget);
        await tap(favorites);
        await tap(by(form));
        if (!dock) await captureDesktop(t, key, 'quick-external');
        await tap(by('quick-picker-confirm'));
        await tap(find.text('全库随机'));
        if (!dock) await captureDesktop(t, key, 'sources-stars');
        expect(api.modelReads, 0);
        await tap(find.text('模型与回复'));
        expect(find.widgetWithText(SettingCard, '抽卡使用流式回复'), findsOneWidget);
        expect(api.modelReads, 1);
        await tap(find.text('应用'));
        expect(api.stars!['cast'], [form]);
        expect(api.stars!['roleSources']['mode'], 'all');
        expect(api.stars!['roleSources']['follow'], true);
        expect(api.settings['roleSources']['mode'], 'priority');
      },
    );
  }
}
