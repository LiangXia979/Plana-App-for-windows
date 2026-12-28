import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ui/setting_row.dart';
import '../app_help_trace.dart';

class HelpTraceSettings extends ConsumerWidget {
  const HelpTraceSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(helpTraceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingRow(
          icon: Icons.troubleshoot_outlined,
          title: '查询调试日志',
          desc: '仅在本次运行中保留最近 20 条查询。截图查询只记识别状态和候选功能，不保存图片或识别文字。关闭后清空。',
          value: entries != null,
          onChanged: ref.read(helpTraceProvider.notifier).enable,
        ),
        if (entries != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: const Icon(Icons.list_alt_outlined, size: 18),
              label: Text('查看日志（${entries.length}）'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => const _TraceDialog(),
              ),
            ),
          ),
      ],
    );
  }
}

class _TraceDialog extends ConsumerWidget {
  const _TraceDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(helpTraceProvider) ?? const [];
    return AlertDialog(
      title: const Text('查询调试日志'),
      content: SizedBox(
        width: 520,
        height: 348,
        child: items.isEmpty
            ? const Center(child: Text('还没有帮助查询记录'))
            : SingleChildScrollView(
                child: SelectableText(
                  items.join('\n\n'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(height: 1.55),
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: items.isEmpty
              ? null
              : () => ref.read(helpTraceProvider.notifier).enable(true),
          child: const Text('清空日志'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
