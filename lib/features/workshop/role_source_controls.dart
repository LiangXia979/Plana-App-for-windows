import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/bot_session_store.dart';
import '../../core/auth/extended_access.dart';
import '../assistant/assistant_settings.dart';
import '../assistant/widgets/library_scope_picker.dart';
import 'workshop_sources.dart';

class RoleSourceControls extends ConsumerWidget {
  const RoleSourceControls({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final WorkshopSources value;
  final ValueChanged<WorkshopSources> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final help = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final assistant = value.follow
        ? ref.watch(assistantSettingsProvider)
        : null;
    final selection = value.follow ? assistant?.value?.libraries : value.custom;
    final authorized =
        ref.watch(extendedAccessProvider) &&
        ref.watch(botSessionProvider).value != null;
    void edit({bool? follow, LibrarySelection? custom, String? mode}) =>
        onChanged(
          WorkshopSources(
            follow: follow ?? value.follow,
            custom: custom ?? value.custom,
            mode: mode ?? value.mode,
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: true, label: Text('跟随 AI 助手')),
            ButtonSegment(value: false, label: Text('自定义')),
          ],
          selected: {value.follow},
          onSelectionChanged: (s) => edit(follow: s.first),
        ),
        const SizedBox(height: 10),
        if (selection != null)
          LibraryScopePicker(
            label: '选择角色库',
            preferAbove: true,
            selection: selection,
            readOnly: value.follow,
            botAuthorized: authorized,
            onChanged: (s) => edit(custom: s),
          )
        else
          Text(
            assistant?.hasError == true
                ? '无法读取 AI 助手设置，可切换为自定义。'
                : '正在读取 AI 助手设置…',
            style: help,
          ),
        const SizedBox(height: 6),
        Text(
          value.follow
              ? '同步助手勾选的资料库和顺序，同名角色优先用靠前的库。'
              : '勾选可用的角色库，拖动调整顺序。同名角色优先用靠前的库。',
          style: help,
        ),
        const SizedBox(height: 12),
        Text('随机抽取方式', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'priority', label: Text('优先顺序')),
            ButtonSegment(value: 'balanced', label: Text('均衡随机')),
            ButtonSegment(value: 'all', label: Text('全库随机')),
          ],
          selected: {value.mode},
          onSelectionChanged: (s) => edit(mode: s.first),
        ),
        const SizedBox(height: 6),
        Text(switch (value.mode) {
          'priority' => '按库顺序抽取，候选不足时从下一个库补齐。',
          'all' => '合并所有可用角色后随机抽取，同一角色的多个形态只算一人。',
          _ => '先等概率选一个库，再随机选角色。小库和大库的机会相同。',
        }, style: help),
      ],
    );
  }
}
