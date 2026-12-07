import 'package:flutter/material.dart';
import 'idea_workspace.dart';
import 'idea_cast_controls.dart';

class DrawCount extends StatelessWidget {
  const DrawCount(
    this.label,
    this.value,
    this.onChanged, {
    super.key,
    this.min = 0,
    required this.max,
  });
  final String label;
  final int value, min, max;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        tooltip: '减少$label',
        onPressed: value > min ? () => onChanged(value - 1) : null,
        icon: const Icon(Icons.remove, size: 17),
      ),
      Text('$value', style: Theme.of(context).textTheme.titleSmall),
      IconButton(
        tooltip: '增加$label',
        onPressed: value < max ? () => onChanged(value + 1) : null,
        icon: const Icon(Icons.add, size: 17),
      ),
    ],
  );
}

class IdeaRuleEditor extends StatefulWidget {
  const IdeaRuleEditor({
    super.key,
    required this.settings,
    required this.categories,
    this.showCastControls = true,
    this.showCategories = true,
  });
  final bool showCastControls, showCategories;
  final IdeaRow settings;
  final List<IdeaRow> categories;
  @override
  State<IdeaRuleEditor> createState() => _IdeaRuleEditorState();
}

class _IdeaRuleEditorState extends State<IdeaRuleEditor> {
  IdeaRow get s => widget.settings;
  @override
  Widget build(BuildContext context) {
    final mixed = s['mode'] != 'category';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showCastControls)
          IdeaCastControls(
            settings: s,
            onChanged: (patch) => setState(() => s.addAll(patch)),
          ),
        Text('每张怎样搭配素材', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'mixed', label: Text('按总数随机')),
            ButtonSegment(value: 'category', label: Text('按分类定量')),
          ],
          selected: {mixed ? 'mixed' : 'category'},
          onSelectionChanged: (v) => setState(() => s['mode'] = v.first),
        ),
        const SizedBox(height: 8),
        Text(mixed ? '分别设定主题和表现的总数，再从启用的分类中随机抽。' : '在「分类范围」为每个小类指定每张抽几项。'),
        if (mixed) ...[
          DrawCount(
            '主题素材',
            s['themeCount'] ?? 2,
            (v) => setState(() => s['themeCount'] = v),
            max: 30,
          ),
          DrawCount(
            '表现素材',
            s['visualCount'] ?? 2,
            (v) => setState(() => s['visualCount'] = v),
            max: 30,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('同一张内，每个分类最多抽一项'),
            value: s['distinctCategories'] == true,
            onChanged: (v) => setState(() => s['distinctCategories'] = v),
          ),
        ],
        if (widget.showCategories) ...[
          const Divider(),
          CategoryRules(settings: s, categories: widget.categories),
        ],
      ],
    );
  }
}

class CategoryRules extends StatefulWidget {
  const CategoryRules({
    super.key,
    required this.settings,
    required this.categories,
  });
  final IdeaRow settings;
  final List<IdeaRow> categories;
  @override
  State<CategoryRules> createState() => _CategoryRulesState();
}

