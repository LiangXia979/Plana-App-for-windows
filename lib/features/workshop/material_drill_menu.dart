import 'package:flutter/material.dart';

import '../assistant/widgets/desktop_settings_dropdown.dart';
import 'idea_workspace.dart';
import 'material_labels.dart';
import 'draw_setting_controls.dart';
import 'rule_summary.dart' show groupLabel;

typedef MaterialFamily = ({String group, String name});

MaterialFamily? _family(IdeaRow row) {
  final name = row['family'] as String?;
  if (name == null || name.isEmpty) return null;
  return (group: row['group'] as String, name: name);
}

String materialCategoryPath(IdeaRow c) =>
    '${groupLabel(c['group'])} › ${c['family'] ?? '其他'} › ${c['name']}';

class MaterialScope {
  const MaterialScope({this.active = false, this.family, this.category});
  final bool active;
  final MaterialFamily? family;
  final IdeaRow? category;

  Map<String, String> get categoryQuery => {
    if (category != null)
      'category': category!['id']
    else if (family != null) ...{
      'family': family!.name,
      'group': family!.group,
    },
  };

  IdeaRow get request => {if (active) 'activeOnly': true, ...categoryQuery};

  bool accepts(IdeaRow c) =>
      (category == null || category!['id'] == c['id']) &&
      (family == null || family == _family(c));

  String get label {
    if (category != null) {
      final parent = _family(category!)?.name ?? groupLabel(category!['group']);
      return '$parent › ${category!['name']}';
    }
    if (family != null) {
      return '${active ? "当前规则" : "全部"} › ${groupLabel(family!.group)} · ${family!.name}';
    }
    return active ? '当前规则' : '全部分类';
  }
}

class MaterialDrillMenu extends StatelessWidget {
  const MaterialDrillMenu({
    super.key,
    required this.scope,
    required this.categories,
    this.available = const {},
    this.library = false,
    this.total,
    this.controller,
    this.onOpenChanged,
    required ValueChanged<MaterialScope> this.onChanged,
  }) : selectedIds = const [],
       onConfirm = null;

  const MaterialDrillMenu.multiple({
    super.key,
    required this.categories,
    required this.selectedIds,
    required ValueChanged<List<String>> this.onConfirm,
  }) : scope = const MaterialScope(),
       available = const {},
       library = true,
       total = null,
       controller = null,
       onOpenChanged = null,
       onChanged = null;

  final MaterialScope scope;
  final List<IdeaRow> categories;
  final IdeaRow available;
  final bool library;
  final MenuController? controller;
  final ValueChanged<bool>? onOpenChanged;
  final int? total;
  final ValueChanged<MaterialScope>? onChanged;
  final List<String> selectedIds;
  final ValueChanged<List<String>>? onConfirm;
  bool get multiple => onConfirm != null;

  @override
  Widget build(BuildContext context) => DesktopSettingsMenu(
    id: multiple ? 'material-edit-categories' : 'material-category',
    controller: controller,
    onOpenChanged: onOpenChanged,
    label: '素材分类',
    // Use the same overlay as the tab or editor for tooltips and dismissal.
    useRootOverlay: false,
    prominent: library && !multiple,
    minMenuWidth: multiple
        ? 0
        : library
        ? 620
        : 584,
    maxMenuHeight: multiple
        ? 454
        : library
        ? 446
        : 416,
    leading: const Icon(Icons.layers_outlined, size: 18),
    summary: !multiple
        ? scope.label
        : selectedIds.isEmpty
        ? '选择素材分类'
        : '素材分类 · ${selectedIds.length}',
    menu: (height) => [
      SizedBox(
        height: height,
        child: TooltipTheme(
          data: TooltipTheme.of(context).copyWith(preferBelow: false),
          child: _SplitPanel(this),
        ),
      ),
    ],
  );
}

class _SplitPanel extends StatefulWidget {
  const _SplitPanel(this.menu);
  final MaterialDrillMenu menu;
  @override
  State<_SplitPanel> createState() => _SplitPanelState();
}

class _SplitPanelState extends State<_SplitPanel> {
  static const limit = 30;
  MaterialDrillMenu get menu => widget.menu;
  late final chosen = menu.selectedIds.toSet();
  final search = TextEditingController();
  late MaterialFamily? cursor = menu.scope.category == null
      ? menu.scope.family
      : _family(menu.scope.category!);
  late MaterialScope scope = menu.scope;
  List<IdeaRow> get visibleCategories =>
      scope.active && menu.available.isNotEmpty
      ? menu.categories
            .where((c) => menu.available[c['id']]?['active'] == true)
            .toList()
      : menu.categories;
  late final byId = {for (final c in menu.categories) c['id'] as String: c};

