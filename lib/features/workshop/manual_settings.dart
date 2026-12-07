import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'idea_rule_editor.dart';
import 'idea_workspace.dart';

Future<IdeaRow?> chooseManualSettings(
  BuildContext context,
  IdeaRow current,
  IdeaRow catalog,
  IdeaRow limits,
) {
  final s = jsonDecode(jsonEncode(current)) as IdeaRow;
  final categories = ideaRows(catalog['categories']);
  var section = 0;
  return showDialog<IdeaRow>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) {
        Widget choose(String title, String key, Map<String, String> options) =>
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: s[key],
                decoration: InputDecoration(
                  labelText: title,
                  border: const OutlineInputBorder(),
                ),
                items: [
                  for (final e in options.entries)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => update(() => s[key] = v),
              ),
            );
        final limited = categories.where(
          (c) => s['categories']?[c['id']]?['materialIds'] != null,
        );
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 18,
          ),
          title: const Text('抽取设置'),
          content: SizedBox(
            width: 610,
            height: math.min(520.0, MediaQuery.sizeOf(context).height * .61),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('抽取方式')),
                    ButtonSegment(value: 1, label: Text('分类范围')),
                    ButtonSegment(value: 2, label: Text('委托文字')),
                  ],
                  selected: {section},
                  onSelectionChanged: (v) => update(() => section = v.first),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: ListView(
                    key: PageStorageKey(section),
                    children: [
                      if (section == 0) ...[
                        Text(
                          '这一批抽什么',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        choose('从哪个素材库抽', 'materialScope', {
                          'common': '常用精选',
                          'reviewed': '全部已审核',
                        }),
                        DrawCount(
                          '每批张数',
                          s['batchCount'],
                          (v) => update(() => s['batchCount'] = v),
                          min: 1,
                          max: 50,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('不同卡片尽量不重复素材'),
                          value: s['varyBatch'] == true,
                          onChanged: (v) => update(() => s['varyBatch'] = v),
                        ),
                        const Divider(height: 24),
                        IdeaRuleEditor(
                          settings: s,
                          categories: categories,
                          showCastControls: false,
                          showCategories: false,
                        ),
                        const Divider(height: 24),
                        if (s['useOC'] == true)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('随机角色只选标有 girl 的角色'),
                            value: s['girlsOnly'] == true,
                            onChanged: (v) => update(() => s['girlsOnly'] = v),
                          ),
                        choose('整场景梗出现频率', 'sceneMemeMode', {
                          'rare': '偶尔出现',
                          'normal': '正常',
                          'off': '不抽取',
                        }),
                      ] else if (section == 1) ...[
                        CategoryRules(settings: s, categories: categories),
                        if (limited.isNotEmpty) ...[
                          const Divider(),
                          const Text('已指定的素材'),
                          for (final c in limited)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(c['name']),
                              subtitle: Text(
                                (limits[c['id']] as List? ?? []).join('、'),
                              ),
                              trailing: TextButton(
                                onPressed: () => update(
                                  () => s['categories'][c['id']].remove(
                                    'materialIds',
                                  ),
                                ),
                                child: const Text('解除限定'),
                              ),
                            ),
                        ],
                      ] else ...[
                        const Text('模板用于生成每张卡的委托。可在卡片预览中单独修改，再复制或发送给助手。'),
                        choose('委托文字模板', 'presetId', {
                          for (final p in ideaRows(catalog['presets']))
                            p['id'] as String: p['name'] as String,
                        }),
                        choose('素材语言', 'materialLanguage', {
                          'zh': '中文',
                          'en': '英文',
                          'zh-en': '中文（英文）',
                        }),
                        const SizedBox(height: 8),
                        TextFormField(
                          initialValue: s['note'],
                          minLines: 2,
                          maxLines: 5,
                          decoration: const InputDecoration(
                            labelText: '补充要求',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) => s['note'] = v,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, s),
              child: const Text('应用设置'),
            ),
          ],
        );
      },
    ),
  );
}
