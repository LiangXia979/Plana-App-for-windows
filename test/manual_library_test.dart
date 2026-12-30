import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plana_app/core/platform/diagnostic_service.dart';
import 'package:plana_app/features/assistant/app_help.dart';
import 'package:plana_app/features/desktop/settings_catalog.dart';
import 'package:plana_app/l10n/l10n.dart';
import 'package:plana_app/features/profile/manual/manual_library.dart';
import 'package:plana_app/features/profile/manual/manual_history.dart';
import 'package:plana_app/features/profile/manual/manual_sync.dart';
import 'package:plana_app/features/profile/manual/manual_search.dart';

void main() {
  late Directory temp;
  late ManualLibrary library;
  Map<String, dynamic> page() => {
    'id': 'guide',
    'section': 'advanced',
    'title': '使用说明',
    'summary': '画布入门',
    'blocks': <Map<String, dynamic>>[
      {'type': 'h2', 'id': 'intro', 'text': '开始'},
      {'type': 'p', 'text': '先打开创作页'},
    ],
  };

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('plana-manual-test-');
    library = ManualLibrary(Directory(p.join(temp.path, 'manual')));
    await library.prepare();
  });
  tearDown(() async {
    await library.close();
    await temp.delete(recursive: true);
  });

  test(
    'public help destinations, screen links and setting labels stay current',
    () async {
      final sections = decodeManual(
        await File('assets/user_manual/docs-data.js').readAsString(),
      );
      final topics = publicManualTopics(sections);
      final ids = {for (final t in topics) t.id};
      final settings = {
        for (final item in settingsCatalog(
          l10nNow,
          retry: true,
          jpg: true,
          blocklist: true,
          external: true,
        ))
          item.id.name: item.label,
      };
      final linked = <String>{};
      for (final f in HelpFeature.values) {
        expect(ids, contains('${f.page}#${f.anchor}'), reason: f.name);
      }
      for (final t in topics) {
        expect(ids, containsAll(t.follows), reason: t.id);
        if (t.screen?.over case final over?) {
          expect(ids, contains(over), reason: t.id);
        }
      }
      final pages = sections.expand((s) => (s['pages'] as List).cast<Map>());
      for (final page in pages.where((p) => p['id'] != 'extended-access')) {
        final seen = <String>{};
        for (final b in (page['blocks'] as List).cast<Map>()) {
          if (!const {'h2', 'h3'}.contains(b['type'])) continue;
          final id = "${page['id']}#${b['id']}";
          expect(seen.add(id), isTrue, reason: id);
          if (b['feature'] == null &&
              b['screen'] == null &&
              b['settingIds'] == null) {
            continue;
          }
          final topic = topics.singleWhere((t) => t.id == id);
          if (b['screen'] != null) expect(topic.screen, isNotNull, reason: id);
          for (final key in (b['settingIds'] as List? ?? []).cast<String>()) {
            expect(settings, contains(key), reason: id);
            expect(topic.body, contains(settings[key]), reason: '$id → $key');
            linked.add(key);
          }
        }
      }
      expect(linked, containsAll(['themeMode', 'themeColor', 'textScale']));
      final entry = topics.singleWhere((t) => t.anchor == 'local-app-help');
      expect(entry.body, contains(l10nNow.askPlana.toLowerCase()));
      expect(
        topics.singleWhere((t) => t.anchor == 'reply-feedback').body,
        contains(l10nNow.askPlanaFeedback),
      );
      final agy = topics.singleWhere((t) => t.anchor == 'antigravity-signin');
      for (final label in [l10nNow.agyTemporary, l10nNow.agyImages]) {
        expect(agy.body, contains(label.toLowerCase()));
      }
    },
  );

  test(
    'each legacy manual update still resolves to one published replacement',
    () async {
      final sections = decodeManual(
        await File('assets/user_manual/docs-data.js').readAsString(),
      );
      final stamps = <String, List<String>>{};
      void record(String key, String text) {
        if (!publishedManualChanges.containsKey(key)) return;
        (stamps[key] ??= []).add(
          sha256.convert(utf8.encode(text)).toString().substring(0, 24),
        );
      }

      for (final page in sections.expand(
        (s) => (s['pages'] as List).cast<Map>(),
      )) {
        final id = page['id'];
        for (final key in ['title', 'summary']) {
          record('$id/$key/$key', page[key]);
        }
        var anchor = '';
        for (final b in (page['blocks'] as List).cast<Map>()) {
          final type = b['type'];
          if (type == 'h2' || type == 'h3') anchor = b['id'];
          final key = '$id/$anchor/$type';
          if (type == 'ul' || type == 'ol') {
            for (final item in (b['items'] as List).cast<String>()) {
              record(key, item);
            }
          } else if (b['text'] is String) {
            record(key, b['text']);
          }
        }
      }
      for (final entry in publishedManualChanges.entries) {
        for (final target in entry.value.values.toSet()) {
          expect(
            stamps[entry.key]?.where((s) => s == target),
            hasLength(1),
            reason: entry.key,
          );
        }
      }
    },
  );

  test(
    'help index and shipped release notes cover the private feedback flow',
    () async {
      final sections = decodeManual(
        await File('assets/user_manual/docs-data.js').readAsString(),
      );
      final topics = publicManualTopics(sections);
      final stats = topics.singleWhere((t) => t.anchor == 'optional-telemetry');
      expect(stats.aliases, contains('遥测'));
      expect(stats.body, contains(healthUrl));
      expect(stats.body, contains('默认全关'));
      final feedback = topics.singleWhere((t) => t.anchor == 'reply-feedback');
      expect(feedback.body, contains('默认不附带问答'));
      expect(feedback.body, contains('确认发送'));
      final updates = sections
          .expand((s) => (s['pages'] as List).cast<Map>())
          .singleWhere((p) => p['id'] == 'release-notes');
      final content = jsonEncode(updates['blocks']);
      for (final label in ['反馈这条回答', '查看发送内容', '密钥误贴']) {
        expect(content, contains(label));
      }
    },
  );

  test(
    'proxy and agy instructions update without overwriting personal notes',
    () async {
      final sections = decodeManual(
        await File('assets/user_manual/docs-data.js').readAsString(),
      );
      final pages = sections.expand((s) => (s['pages'] as List).cast<Map>());
      final proxy = pages.singleWhere((p) => p['id'] == 'network-proxy');
      const old =
          '展开「本机代理」，点「软件名称（用于路线显示）」，从下拉栏选择「自动识别」「Clash」或「代理软件」。点「保存并应用」后，路线卡片会使用所选名称。';
      final saved = <String, dynamic>{
        ...proxy.cast<String, dynamic>(),
        'blocks': [
          {'type': 'h2', 'id': 'route-diagnostic', 'text': '我的路线'},
          {'type': 'p', 'text': old},
          {'type': 'p', 'text': '自用说明'},
        ],
      };
      final merged = syncedManualPage(saved, proxy)['blocks'] as List;
      expect(merged[1]['text'], contains('「软件名称」'));
      expect(merged[2]['text'], '自用说明');
      final topics = publicManualTopics(sections);
      expect(
        topics.singleWhere((t) => t.anchor == 'local-proxy').body,
        contains('代理说明'),
      );
      final agy = topics
          .singleWhere((t) => t.anchor == 'antigravity-signin')
          .body;
      for (final phrase in [
        r'%localappdata%\agy\bin',
        '即使套餐相同',
        '重新打开面板即可重试',
        '普通文字对话和绘图方案',
        '临时目录',
        '断开连接或重新登录前',
      ]) {
        expect(agy, contains(phrase));
      }
    },
  );

  test(
    'legacy import options use the new selective instructions but edited steps stay private',
    () async {
      final page =
          decodeManual(
                await File('assets/user_manual/docs-data.js').readAsString(),
              )
              .expand((s) => (s['pages'] as List).cast<Map>())
              .singleWhere((p) => p['id'] == 'canvas-params');
      const old =
          '在创作页点「生成」旁的「导入图片」，或拖入带生成信息的原图。选「仅提示词」「词 + 角色」或「完整复现」，再勾选需要的分区、角色和参数，点「导入所选（N 项）」。可展开完整元数据核对内容。「清空」只取消本次勾选。';
      String resolve(String step) {
        final local = <String, dynamic>{
          ...page.cast<String, dynamic>(),
          'blocks': [
            {'type': 'h2', 'id': 'size-and-import', 'text': '选择尺寸并导入'},
            {'type': 'p', 'text': step},
          ],
        };
        return syncedManualPage(local, page)['blocks'].last['text'] as String;
      }

      expect(resolve(old), contains('只取参数'));
      expect(resolve('个人修改 $old'), '个人修改 $old');
    },
  );

  test(
    'published legacy copy updates in memory, untouched notes and media stay local',
    () async {
      const id = 'image-compare';
      final builtIn =
          decodeManual(
                await File('assets/user_manual/docs-data.js').readAsString(),
              )
              .expand((s) => (s['pages'] as List).cast<Map>())
              .singleWhere((p) => p['id'] == id);
      final source = File(p.join(temp.path, '配图.PNG'));
      await source.writeAsBytes([1, 2, 3]);
      final media = await library.stage(source);
      final saved = await library.save({
        ...page(),
        'id': id,
        'title': '我的私人标题',
        'summary': '将两张原图放入 A/B 槽位同步缩放对照，快速筛查参数、提示词增删、权重与角色坐标变化。',
        'blocks': [...(page()['blocks'] as List), media],
      });
      final file = File(p.join(library.pages.path, '$id.json'));
      final before = await file.readAsBytes();
      final reader = ManualLibrary(library.root, bundled: {id: builtIn});
      final loaded = ((await reader.load())['pages'] as List).single;
      expect(loaded['summary'], builtIn['summary']);
      expect(loaded['summary'], isNot(saved['summary']));
      expect(loaded['title'], saved['title']);
      expect(loaded['blocks'], saved['blocks']);
      expect(loaded['revision'], saved['revision']);
      expect(await file.readAsBytes(), before);
      final edited = {...saved, 'summary': '${saved["summary"]}（个人批注）'};
      expect(syncedManualPage(edited, builtIn)['summary'], edited['summary']);
      expect(
        syncedManualPage(saved, {...builtIn, 'summary': '未经核对的新说明'})['summary'],
        saved['summary'],
      );
      await reader.close();
    },
  );

  test(
    'new edits track the bundled base and merge only untouched sections',
    () async {
      Map<String, dynamic> heading(String id) => {
        'type': 'h2',
        'id': id,
        'text': id,
      };
      Map<String, dynamic> paragraph(String s) => {'type': 'p', 'text': s};
      final initial = {
        ...page(),
        'blocks': [
          heading('intro'),
          paragraph('原文'),
          heading('notes'),
          paragraph('示例'),
          heading('hidden'),
          paragraph('被删掉的段落'),
          heading('obsolete'),
          paragraph('已过时'),
        ],
      };
      final reader = ManualLibrary(library.root, bundled: {'guide': initial});
      final saved = await reader.save({
        ...initial,
        'summary': '有备注',
        'blocks': [
          heading('intro'),
          paragraph('原文'),
          heading('notes'),
          paragraph('我的批注'),
          heading('obsolete'),
          paragraph('已过时'),
        ],
      });
      expect(saved['manualBase'], isA<Map>());
      final latest = {
        ...page(),
        'title': '新标题',
        'summary': '新摘要',
        'blocks': [
          heading('intro'),
          paragraph('新版原文'),
          heading('added'),
          paragraph('新功能'),
          heading('notes'),
          paragraph('新示例'),
          heading('hidden'),
          paragraph('仍不应出现'),
        ],
      };
      final reopened = ManualLibrary(library.root, bundled: {'guide': latest});
      final merged = ((await reopened.load())['pages'] as List).single;
      expect(merged['summary'], '有备注');
      expect(merged['title'], '新标题');
      expect(merged['blocks'], [
        heading('intro'),
        paragraph('新版原文'),
        heading('added'),
        paragraph('新功能'),
        heading('notes'),
        paragraph('我的批注'),
      ]);
      expect(merged['revision'], saved['revision']);
      final again = await reopened.save(merged);
      expect(((await reopened.load())['pages'] as List).single, again);
      await reader.close();
      await reopened.close();
    },
  );

  test(
    'committed media and edits survive reopening while unused draft media is discarded',
    () async {
      final source = File(p.join(temp.path, '带标注的截图.PNG'));
      await source.writeAsBytes([1, 2, 3]);
      final used = await library.stage(source);
      final unused = await library.stage(source);
      final article = page();
      (article['blocks'] as List).add(used);
      final saved = await library.save(article);
      await library.close();
      final reopened = ManualLibrary(library.root);
      final data = await reopened.load();
      expect(data['pages'], [saved]);
      expect(data['unreadable'], isEmpty);
      expect(
        await File(p.join(reopened.media.path, used['file'])).readAsBytes(),
        [1, 2, 3],
      );
      expect(
        await File(p.join(reopened.media.path, unused['file'])).exists(),
        isFalse,
      );
      expect(await source.exists(), isTrue);
    },
  );

  test(
    'edited tutorials retain packaged and personally added images',
    () async {
      final article = page();
      final source = File(p.join(temp.path, 'annotation.png'));
      await source.writeAsBytes([1, 2, 3]);
      final imported = await library.stage(source);
      final blocks = article['blocks'] as List;
      final root = Directory(p.join('assets', 'user_manual'));
      final docs = File(p.join(root.path, 'docs-data.js')).readAsStringSync();
      final sections =
          jsonDecode(
                docs.substring(docs.indexOf('['), docs.lastIndexOf('];') + 1),
              )
              as List;
      final illustrations = <String>{};
      for (final section in sections) {
        for (final entry in section['pages']) {
          final figures = (entry['blocks'] as List).where(
            (b) => b['type'] == 'image',
          );
          expect(figures, isNotEmpty, reason: entry['id']);
          for (final figure in figures) {
            illustrations.add(figure['file']);
            final caption = figure['caption'] as String;
            expect(caption.trim(), isNotEmpty, reason: figure['file']);
            final marks = figure['marks'] as List?;
            if (marks != null) {
              expect(
                marks,
                hasLength(RegExp('[①-⑳]').allMatches(caption).length),
              );
              for (final rect in marks) {
                final [x, y, w, h] = (rect as List).cast<num>();
                expect(
                  x >= 0 &&
                      y >= 0 &&
                      w > 0 &&
                      h > 0 &&
                      x + w <= 100 &&
                      y + h <= 100,
                  isTrue,
                  reason: figure['file'],
                );
              }
            }
            blocks.add(figure);
          }
        }
      }
      expect(illustrations, contains('guide-chip-empty.png'));
      expect(illustrations, contains('guide-proxy-modes.png'));
      // Older personal copies carry callouts positioned on the original image.
      const legacyProxy = 'guide-proxy.png';
      expect(illustrations, isNot(contains(legacyProxy)));
      blocks.add({'type': 'image', 'file': legacyProxy, 'caption': '旧版代理设置'});
      final assets = Directory(p.join(root.path, 'assets'));
      expect(
        assets
            .listSync()
            .map((f) => p.basename(f.path))
            .where((name) => name.startsWith('guide-')),
        unorderedEquals([...illustrations, legacyProxy]),
      );
      blocks.add(imported);
      final saved = await library.save(article);
      expect((await library.load())['pages'], [saved]);
      expect(await library.media.list().length, 1);
      for (final invalid in [
        'guide-missing.png',
        '../guide-inpaint-mask.gif',
      ]) {
        blocks.add({'type': 'image', 'file': invalid, 'caption': ''});
        await expectLater(
          library.save({...saved, 'blocks': blocks}),
          throwsFormatException,
        );
        blocks.removeLast();
      }
    },
  );

  test('a stale edit cannot overwrite a newer revision', () async {
    final first = await library.save(page());
    final latest = await library.save({...first, 'title': '新版'});
    await expectLater(
      library.save({...first, 'title': '旧版'}),
      throwsFormatException,
    );
    expect((await library.load())['pages'], [latest]);
  });

  test('page links and section links survive saving and reopening', () async {
    final article = page();
    final cards = [
      {'target': 'guide', 'title': '读整页', 'desc': ''},
      {'target': 'guide', 'title': '#guide/intro', 'desc': '旧版链接'},
      {'target': 'guide', 'heading': 'intro', 'title': '从这里开始', 'desc': ''},
      {'target': 'guide', 'heading': '', 'title': '返回页首', 'desc': ''},
    ];
    (article['blocks'] as List).add({'type': 'cards', 'items': cards});
    final saved = await library.save(article);
    final reopened = ManualLibrary(library.root);
    expect((await reopened.load())['pages'], [saved]);
    cards.last['heading'] = '../unknown';
    await expectLater(
      library.save({...article, 'revision': saved['revision']}),
      throwsFormatException,
    );
    await reopened.close();
  });

  test(
    'refuses missing media and invalid paths and reports individual damaged pages',
    () async {
      final saved = await library.save(page());
      final invalid = {
        ...saved,
        'blocks': [
          {
            'type': 'video',
            'file': 'm-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.webm',
            'caption': '',
          },
        ],
      };
      await expectLater(library.save(invalid), throwsFormatException);
      await expectLater(
        library.save({...saved, 'id': '../outside'}),
        throwsFormatException,
      );
      await File(
        p.join(library.pages.path, 'damaged.json'),
      ).writeAsString(jsonEncode({}));
      final loaded = await library.load();
      expect(loaded['pages'], [saved]);
      expect(loaded['unreadable'], ['damaged.json']);
    },
  );
}
