import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/workshop/idea_library_view.dart';
import 'package:plana_app/features/workshop/idea_workspace.dart';

class _Library extends IdeaWorkspace {
  final calls = <({Map<String, String> params, Completer<IdeaRow> reply})>[];
  @override
  Future<dynamic> request(
    String path, {
    IdeaRow? body,
    Map<String, String>? query,
  }) {
    expect(path, 'ideas/search');
    final reply = Completer<IdeaRow>();
    calls.add((params: query!, reply: reply));
    return reply.future;
  }

  void respond(String? label, int total) => calls.last.reply.complete({
    'total': total,
    'rows': <IdeaRow>[
      if (label != null)
        {'label': label, 'status': 'common', 'categoryIds': <String>[]},
    ],
  });
}

void main() {
  testWidgets(
    'narrow presets distinguishes an empty list from an empty search',
    (tester) async {
      tester.view.physicalSize = const Size(390, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _Library();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: IdeaLibraryView(
              tab: 2,
              api: api,
              catalog: {'rulePresets': <IdeaRow>[]},
              reload: () async {},
              useRule: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('还没有抽取规则'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '雨伞');
      await tester.pump();
      expect(find.text('没有匹配条目'), findsOneWidget);
      await tester.tap(find.text('清除筛选'));
      await tester.pump();
      expect(find.text('还没有抽取规则'), findsOneWidget);
      expect(api.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search never presents stale rows, offers retry and clears empty filters',
    (tester) async {
      final api = _Library();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: IdeaLibraryView(
              tab: 1,
              api: api,
              catalog: {'categories': <IdeaRow>[]},
              reload: () async {},
              useRule: (_) {},
            ),
          ),
        ),
      );
      api.respond('雨伞', 48);
      await tester.pump();
      expect(find.text('雨伞'), findsOneWidget);
      await tester.tap(find.byTooltip('下一页'));
      await tester.pump();
      expect(api.calls.last.params['page'], '1');
      final previous = api.calls.last.reply;
      await tester.enterText(find.byType(TextField), 'abc');
      await tester.pump();
      expect(find.text('雨伞'), findsNothing);
      expect(find.byTooltip('下一页'), findsNothing);
      await tester.pump(const Duration(milliseconds: 201));
      expect(api.calls.last.params, {
        'q': 'abc',
        'page': '0',
        'category': '',
        'status': '',
      });
      api.calls.last.reply.completeError(StateError('离线'));
      await tester.pump();
      expect(find.text('素材读取失败'), findsOneWidget);
      expect(find.text('没有匹配条目'), findsNothing);
      previous.complete({'total': 48, 'rows': <IdeaRow>[]});
      await tester.pump();
      expect(find.text('素材读取失败'), findsOneWidget);
      await tester.tap(find.text('重试'));
      api.respond(null, 0);
      await tester.pump();
      expect(find.text('没有匹配条目'), findsOneWidget);
      await tester.tap(find.text('清除筛选'));
      expect(api.calls.last.params['q'], '');
      api.respond('雨伞', 48);
      await tester.pump();
      expect(find.text('雨伞'), findsOneWidget);
      await tester.tap(find.byTooltip('下一页'));
      api.respond(null, 40);
      await tester.pump();
      expect(api.calls.last.params['page'], '0');
      api.respond('雨伞', 40);
      await tester.pump();
      expect(find.textContaining('1 / 1'), findsOneWidget);
    },
  );
}
