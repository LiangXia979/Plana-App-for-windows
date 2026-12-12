import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'idea_workspace.dart';
import 'rule_summary.dart';

Future<IdeaRow?> chooseDrawRule(
  BuildContext context,
  List<IdeaRow> rules,
  List<IdeaRow> categories,
  String selected, {
  bool ai = false,
  IdeaRow materialNames = const {},
}) {
  final groups = <String, int>{};
  final keywords = <String, String>{};
  final core = <String, String>{};
  for (final r in rules) {
    final group = ruleGroupName(r['name']);
    groups[group] = (groups[group] ?? 0) + 1;
    final cfg = r['settings'] as IdeaRow? ?? {};
    core[r['id']] = ruleCategories(
      cfg,
      categories,
      summarize: true,
    ).join(' ').toLowerCase();
    keywords[r['id']] =
        '${r['name']} ${cfg['direction'] ?? ''} ${ruleCategories(cfg, categories).join(' ')} ${ruleMaterialTerms(cfg, materialNames).join(' ')}'
            .toLowerCase();
  }
  var filter = '', query = '';
  return showDialog<IdeaRow>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final theme = Theme.of(context), colors = theme.colorScheme;
        final words = query.toLowerCase().split(RegExp(r'\s+'));
        final exact = <IdeaRow>[],
            mustDraw = <IdeaRow>[],
            optional = <IdeaRow>[];
        for (final r in rules) {
          if (filter.isNotEmpty && ruleGroupName(r['name']) != filter) continue;
          final id = r['id'];
          if (words.every((r['name'] as String).toLowerCase().contains)) {
            exact.add(r);
          } else if (words.every(core[id]!.contains)) {
            mustDraw.add(r);
          } else if (words.every(keywords[id]!.contains)) {
            optional.add(r);
          }
        }
        final shown = [...exact, ...mustDraw, ...optional];
        Widget groupButton(String name, int count) {
          final active = filter == name;
          return ListTile(
            key: ValueKey('rule-group-$name'),
            minTileHeight: 36,
            visualDensity: VisualDensity.compact,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            title: Text(
              name.isEmpty ? '全部' : name,
              style: theme.textTheme.bodyMedium,
            ),
            trailing: Text('$count', style: theme.textTheme.labelMedium),
            selected: active,
            selectedTileColor: colors.secondaryContainer,
            onTap: () => update(() => filter = name),
          );
        }

        Widget rule(IdeaRow r) {
          final s = r['settings'] as IdeaRow? ?? {};
          final active = r['id'] == selected;
          final required = ruleCategories(
            s,
            categories,
            summarize: true,
            materialNames: materialNames,
          );
          final range = required.isEmpty
              ? ruleCategories(s, categories)
              : const <String>[];
          final details = [
            if (usesRestricted(s)) '仅限「全部已审核」',
            ...required,
            if (range.isNotEmpty)
              "随机范围  ${range.take(5).join('、')}${range.length > 5 ? ' 等 ${range.length} 类' : ''}",
            if (s['count'] != null) '${s['count']} 人',
            if (s['useOC'] != null && !ai)
              s['useOC'] == true ? '使用 OC' : '不使用 OC',
          ];
          return Material(
            color: active
                ? colors.primaryContainer.withValues(alpha: .45)
                : colors.surfaceContainerLowest,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: active ? colors.primary : colors.outlineVariant,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('choose-rule-${r['id']}'),
              onTap: () => Navigator.pop(context, r),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (active)
                          Icon(
                            Icons.check_circle,
                            size: 16,
                            color: colors.primary,
                          ),
                        Text(
                          ruleTitle(r['name'], filter),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          ruleSummary(s, categories, batch: !ai),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.primary,
                          ),
                        ),
                      ],
                    ),
                    if (s['direction'] case final String cue
                        when cue.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(cue, style: theme.textTheme.bodyMedium),
                    ],
                    if (details.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        details.join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }

        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 20,
          ),
          child: SizedBox(
            width: 830,
            height: math.min(660, MediaQuery.sizeOf(context).height * .86),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '选择抽取规则',
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        tooltip: '关闭',
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    decoration: const InputDecoration(
                      hintText: '搜规则、分类、限定素材或创作思路',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => update(() => query = v.trim()),
                  ),
                  if (ai)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.auto_awesome_outlined),
                      title: const Text('自由抽牌'),
                      subtitle: const Text('从多套规则抽取，再挑选灵感'),
                      selected: selected.isEmpty,
                      onTap: () => Navigator.pop(context, <String, dynamic>{
                        'id': '',
                        'name': '自由抽牌',
                      }),
                    ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final list = shown.isEmpty
                            ? const Center(child: Text('没有匹配的规则，试试其他分类或关键词'))
                            : ListView.separated(
                                key: ValueKey((filter, query)),
                                itemCount: shown.length,
                                itemBuilder: (_, i) => rule(shown[i]),
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 8),
                              );
                        if (box.maxWidth < 590) {
                          return Column(
                            children: [
                              DropdownButton<String>(
                                isExpanded: true,
                                value: filter,
                                items: [
                                  for (final entry in {
                                    '': rules.length,
                                    ...groups,
                                  }.entries)
                                    DropdownMenuItem(
                                      value: entry.key,
                                      child: Text(
                                        "${entry.key.isEmpty ? '全部' : entry.key}  ${entry.value}",
                                      ),
                                    ),
                                ],
                                onChanged: (v) => update(() => filter = v!),
                              ),
                              Expanded(child: list),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            SizedBox(
                              width: 170,
                              child: Material(
                                color: Colors.transparent,
                                child: ListView(
                                  children: [
                                    groupButton('', rules.length),
                                    for (final e in groups.entries)
                                      groupButton(e.key, e.value),
                                  ],
                                ),
                              ),
                            ),
                            const VerticalDivider(width: 28),
                            Expanded(child: list),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}