  Map<MaterialFamily, List<IdeaRow>> groupByFamily() {
    final grouped = <MaterialFamily, List<IdeaRow>>{};
    for (final c in visibleCategories) {
      if (_family(c) case final f?) (grouped[f] ??= []).add(c);
    }
    return grouped;
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void close() => MenuController.maybeOf(context)?.close();

  void toggle(String id) {
    if (!chosen.contains(id) && chosen.length >= limit) return;
    setState(() {
      if (!chosen.remove(id)) chosen.add(id);
    });
  }

  String examples(IdeaRow c) {
    final list = menu.library
        ? c['examples']
        : menu.available[c['id']]?['examples'];
    return (list as List?)?.whereType<String>().map(workshopLabel).join('、') ??
        '';
  }

  Widget railItem(MaterialFamily? family, List<IdeaRow> items) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final selected = cursor == family;
    final count = items.where((c) => chosen.contains(c['id'])).length;
    final name = family?.name ?? '全部';
    return Tooltip(
      message: family == null ? '查看全部小类' : '查看$name的小类',
      child: Material(
        color: selected ? cs.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey(
            family == null
                ? 'material-root'
                : 'material-enter-${family.group}-$name',
          ),
          onTap: () => setState(() => cursor = family),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: selected ? cs.onSecondaryContainer : cs.onSurface,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  count > 0 ? '$count/${items.length}' : '${items.length}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: count > 0 ? cs.primary : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget rail(Map<MaterialFamily, List<IdeaRow>> groups) =>
      SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            railItem(null, visibleCategories),
            for (final group in ['theme', 'visual'])
              if (groups.keys.any((f) => f.group == group)) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 4, 3),
                  child: Text(
                    '${groupLabel(group)}大组',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                for (final e in groups.entries.where(
                  (e) => e.key.group == group,
                ))
                  railItem(e.key, e.value),
              ],
          ],
        ),
      );

  Widget option(
    String title,
    MaterialScope value, {
    String detail = '',
    String meta = '',
    IconData? icon,
  }) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final id = value.category?['id'] as String?;
    final current = menu.multiple
        ? chosen.contains(id)
        : scope.active == value.active &&
              scope.family == value.family &&
              scope.category?['id'] == id;
    final disabled = menu.multiple && !current && chosen.length >= limit;
    void select() {
      if (menu.multiple) {
        toggle(id!);
      } else if (!menu.library && value.family == null && id == null) {
        // The two scope shortcuts refine the open panel. Only a concrete
        // category or the picker's confirmation should return to the results.
        setState(() {
          scope = value;
          if (!groupByFamily().containsKey(cursor)) cursor = null;
        });
        if (!current) menu.onChanged!(value);
      } else {
        close();
        if (!current) menu.onChanged!(value);
      }
    }

    final quick = icon != null;
    final accent = current || quick || value.family != null;
    final base = settingSurface(theme);
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
    );
    return Material(
      color: current
          ? Color.alphaBlend(cs.primary.withValues(alpha: .09), base)
          : quick
          ? Colors.transparent
          : base,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: current
              ? cs.primary
              : quick
              ? Colors.transparent
              : cs.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: disabled ? null : select,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, color: cs.primary, size: 18),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: disabled
                                ? theme.disabledColor
                                : accent
                                ? cs.primary
                                : cs.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (meta.isNotEmpty)
                          Text(
                            meta,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: cs.primary,
                            ),
                          ),
                      ],
                    ),
                    if (detail.isNotEmpty)
                      Text(
                        detail,
                        style: caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (menu.multiple)
                Checkbox(
                  key: ValueKey('material-check-$id'),
                  value: current,
                  visualDensity: VisualDensity.compact,
                  onChanged: disabled ? null : (_) => select(),
                )
              else if (current)
                Icon(Icons.check, size: 17, color: cs.primary),
            ],
          ),
        ),
      ),
    );
  }

  Widget leaf(IdeaRow c) {
    final info = menu.available[c['id']];
    final sample = examples(c);
    final family = _family(c);
    return option(
      cursor == null && family != null
          ? "${family.name} · ${c['name']}"
          : c['name'],
      MaterialScope(active: scope.active, category: c),
      meta: [
        groupLabel(c['group']),
        if (c['randomizable'] == false) '仅供查阅',
        if (info?['active'] == true) '当前规则已启用',
        if (info?['count'] != null) "${info['count']} 项",
        if (menu.library && c['total'] != null) "${c['total']} 条",
      ].join(' · '),
      detail: sample.isEmpty ? '' : '示例 · $sample',
    );
  }

  Widget quickChoices(bool compact) {
    final enabled = menu.available.values
        .where((v) => v['active'] == true)
        .length;
    return Row(
      children: [
        if (!menu.library) ...[
          Expanded(
            child: option(
              compact ? '当前规则' : '当前规则（仅启用分类）',
              const MaterialScope(active: true),
              icon: compact ? null : Icons.auto_awesome_outlined,
              detail: compact || menu.available.isEmpty
                  ? ''
                  : '本规则已启用 $enabled 个分类',
            ),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: option(
            '全部分类',
            const MaterialScope(),
            icon: compact ? null : Icons.layers_outlined,
            detail: compact
                ? ''
                : [
                    '共 ${menu.categories.length} 个${menu.library ? '' : '可抽'}分类',
                    if (menu.total != null) '${menu.total} 条素材',
                  ].join(' · '),
          ),
        ),
      ],
    );
  }

  Widget selection() => SizedBox(
    height: 34,
    child: chosen.isEmpty
        ? Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '点击右侧小类，可跨大类多选',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        : ListView(
            scrollDirection: Axis.horizontal,
            primary: false,
            children: [
              for (final id in chosen)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InputChip(
                    label: Text(
                      byId[id] == null ? id : materialCategoryPath(byId[id]!),
                    ),
                    deleteIcon: Icon(
                      Icons.close,
                      size: 16,
                      key: ValueKey('material-remove-$id'),
                    ),
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => toggle(id),
                  ),
                ),
            ],
          ),
  );

  Widget actions() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '已选 ${chosen.length} / $limit',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
        TextButton(
          onPressed: chosen.isEmpty ? null : () => setState(chosen.clear),
          child: const Text('清空'),
        ),
        TextButton(onPressed: close, child: const Text('取消')),
        FilledButton(
          onPressed: chosen.isEmpty
              ? null
              : () {
                  close();
                  menu.onConfirm!(chosen.toList());
                },
          child: const Text('确定'),
        ),
      ],
    ),
  );

  Widget results(Map<MaterialFamily, List<IdeaRow>> groups) {
    final query = search.text.trim().toLowerCase(), at = cursor;
    final items = at == null
        ? visibleCategories
        : groups[at] ?? const <IdeaRow>[];
    final matches = items
        .where(
          (c) =>
              query.isEmpty ||
              '${materialCategoryPath(c)} ${examples(c)}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    final showFamily = !menu.multiple && at != null && query.isEmpty;
    return ListView.separated(
      key: ValueKey((at, query, scope.active)),
      primary: false,
      padding: const EdgeInsets.all(9),
      itemCount: matches.isEmpty ? 1 : matches.length + (showFamily ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        if (matches.isEmpty) {
          return Text(
            menu.categories.isEmpty ? '请先导入含分类的素材库' : '没有匹配的分类，试试切换大类或关键词',
          );
        }
        if (showFamily && i == 0) {
          return option(
            '全部「${at.name}」',
            MaterialScope(active: scope.active, family: at),
            meta: '${groupLabel(at.group)}大组 · ${items.length} 个小类',
            detail: '同时筛选「${at.name}」下的所有小类素材',
          );
        }
        return leaf(matches[i - (showFamily ? 1 : 0)]);
      },
    );
  }

  Widget searchField() => TextField(
    controller: search,
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(
      hintText: '搜索大类、小类或示例素材',
      hintStyle: Theme.of(context).textTheme.bodySmall,
      isDense: true,
      filled: true,
      fillColor: settingSurface(Theme.of(context)),
      prefixIcon: const Icon(Icons.search, size: 18),
      prefixIconConstraints: const BoxConstraints(minWidth: 34),
      suffixIcon: search.text.isEmpty
          ? null
          : IconButton(
              tooltip: '清除搜索',
              icon: const Icon(Icons.clear, size: 16),
              onPressed: () => setState(search.clear),
            ),
      suffixIconConstraints: const BoxConstraints(maxHeight: 34),
      contentPadding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final groups = groupByFamily();
      final theme = Theme.of(context);
      final compact = size.maxHeight < 320 || size.maxWidth < 480;
      final short = size.maxHeight < 230;
      final closeButton = IconButton(
        tooltip: '关闭分类',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.close, size: 17),
        onPressed: close,
      );
      return ColoredBox(
        key: const ValueKey('material-split-panel'),
        color: settingsBackground(theme),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 3, 10, 6),
              child: Column(
                children: [
                  if (!compact)
                    Row(
                      children: [
                        Icon(
                          Icons.layers_outlined,
                          size: 17,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            menu.multiple
                                ? '选择素材归属分类'
                                : menu.library
                                ? '筛选素材库分类'
                                : '筛选可抽素材',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        closeButton,
                      ],
                    ),
                  Row(
                    children: [
                      Expanded(child: searchField()),
                      if (compact) closeButton,
                    ],
                  ),
                  if (!menu.multiple || !short) ...[
                    const SizedBox(height: 6),
                    if (menu.multiple) selection() else quickChoices(compact),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: (size.maxWidth * .27).clamp(100.0, 158.0),
                    child: rail(groups),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: results(groups)),
                ],
              ),
            ),
            if (menu.multiple) ...[const Divider(height: 1), actions()],
          ],
        ),
      );
    },
  );
}
