import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../desktop/library_controls.dart';
import 'idea_workspace.dart';
import 'idea_rule_editor.dart';

const _statuses = {
  'common': '常用精选',
  'reviewed': '已审核',
  'pending': '待审核',
  'archived': '已归档',
};

class IdeaLibraryView extends StatefulWidget {
  const IdeaLibraryView({
    super.key,
    required this.tab,
    required this.api,
    required this.catalog,
    required this.reload,
    required this.useRule,
  });
  final int tab;
  final IdeaWorkspace api;
  final IdeaRow catalog;
  final Future<void> Function() reload;
  final ValueChanged<String> useRule;
  @override
  State<IdeaLibraryView> createState() => _IdeaLibraryViewState();
}

class _IdeaLibraryViewState extends State<IdeaLibraryView> {
  String query = '', category = '', status = '', error = '';
  static const pageSize = 40;
  int page = 0, serial = 0;
  bool templates = false;
  AsyncSnapshot<({int total, List<IdeaRow> rows})> results =
      const AsyncSnapshot.waiting();
  Timer? debounce;
  final search = TextEditingController();
  @override
  void initState() {
    super.initState();
    if (widget.tab == 1) _search();
  }

  @override
  void didUpdateWidget(IdeaLibraryView old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab) {
      serial++;
      debounce?.cancel();
      query = '';
      search.clear();
      page = 0;
      error = '';
    }
    if (widget.tab == 1 &&
        (old.tab != 1 ||
            old.catalog['revision'] != widget.catalog['revision'])) {
      _search();
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    super.dispose();
  }

  void _search({bool waitForTyping = false}) {
    debounce?.cancel();
    final ticket = ++serial;
    setState(() => results = const AsyncSnapshot.waiting());
    Future<void> readPage() async {
      try {
        final data = await widget.api.request(
          'ideas/search',
          query: {
            'q': query,
            'category': category,
            'status': status,
            'page': '$page',
          },
        );
        if (!mounted || ticket != serial) return;
        final total = data['total'] as int;
        if (page > 0 && page * pageSize >= total) {
          page = total == 0 ? 0 : (total - 1) ~/ pageSize;
          _search();
          return;
        }
        setState(
          () => results = AsyncSnapshot.withData(ConnectionState.done, (
            total: total,
            rows: ideaRows(data['rows']),
          )),
        );
      } catch (e, stack) {
        if (mounted && ticket == serial) {
          setState(
            () => results = AsyncSnapshot.withError(
              ConnectionState.done,
              e,
              stack,
            ),
          );
        }
      }
    }

    if (waitForTyping) {
      debounce = Timer(const Duration(milliseconds: 200), readPage);
    } else {
      readPage();
    }
  }

  Future<bool> _mutate(String action, IdeaRow body) async {
    try {
      await widget.api.request(
        'ideas/$action',
        body: {
          ...body,
          'revision': widget.catalog['revision'],
          'revisionOnly': true,
        },
      );
      await widget.reload();
      if (mounted && error.isNotEmpty) setState(() => error = '');
      return true;
    } catch (e) {
      if (mounted) setState(() => error = '$e');
      return false;
    }
  }