class _CategoryRulesState extends State<CategoryRules> {
  IdeaRow get s => widget.settings;
  bool get mixed => s['mode'] != 'category';
  IdeaRow get cats => s.putIfAbsent('categories', () => <String, dynamic>{});
  IdeaRow get families => s.putIfAbsent('families', () => <String, dynamic>{});
  IdeaRow config(IdeaRow c) =>
      cats[c['id']] ??
      {'enabled': c['defaultEnabled'] != false, 'count': 1, 'weight': 1};
  void patch(IdeaRow c, IdeaRow changes) =>
      cats[c['id']] = {...config(c), ...changes};
  String priority(IdeaRow cfg) => cfg['required'] == true
      ? 'required'
      : cfg['preferred'] == true
      ? 'preferred'
      : 'normal';
  String label(String v) => switch (v) {
    'required' => '每张至少一项',
    'preferred' => '更常抽到',
    _ => '普通',
  };
  Widget priorityField(String title, IdeaRow cfg, ValueChanged<IdeaRow> save) {
    final value = priority(cfg);
    return DropdownButtonFormField<String>(
      key: ValueKey((title, value)),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: title,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        for (final k in [
          'normal',
          if (mixed || value == 'preferred') 'preferred',
          'required',
        ])
          DropdownMenuItem(
            value: k,
            child: Text(!mixed && k == 'preferred' ? '更常抽到（仅随机模式）' : label(k)),
          ),
      ],
      onChanged: (k) => setState(
        () => save({
          ...cfg,
          'preferred': k == 'preferred',
          'required': k == 'required',
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<IdeaRow>>{};
    for (final c in widget.categories.where(
      (c) => c['randomizable'] != false,
    )) {
      groups.putIfAbsent(c['family'] ?? '其他', () => []).add(c);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('分类范围', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          mixed
              ? '展开一组，选择可抽的小类。「更常抽到」会把相对权重乘以 3，「每张至少一项」会占用一个名额。'
              : '展开一组，勾选小类并设置每张的项数。未勾选的小类不参与抽取。',
        ),
        const SizedBox(height: 8),
        for (final entry in groups.entries)
          Builder(
            builder: (context) {
              final group = entry.key, rows = entry.value;
              final enabled = rows
                  .where((c) => config(c)['enabled'] != false)
                  .length;
              final family = families[group] as IdeaRow? ?? {};
              void toggle(IdeaRow c, bool on) =>
                  patch(c, {'enabled': on, if (!on) 'required': false});
              return ExpansionTile(
                key: PageStorageKey(group),
                tilePadding: EdgeInsets.zero,
                title: Text(group),
                subtitle: Text(
                  '已启用 $enabled / ${rows.length} 个小类${priority(family) == 'normal' ? '' : ' · ${label(priority(family))}'}',
                ),
                childrenPadding: const EdgeInsets.only(left: 12, bottom: 12),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed: enabled == rows.length
                              ? null
                              : () => setState(() {
                                  for (final c in rows) {
                                    toggle(c, true);
                                  }
                                }),
                          child: const Text('整组启用'),
                        ),
                      ),
                      Expanded(
                        child: TextButton(
                          onPressed: enabled == 0 && family['required'] != true
                              ? null
                              : () => setState(() {
                                  for (final c in rows) {
                                    toggle(c, false);
                                  }
                                  families[group] = {
                                    ...family,
                                    'required': false,
                                  };
                                }),
                          child: const Text('整组停用'),
                        ),
                      ),
                    ],
                  ),
                  if (mixed || priority(family) != 'normal')
                    priorityField(
                      '这组的抽取偏好',
                      family,
                      (v) => families[group] = v,
                    ),
                  for (final c in rows)
                    Builder(
                      builder: (context) {
                        final cfg = config(c), on = cfg['enabled'] != false;
                        final key = mixed ? 'weight' : 'count';
                        final value = (cfg[key] as num?)?.toInt() ?? 1;
                        void enable(bool v) => setState(() {
                          toggle(c, v);
                          if (!v &&
                              rows.every(
                                (r) => config(r)['enabled'] == false,
                              )) {
                            families[group] = {...family, 'required': false};
                          }
                        });
                        return ExpansionTile(
                          key: PageStorageKey(c['id']),
                          tilePadding: EdgeInsets.zero,
                          leading: Checkbox(
                            semanticLabel: '启用${c['name']}',
                            value: on,
                            onChanged: (v) => enable(v!),
                          ),
                          title: Text(c['name']),
                          subtitle: Text(
                            !on
                                ? '不参与抽取'
                                : mixed
                                ? '${label(priority(cfg))} · 权重 $value'
                                : '每张 $value 项',
                          ),
                          children: on
                              ? [
                                  if (mixed || priority(cfg) != 'normal')
                                    priorityField(
                                      '小类抽取偏好',
                                      cfg,
                                      (v) => cats[c['id']] = v,
                                    ),
                                  DrawCount(
                                    mixed ? '相对权重' : '每张抽几项',
                                    value,
                                    (v) => setState(() => patch(c, {key: v})),
                                    max: mixed ? 1000 : 20,
                                  ),
                                ]
                              : const [Text('勾选后可调整此分类。')],
                        );
                      },
                    ),
                ],
              );
            },
          ),
        for (final name in families.keys.where(
          (k) => !groups.containsKey(k) && priority(families[k]) != 'normal',
        ))
          priorityField(
            '已有跨组规则 · $name',
            families[name],
            (v) => families[name] = v,
          ),
      ],
    );
  }
}
