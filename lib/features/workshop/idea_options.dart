import 'package:flutter/material.dart';
import 'idea_workspace.dart';

Future<IdeaRow?> chooseIdeaOptions(
  BuildContext context,
  IdeaRow current,
  List<IdeaRow> rules,
  List<IdeaRow> roles, [
  List<IdeaRow> models = const [],
]) async {
  final result = {...current};
  final available = {for (final role in roles) role['id']};
  final cast = (current['cast'] as List)
      .cast<String>()
      .where(available.contains)
      .toList();
  var query = '';
  return showDialog<IdeaRow>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        Widget select(String label, String key, List<IdeaRow> choices) {
          final value = result[key] as String? ?? '';
          final isModel = key == 'planner' || key == 'writer';
          return DropdownButtonFormField<String>(
            initialValue: isModel || choices.any((r) => r['id'] == value)
                ? value
                : '',
            isExpanded: true,
            decoration: InputDecoration(labelText: label),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(isModel ? '跟随当前助手' : '由聊天模型选择'),
              ),
              if (value.isNotEmpty &&
                  isModel &&
                  !choices.any((r) => r['id'] == value))
                DropdownMenuItem(value: value, child: const Text('已选模型暂不可用')),
              for (final x in choices)
                DropdownMenuItem(
                  value: x['id'] as String,
                  child: Text(
                    x['name'] as String,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => update(() => result[key] = v ?? ''),
          );
        }

        final shown = roles
            .where(
              (r) => (r['displayName'] as String).toLowerCase().contains(
                query.toLowerCase(),
              ),
            )
            .toList();
        return AlertDialog(
          title: const Text('抽牌设置'),
          content: SizedBox(
            width: 530,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  select('抽取预设', 'preset', rules),
                  const SizedBox(height: 14),
                  select('素材范围', 'scope', [
                    {'id': 'common', 'name': '常用精选'},
                    {'id': 'reviewed', 'name': '全部已审核'},
                  ]),
                  const SizedBox(height: 14),
                  const Divider(height: 24),
                  select('抽卡模型', 'planner', models),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('抽卡使用流式回复'),
                    subtitle: const Text('默认关闭，仅影响抽卡。订阅和内置渠道按各自支持的方式接收回复。'),
                    value: result['plannerStream'] == true,
                    onChanged: (v) => update(() => result['plannerStream'] = v),
                  ),
                  select('写词模型', 'writer', models),
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('抽卡决定素材与创作要求；写词只在点击「画这张」时使用。'),
                  ),
                  const Divider(height: 24),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('不使用 OC'),
                    value: result['noCast'] as bool,
                    onChanged: (v) => update(() => result['noCast'] = v),
                  ),
                  if (result['noCast'] != true) ...[
                    TextField(
                      decoration: const InputDecoration(
                        labelText: '搜索角色或形态',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => update(() => query = v),
                    ),
                    if (cast.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final r in roles.where(
                            (r) => cast.contains(r['id']),
                          ))
                            InputChip(
                              label: Text(r['displayName']),
                              onDeleted: () =>
                                  update(() => cast.remove(r['id'])),
                            ),
                        ],
                      ),
                    SizedBox(
                      height: 120,
                      child: ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final r = shown[i], id = r['id'] as String;
                          return CheckboxListTile(
                            dense: true,
                            title: Text(r['displayName']),
                            value: cast.contains(id),
                            onChanged: cast.length >= 6 && !cast.contains(id)
                                ? null
                                : (v) => update(
                                    () => v == true
                                        ? cast.add(id)
                                        : cast.remove(id),
                                  ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: result['note'],
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: '创作偏好（可选）'),
                    onChanged: (v) => result['note'] = v,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, {
                ...result,
                'cast': result['noCast'] == true ? <String>[] : cast,
              }),
              child: const Text('应用'),
            ),
          ],
        );
      },
    ),
  );
}
