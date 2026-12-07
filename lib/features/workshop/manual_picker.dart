import 'dart:async';
import 'package:flutter/material.dart';
import 'idea_workspace.dart';

Future<List<IdeaRow>?> chooseSupplements(
  BuildContext context,
  List<IdeaRow> suggestions,
  List<IdeaRow> saved,
) {
  final selected = {for (final r in saved) r['id']: r};
  var filter = '';
  return showDialog<List<IdeaRow>>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) {
        final rows = suggestions
            .where(
              (r) => [
                r['label'],
                r['tag'],
                r['categoryName'],
              ].join(' ').toLowerCase().contains(filter),
            )
            .toList();
        return AlertDialog(
          title: const Text('素材联想'),
          content: SizedBox(
            width: 490,
            height: 390,
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    labelText: '筛选联想',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) =>
                      update(() => filter = v.trim().toLowerCase()),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(child: Text('当前没有匹配的联想'))
                      : ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (c, i) {
                            final r = rows[i];
                            return CheckboxListTile(
                              value: selected.containsKey(r['id']),
                              title: Text(r['label']),
                              subtitle: Text(
                                [r['tag'], r['categoryName']]
                                    .where((x) => x != null && x != '')
                                    .join(' · '),
                              ),
                              onChanged: (v) => update(() {
                                if (v == true) {
                                  selected[r['id']] = r;
                                } else {
                                  selected.remove(r['id']);
                                }
                              }),
                            );
                          },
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
              onPressed: () => Navigator.pop(dialog, selected.values.toList()),
              child: Text('保留 ${selected.length} 项'),
            ),
          ],
        );
      },
    ),
  );
}

class ManualMaterialPicker extends StatefulWidget {
  const ManualMaterialPicker({
    super.key,
    required this.api,
    required this.revision,
    required this.categories,
    required this.card,
    required this.categoryMode,
    required this.hasBatch,
  });
  final IdeaWorkspace api;
  final int revision;
  final List<IdeaRow> categories;
  final IdeaRow? card;
  final bool categoryMode, hasBatch;
  @override
  State<ManualMaterialPicker> createState() => _ManualMaterialPickerState();
}

class _ManualMaterialPickerState extends State<ManualMaterialPicker> {
  String query = '', category = '', replace = '', error = '';
  int offset = 0, total = 0, serial = 0;
  bool loading = true, all = false;
  List<IdeaRow> rows = [];
  IdeaRow? selected;
  Timer? timer;
  @override
  void initState() {
    super.initState();
    search();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> search() async {
    final ticket = ++serial;
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final res = await widget.api.request(
        'manual/find',
        body: {'revision': widget.revision, 'q': query, 'offset': offset},
      );
      if (mounted && ticket == serial) {
        setState(() {
          rows = ideaRows(res['rows']);
          total = res['total'];
          loading = false;
        });
      }
    } catch (e) {
      if (mounted && ticket == serial) {
        setState(() {
          error = '$e';
          loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sel = selected;
    final cats = sel == null
        ? <IdeaRow>[]
        : widget.categories
              .where(
                (c) =>
                    c['randomizable'] != false &&
                    (sel['categoryIds'] as List).contains(c['id']),
              )
              .toList();
    final group = cats.where((c) => c['id'] == category).firstOrNull?['group'];
    final tokens = widget.card == null
        ? <IdeaRow>[]
        : ideaRows(widget.card!['tokens']);
    final slots = tokens.where(
      (t) =>
          t['locked'] != true &&
          t['group'] == group &&
          (!widget.categoryMode || t['categoryId'] == category),
    );
    return AlertDialog(
      title: const Text('选入素材'),
      content: SizedBox(
        width: 500,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: '搜索素材或别名',
              ),
              onChanged: (v) {
                query = v;
                offset = 0;
                timer?.cancel();
                serial++;
                setState(() {
                  loading = true;
                });
                timer = Timer(const Duration(milliseconds: 230), search);
              },
            ),
            if (error.isNotEmpty) Text(error),
            Expanded(
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (c, i) {
                        final r = rows[i];
                        return ListTile(
                          dense: true,
                          selected: sel?['id'] == r['id'],
                          title: Text(r['label']),
                          onTap: () => setState(() {
                            selected = r;
                            category =
                                widget.categories
                                    .where(
                                      (c) =>
                                          c['randomizable'] != false &&
                                          (r['categoryIds'] as List).contains(
                                            c['id'],
                                          ),
                                    )
                                    .firstOrNull?['id'] ??
                                '';
                            replace = '';
                          }),
                        );
                      },
                    ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  '${total == 0 ? 0 : offset + 1}–${(offset + 40).clamp(0, total)} / $total',
                ),
                IconButton(
                  tooltip: '上一页',
                  onPressed: !loading && offset > 0
                      ? () {
                          offset -= 40;
                          search();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                IconButton(
                  tooltip: '下一页',
                  onPressed: !loading && offset + 40 < total
                      ? () {
                          offset += 40;
                          search();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (sel != null) ...[
              Text(
                sel['label'],
                style: Theme.of(context).textTheme.titleMedium,
              ),
              DropdownButton<String>(
                isExpanded: true,
                value: category.isEmpty ? null : category,
                items: [
                  for (final c in cats)
                    DropdownMenuItem(
                      value: c['id'] as String,
                      child: Text(c['name']),
                    ),
                ],
                onChanged: (v) => setState(() {
                  category = v!;
                  replace = '';
                }),
              ),
              if (widget.hasBatch)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: all,
                  title: const Text('同步到本批所有卡'),
                  onChanged: (v) => setState(() => all = v == true),
                ),
              if (!all && widget.card != null)
                DropdownButton<String>(
                  isExpanded: true,
                  value: replace,
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('添加到空余名额／锁定已有素材'),
                    ),
                    for (final t in slots)
                      DropdownMenuItem(
                        value: t['id'] as String,
                        child: Text('替换 · ${t['label']}'),
                      ),
                  ],
                  onChanged: (v) => setState(() => replace = v!),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: sel == null || category.isEmpty
              ? null
              : () => Navigator.pop(context, {
                  'material': {'id': sel['id'], 'categoryId': category},
                  'target': all
                      ? 'all'
                      : widget.card == null
                      ? 'new'
                      : 'card',
                  'replace': replace,
                }),
          child: const Text('选入并锁定'),
        ),
      ],
    );
  }
}
