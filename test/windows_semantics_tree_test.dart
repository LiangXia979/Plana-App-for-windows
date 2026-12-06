import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/windows_semantics.dart';

class _RecordingBuilder implements SemanticsUpdateBuilder {
  _RecordingBuilder(this.delegate);

  final SemanticsUpdateBuilder delegate;
  final customActions = <int, ({String? label, String? hint, int overrideId})>{};

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) {
    customActions[id] = (label: label, hint: hint, overrideId: overrideId);
    delegate.updateCustomAction(
      id: id,
      label: label,
      hint: hint,
      overrideId: overrideId,
    );
  }

  @override
  SemanticsUpdate build() => delegate.build();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Windows only receives reachable nodes and restores a reattached subtree',
    () {
      final tree = WindowsSemanticsTree();
      final alive = <int>{0, 1, 2, 3, 4};
      final writes = <int, List<int>>{};
      void node(int id, List<int> children) => tree.update(
        id,
        Int32List.fromList(children),
        Int32List(0),
        (_, connected, _) => writes[id] = connected.toList(),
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
    'Windows replays cached custom actions on reattach and reparent and strips unknown IDs',
    () {
      final tree = WindowsSemanticsTree();
      final alive = <int>{0, 1, 2, 3, 4};
      final writtenActions = <int, List<int>>{};
      final emittedCustomActions = <int, String?>{};

      void node(
        int id,
        List<int> children, {
        List<int> actions = const [],
      }) => tree.update(
        id,
        Int32List.fromList(children),
        Int32List.fromList(actions),
        (_, _, validActions) => writtenActions[id] = validActions.toList(),
      );

      void frame() {
        writtenActions.clear();
        emittedCustomActions.clear();
        final recorder = _RecordingBuilder(SemanticsUpdateBuilder());
        tree.commit(recorder, alive.contains);
        for (final entry in recorder.customActions.entries) {
          emittedCustomActions[entry.key] = entry.value.label;
        }
        recorder.build().dispose();
      }

      // Frame 1: node 4 carries custom action 7 (and an unknown action 99) while
      // its subtree under node 3 is still detached from root 0.
      tree.updateCustomAction(id: 7, label: 'Move up');
      node(3, [4]);
      node(4, [], actions: [7, 99]);
      node(1, []);
      node(2, []);
      node(0, [1, 2]);
      frame();
      expect(writtenActions.containsKey(4), isFalse);
      expect(emittedCustomActions, isEmpty);

      // Frame 2: attach subtree under node 1 without re-calling updateCustomAction.
      node(1, [3]);
      frame();
      expect(writtenActions[4], [7]);
      expect(emittedCustomActions, {7: 'Move up'});

      // Frame 3: reparent subtree to node 2; cached node 4 is re-emitted and
      // must replay custom action 7 in the same batch.
      node(1, []);
      node(2, [3]);
      frame();
      expect(writtenActions[4], [7]);
      expect(emittedCustomActions, {7: 'Move up'});

      // Frame 4: detach node 3 & 4; orphaned custom action 7 is pruned.
      alive.removeAll([3, 4]);
      frame();
      expect(emittedCustomActions, isEmpty);
    },
  );
}