  Future<void> _edit(String kind, [IdeaRow? old]) async {
    final row = Map<String, dynamic>.from(old ?? {});
    final material = kind == 'material', rule = kind == 'rule-preset';
    final cats = ideaRows(widget.catalog['categories']);
    final ids = List<String>.from(
      row['categoryIds'] ?? [category.isNotEmpty ? category : cats.first['id']],
    );
    var label = (row[material ? 'label' : 'name'] ?? '') as String;
    var aliases = (row['aliases'] as List? ?? []).join('、');
    var review = row['status'] as String? ?? 'pending';
    var people = row['minPeople'] as int? ?? 1;
    var note = row[material ? 'note' : 'template'] as String? ?? '';
    final settings =
        jsonDecode(
              jsonEncode(
                row['settings'] ??
                    {
                      'mode': 'mixed',
                      'themeCount': 2,
                      'visualCount': 2,
                      'count': 1,
                      'useOC': true,
                    },
              ),
            )
            as IdeaRow;
    String problem = '';
    final content = await showDialog<IdeaRow>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          return AlertDialog(
            title: Text(
              '${old == null ? '添加' : '编辑'}${material
                  ? '素材'
                  : rule
                  ? '抽取预设'
                  : '导出模板'}',
            ),
            content: SizedBox(
              width: 530,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      initialValue: label,
                      decoration: const InputDecoration(labelText: '名称'),
                      onChanged: (v) => label = v,
                    ),
                    if (material) ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: ids.first,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '主分类'),
                        items: [
                          for (final c in cats)
                            DropdownMenuItem(
                              value: c['id'] as String,
                              child: Text('${c['family']} · ${c['name']}'),
                            ),
                        ],
                        onChanged: (v) => ids[0] = v!,
                      ),
                      TextFormField(
                        initialValue: aliases,
                        decoration: const InputDecoration(
                          labelText: '别名（用顿号隔开）',
                        ),
                        onChanged: (v) => aliases = v,
                      ),
                      DropdownButtonFormField<int>(
                        initialValue: people,
                        decoration: const InputDecoration(labelText: '最低人数'),
                        items: [
                          for (var i = 1; i <= 6; i++)
                            DropdownMenuItem(value: i, child: Text('$i')),
                        ],
                        onChanged: (v) => people = v!,
                      ),
                      DropdownButtonFormField<String>(
                        initialValue: review,
                        decoration: const InputDecoration(labelText: '审核状态'),
                        items: [
                          for (final e in _statuses.entries)
                            DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ),
                        ],
                        onChanged: (v) => review = v!,
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (rule)
                      IdeaRuleEditor(settings: settings, categories: cats)
                    else
                      TextFormField(
                        initialValue: note,
                        minLines: 2,
                        maxLines: 12,
                        decoration: InputDecoration(
                          labelText: material ? '备注' : '导出模板',
                        ),
                        onChanged: (v) => note = v,
                      ),
                    if (problem.isNotEmpty)
                      Text(
                        problem,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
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
                onPressed: () {
                  if (label.trim().isEmpty) {
                    update(() => problem = '请输入名称');
                    return;
                  }
                  if (rule) row['settings'] = settings;
                  if (material) {
                    row.addAll({
                      'label': label.trim(),
                      'categoryIds': ids.toSet().toList(),
                      'minPeople': people,
                      'aliases': aliases
                          .split('、')
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toList(),
                      'note': note,
                    });
                  } else {
                    row['name'] = label.trim();
                    if (!rule) row['template'] = note;
                  }
                  Navigator.pop(
                    context,
                    material
                        ? {'material': row, 'status': review}
                        : {'preset': row},
                  );
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
    if (content != null) await _mutate('$kind-save', content);
  }

  Future<void> _remove(String kind, IdeaRow row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认移除？'),
        content: Text(row['label'] ?? row['name'] ?? row['title'] ?? '这条记录'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _mutate('$kind-delete', {'id': row['id']});
  }

  Future<void> _transfer(bool export) async {
    try {
      if (export) {
        final path = await FilePicker.platform.saveFile(
          fileName: 'idea-library-backup.json',
          type: FileType.custom,
          allowedExtensions: ['json'],
        );
        if (path == null) return;
        await File(
          path,
        ).writeAsString(jsonEncode(await widget.api.request('ideas/export')));
      } else {
        final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['json'],
        );
        if (picked == null) return;
        final payload = jsonDecode(
          await File(picked.files.single.path!).readAsString(),
        );
        final args = {
          'payload': payload,
          'mode': 'merge',
          'revision': widget.catalog['revision'],
        };
        final preview = await widget.api.request(
          'ideas/import',
          body: {...args, 'dryRun': true},
        );
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('合并素材库'),
            content: Text(jsonEncode(preview['preview'])),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('合并'),
              ),
            ],
          ),
        );
        if (ok != true) return;
        if (!await _mutate('import', args)) return;
      }
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(export ? 'Idea 库已导出' : '已完成合并')));
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final material = widget.tab == 1, presets = widget.tab == 2;
    final kind = material
        ? 'material'
        : templates
        ? 'preset'
        : 'rule-preset';
    final total = results.data?.total ?? 0;
    final filtered =
        query.isNotEmpty ||
        (material && (category.isNotEmpty || status.isNotEmpty));
    void resetFilters() {
      search.clear();
      setState(() {
        query = category = status = '';
        page = 0;
      });
      if (material) _search();
    }

    final list = material
        ? results.data?.rows ?? const <IdeaRow>[]
        : ideaRows(widget.catalog[templates ? 'presets' : 'rulePresets'])
              .where(
                (r) => (r['name'] as String).toLowerCase().contains(
                  query.toLowerCase(),
                ),
              )
              .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 222,
              child: LibrarySearchField(
                controller: search,
                hint: material ? '搜索素材名称或别名' : '搜索预设',
                onChanged: (v) {
                  setState(() {
                    query = v;
                    page = 0;
                  });
                  if (material) _search(waitForTyping: true);
                },
              ),
            ),
            if (material) ...[
              _LibraryFilter(
                label: '素材分类',
                value: category,
                choices: {
                  '': '全部分类',
                  for (final c in ideaRows(widget.catalog['categories']))
                    c['id'] as String: c['name'] as String,
                },
                onChanged: (v) {
                  category = v;
                  page = 0;
                  _search();
                },
              ),
              _LibraryFilter(
                label: '审核状态',
                value: status,
                choices: const {'': '全部状态', ..._statuses},
                onChanged: (v) {
                  status = v;
                  page = 0;
                  _search();
                },
              ),
            ],
            if (presets)
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('抽取规则')),
                  ButtonSegment(value: true, label: Text('导出模板')),
                ],
                selected: {templates},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => templates = s.first),
              ),
            OutlinedButton.icon(
              label: Text(
                material
                    ? '添加素材'
                    : templates
                    ? '添加模板'
                    : '添加规则',
              ),
              icon: const Icon(Icons.add, size: 17),
              onPressed: () => _edit(kind),
            ),
            if (material)
              PopupMenuButton<bool>(
                tooltip: '导入与导出',
                itemBuilder: (_) => const [
                  PopupMenuItem(value: false, child: Text('导入并合并素材')),
                  PopupMenuItem(value: true, child: Text('导出完整 Idea 库')),
                ],
                onSelected: _transfer,
              ),
          ],
        ),
        if (error.isNotEmpty)
          SelectableText(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),

        const SizedBox(height: 10),
        Expanded(
          child: material && results.hasError
              ? _LibraryMessage(
                  title: '素材读取失败',
                  description: results.error.toString(),
                  action: TextButton.icon(
                    onPressed: _search,
                    icon: const Icon(Icons.refresh),
                    label: const Text('重试'),
                  ),
                )
              : material && !results.hasData
              ? const Center(
                  child: CircularProgressIndicator(semanticsLabel: '正在读取素材'),
                )
              : list.isEmpty
              ? _LibraryMessage(
                  title: filtered
                      ? '没有匹配条目'
                      : material
                      ? '素材库为空'
                      : (templates ? '还没有导出模板' : '还没有抽取规则'),
                  description: filtered
                      ? '可以清除筛选，查看全部条目。'
                      : material
                      ? '添加素材，或从已有的 Idea 库导入。'
                      : '可用上方的添加按钮创建第一条。',
                  action: filtered
                      ? TextButton(
                          onPressed: resetFilters,
                          child: const Text('清除筛选'),
                        )
                      : null,
                )
              : ListView.separated(
                  key: ValueKey((
                    widget.tab,
                    templates,
                    page,
                    query,
                    category,
                    status,
                  )),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final r = list[i];
                    final title = (r['label'] ?? r['name']) as String;
                    final subtitle = material
                        ? '${_statuses[r['status']]}   ·   ${ideaRows(widget.catalog['categories']).where((c) => (r['categoryIds'] as List).contains(c['id'])).map((c) => c['name']).join(' / ')}'
                        : (templates
                              ? r['template']
                              : '${r['settings']['themeCount'] ?? 0} 项主题　${r['settings']['visualCount'] ?? 0} 项视觉');
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      title: Text(title),
                      subtitle: subtitle.toString().isEmpty
                          ? null
                          : Text(
                              subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                      onTap: () => _edit(kind, r),
                      trailing: Wrap(
                        children: [
                          if (presets && !templates)
                            IconButton(
                              tooltip: '使用这个预设抽牌',
                              icon: const Icon(Icons.auto_awesome_outlined),
                              onPressed: () => widget.useRule(r['id']),
                            ),
                          IconButton(
                            tooltip: '移除',
                            icon: const Icon(
                              Icons.remove_circle_outline,
                              size: 18,
                            ),
                            onPressed: () => _remove(kind, r),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        if (material && total > 0)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                '共 $total 项　 第 ${page + 1} / ${(total / pageSize).ceil()} 页',
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              IconButton(
                tooltip: '上一页',
                icon: const Icon(Icons.chevron_left),
                onPressed: page > 0
                    ? () {
                        page--;
                        _search();
                      }
                    : null,
              ),
              IconButton(
                tooltip: '下一页',
                icon: const Icon(Icons.chevron_right),
                onPressed: (page + 1) * pageSize < total
                    ? () {
                        page++;
                        _search();
                      }
                    : null,
              ),
            ],
          ),
      ],
    );
  }
}

class _LibraryMessage extends StatelessWidget {
  const _LibraryMessage({
    required this.title,
    required this.description,
    this.action,
  });
  final String title, description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              SelectableText(
                description,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (action != null) ...[const SizedBox(height: 8), action!],
            ],
          ),
        ),
      ),
    );
  }
}

class _LibraryFilter extends StatelessWidget {
  const _LibraryFilter({
    required this.label,
    required this.value,
    required this.choices,
    required this.onChanged,
  });
  final String label, value;
  final Map<String, String> choices;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final e in choices.entries)
        MenuItemButton(
          trailingIcon: e.key == value
              ? const Icon(Icons.check, size: 16)
              : null,
          onPressed: () => onChanged(e.key),
          child: Text(e.value),
        ),
    ],
    builder: (context, controller, _) => Tooltip(
      message: label,
      child: OutlinedButton.icon(
        onPressed: controller.isOpen ? controller.close : controller.open,
        iconAlignment: IconAlignment.end,
        icon: const Icon(Icons.arrow_drop_down, size: 18),
        label: Text(choices[value] ?? choices['']!),
      ),
    ),
  );
}
