import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/windows_semantics.dart';

class _ActionBuilder implements SemanticsUpdateBuilder {
  final definitions = <(int, String?, String?, int)>[];

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) {
    definitions.add((id, label, hint, overrideId));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'two views keep separate roots and incremental updates when the studio closes',
    () {
      final main = WindowsSemanticsTree();
      final studio = WindowsSemanticsTree();
      final views = {
        main: {0, 1},
        studio: {0, 2},
      };
      final sent = <int, List<int>>{};
      final builder = _ActionBuilder();
      void node(WindowsSemanticsTree tree, int id, List<int> children) {
        tree.update(
          id,
          traversal: Int32List.fromList(children),
          hitTest: Int32List.fromList(children),
          actions: Int32List(0),
          write: (_, traversal, _, _) => sent[id] = traversal.toList(),
        );
      }

      for (final id in [1, 2]) {
        final frame = WindowsSemanticsTree();
        node(frame, 0, [id]);
        node(frame, id, []);
        frame.commitForViews(builder, views);
        expect(sent, {
          0: [id],
          id: <int>[],
        });
        sent.clear();
      }
      final frame = WindowsSemanticsTree();
      node(frame, 2, []);
      frame.commitForViews(builder, views);
      expect(sent.keys, [2]);
      sent.clear();
      final rootOnly = WindowsSemanticsTree();
      node(rootOnly, 0, [1]);
      rootOnly.commitForViews(builder, views);
      expect(sent, {
        0: [1],
      });
      sent.clear();
      node(main, 1, []);
      main.commit(builder, views[main]!.contains);
      expect(sent.keys, [1]);
    },
  );

  test(
    'Windows only receives reachable nodes and restores a reattached subtree',
    () {
      final tree = WindowsSemanticsTree();
      final alive = <int>{0, 1, 2, 3, 4};
      final writes = <int, List<int>>{};
      void node(int id, List<int> children) => tree.update(
        id,
        traversal: Int32List.fromList(children),
        hitTest: Int32List(0),
        actions: Int32List(0),
        write: (_, connected, _, _) => writes[id] = connected.toList(),
      );
      void frame() {
        writes.clear();
        final builder = SemanticsUpdateBuilder();
        tree.commit(builder, alive.contains);
        builder.build().dispose();
      }

      node(3, [4]);
      node(4, []);
      node(1, []);
      node(2, [0, 2, 90]);
      node(0, [1, 2]);
      frame();
      expect(writes, {
        0: [1, 2],
        1: [],
        2: [],
      });
      node(1, [3]);
      frame();
      expect(writes, {
        1: [3],
        3: [4],
        4: [],
      });
      node(1, []);
      node(2, [3]);
      frame();
      expect(writes, {
        1: [],
        2: [3],
        3: [4],
        4: [],
      });
      alive.remove(3);
      frame();
      expect(writes, {2: []});
      frame();
      expect(writes, isEmpty);
    },
  );

  test(
    'replayed nodes submit their known action definitions once per frame',
    () {
      final tree = WindowsSemanticsTree();
      final builder = _ActionBuilder();
      final writes = <int, List<int>>{};
      void node(int id, List<int> children, List<int> actions) => tree.update(
        id,
        traversal: Int32List.fromList(children),
        hitTest: Int32List(0),
        actions: Int32List.fromList(actions),
        write: (_, _, _, sent) => writes[id] = sent.toList(),
      );
      void commit() {
        writes.clear();
        builder.definitions.clear();
        tree.commit(builder, (_) => true);
      }

      node(0, [1], []);
      node(1, [2], [7, 99]);
      node(2, [], [7]);
      tree.updateCustomAction(
        id: 7,
        label: 'Move',
        hint: 'Earlier',
        overrideId: 4,
      );
      commit();
      expect(builder.definitions, [(7, 'Move', 'Earlier', 4)]);
      expect(writes, {
        0: [],
        1: [7],
        2: [7],
      });
      commit();
      expect(builder.definitions, isEmpty);
      expect(writes, isEmpty);

      node(0, [], []);
      commit();
      expect(builder.definitions, isEmpty);
      node(0, [1], []);
      commit();
      expect(writes, {
        0: [],
        1: [7],
        2: [7],
      });
      expect(builder.definitions, [(7, 'Move', 'Earlier', 4)]);

      tree.updateCustomAction(id: 99, label: 'Move to end');
      commit();
      expect(writes, {
        1: [7, 99],
      });
      expect(builder.definitions, [
        (7, 'Move', 'Earlier', 4),
        (99, 'Move to end', null, -1),
      ]);
    },
  );

  test('hit testing follows paint order and only targets reachable nodes', () {
    final tree = WindowsSemanticsTree();
    final builder = _ActionBuilder();
    final hits = <int, List<int>>{};
    void node(int id, List<int> traversal, List<int> paint) => tree.update(
      id,
      traversal: Int32List.fromList(traversal),
      hitTest: Int32List.fromList(paint),
      actions: Int32List(0),
      write: (_, _, children, _) => hits[id] = children.toList(),
    );
    void commit() {
      hits.clear();
      tree.commit(builder, (_) => true);
    }

    node(0, [1, 2], [2, 99, 1]);
    node(1, [], []);
    node(2, [4], [4, 3, 99]);
    node(3, [], []);
    node(4, [], []);
    commit();
    expect(hits[0], [2, 1]);
    expect(hits[2], [4]);
    // The portal paints under 2 but is reached through 1 for traversal.
    node(1, [3], []);
    commit();
    expect(hits[2], [4, 3]);
    node(1, [], []);
    commit();
    expect(hits[2], [4]);
  });
}
