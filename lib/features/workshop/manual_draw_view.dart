import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'idea_workspace.dart';
import 'manual_picker.dart';
import 'manual_brief_dialog.dart';
import 'manual_settings.dart';
import 'idea_cast_controls.dart';

class ManualDrawView extends StatefulWidget {
  const ManualDrawView({
    super.key,
    required this.api,
    required this.catalog,
    required this.reload,
    this.sendBrief,
  });
  final Future<void> Function(String)? sendBrief;
  final IdeaWorkspace api;
  final IdeaRow catalog;
  final Future<void> Function() reload;
  @override
  State<ManualDrawView> createState() => _ManualDrawViewState();
}

class _ManualDrawViewState extends State<ManualDrawView> {
  IdeaRow? data;
  bool busy = false;
  String error = '';
  List<IdeaRow> get cards => ideaRows(data!['cards']);
  IdeaRow get cfg => data!['settings'] as IdeaRow;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    await run(() async {
      final next = await widget.api.request('manual/state') as IdeaRow;
      if (mounted) setState(() => data = next);
    });
  }

  Future<void> run(Future<void> Function() job) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<dynamic> request(String action, [IdeaRow args = const {}]) =>
      widget.api.request(
        'manual/$action',
        body: {'revision': data!['revision'], ...args},
      );
  Future<void> apply(String action, [IdeaRow args = const {}]) async {
    final d = await request(action, args) as IdeaRow;
    if (!mounted) return;
    setState(() => data = {...data!, ...d});
    if ((d['message'] ?? '') != '') notice(d['message']);
    await widget.reload();
  }

  void notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> settings() async {
    final s = await chooseManualSettings(
      context,
      cfg,
      widget.catalog,
      data!['limits'] as IdeaRow? ?? {},
    );
    if (s != null && mounted) await apply('settings', {'settings': s});
  }

  Future<void> saveRule() async {
    var name = '';
    final nameValue = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('另存为抽取规则'),
        content: TextField(
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(labelText: '规则名称'),
          onChanged: (v) => name = v,
          onSubmitted: (v) {
            if (v.trim().isNotEmpty) Navigator.pop(c, v.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (name.trim().isNotEmpty) Navigator.pop(c, name.trim());
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (nameValue == null || !mounted) return;
    final id = 'manual-${DateTime.now().microsecondsSinceEpoch}';
    final r = await widget.api.request(
      'ideas/rule-preset-save',
      body: {
        'revision': data!['revision'],
        'revisionOnly': true,
        'preset': {'id': id, 'name': nameValue, 'settings': cfg},
      },
    );
    data!['revision'] = r['revision'];
    await apply('rule', {'rule': id});
    notice('已保存规则');
  }

  Future<void> pin(IdeaRow? card) async {
    final selection = await showDialog<IdeaRow>(
      context: context,
      builder: (_) => ManualMaterialPicker(
        api: widget.api,
        revision: data!['revision'],
        categories: ideaRows(widget.catalog['categories']),
        card: card,
        categoryMode: cfg['mode'] == 'category',
        hasBatch: cards.isNotEmpty,
      ),
    );
    if (selection != null && mounted) {
      await apply('pin', {...selection, 'id': card?['id']});
    }
  }

  List<IdeaRow> supplements(IdeaRow card) =>
      ideaRows(card['supplements'] ?? card['related'] ?? []);
  Future<void> associations(IdeaRow card) async {
    final rows = ideaRows(await request('related', {'id': card['id']}));
    if (!mounted) return;
    final items = await chooseSupplements(context, rows, supplements(card));
    if (items != null && mounted) {
      await apply('supplements', {'id': card['id'], 'items': items});
    }
  }

  Future<void> export(String mode, [IdeaRow? card]) async {
    String text;
    if (mode == 'preview' && card != null) {
      final template =
          await request('template-text', {'id': card['id']}) as String;
      if (!mounted) return;
      final result = await showDialog<({String action, String text})>(
        context: context,
        builder: (_) => ManualBriefDialog(
          template: template,
          custom: card['customBrief'] as String?,
          canSend: widget.sendBrief != null,
          save: (value) async {
            if (value == card['customBrief']) return;
            final result = await widget.api.request(
              'ideas/card-brief',
              body: {
                'revision': data!['revision'],
                'id': card['id'],
                'brief': value,
                'revisionOnly': true,
              },
            );
            if (!mounted) return;
            setState(() {
              data!['revision'] = result['revision'];
              if (value == null) {
                card.remove('customBrief');
              } else {
                card['customBrief'] = value;
              }
            });
            await widget.reload();
          },
        ),
      );
      if (result == null || !mounted) return;
      mode = result.action;
      text = result.text;
    } else {
      text =
          await request('preview', {if (card != null) 'id': card['id']})
              as String;
      if (!mounted) return;
    }
    if (mode == 'assistant') {
      await widget.sendBrief!(text);
      return;
    }
    if (mode == 'file') {
      final path = await FilePicker.platform.saveFile(
        fileName: '手抽灵感.txt',
        type: FileType.custom,
        allowedExtensions: ['txt'],
      );
      if (path != null) {
        await File(path).writeAsString(text);
        notice('已导出 TXT');
      }
    } else {
      await Clipboard.setData(ClipboardData(text: text));
      notice('已复制委托文字');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
              TextButton(
                onPressed: busy ? null : load,
                child: const Text('重新读取'),
              ),
            ],
          ),
        if (data == null)
          Expanded(
            child: Center(
              child: busy
                  ? const CircularProgressIndicator()
                  : const SizedBox.shrink(),
            ),
          )
        else
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 780;
                final settingsPanel = setup();
                final content = CustomScrollView(
                  slivers: [
                    if (!wide)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: settingsPanel,
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '本批灵感 · ${cards.length}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          PopupMenuButton<String>(
                            tooltip: '批量操作',
                            enabled: !busy && cards.isNotEmpty,
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'copy', child: Text('复制本批')),
                              PopupMenuItem(
                                value: 'file',
                                child: Text('导出本批 TXT'),
                              ),
                              PopupMenuItem(
                                value: 'unlock',
                                child: Text('解除本批锁定'),
                              ),
                            ],
                            onSelected: (v) => run(() async {
                              if (v == 'unlock') {
                                await apply('unlock');
                              } else {
                                await export(v);
                              }
                            }),
                          ),
                        ],
                      ),
                    ),
                    if (cards.isEmpty)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 36),
                          child: Center(child: Text('抽取一批，或先选入一个素材。')),
                        ),
                      ),
                    SliverList.builder(
                      itemCount: cards.length,
                      itemBuilder: (c, i) => sheet(cards[i], i),
                    ),
                  ],
                );
                return wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 246,
                            child: SingleChildScrollView(child: settingsPanel),
                          ),
                          const SizedBox(width: 20),
                          Expanded(child: content),
                        ],
                      )
                    : content;
              },
            ),
          ),
        if (busy && data != null && ModalRoute.isCurrentOf(context) == true)
          const LinearProgressIndicator(minHeight: 2),
      ],
    );
  }

  Widget setup() {
    final cs = Theme.of(context).colorScheme;
    final rules = ideaRows(widget.catalog['rulePresets']);
    final id = cfg['rulePresetId'];
    return Material(
      color: cs.surfaceContainer,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.casino_outlined, color: cs.primary, size: 20),
                const SizedBox(width: 8),
                Text('抽取条件', style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            if (data!['eligible'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  "${cfg['materialScope'] == 'reviewed' ? '全部已审核' : '常用精选'} · 可抽 ${data!['eligible']} 项",
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              key: ValueKey(id),
              isExpanded: true,
              initialValue: rules.any((r) => r['id'] == id) ? id : null,
              hint: const Text('自定义'),
              decoration: const InputDecoration(labelText: '抽取规则'),
              items: [
                for (final r in rules)
                  DropdownMenuItem(
                    value: r['id'] as String,
                    child: Text(
                      r['name'],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: busy
                  ? null
                  : (v) {
                      if (v != null) run(() => apply('rule', {'rule': v}));
                    },
            ),
            const SizedBox(height: 8),
            IdeaCastControls(
              settings: cfg,
              workspace: widget.api,
              onChanged: busy
                  ? null
                  : (patch) =>
                        run(() => apply('settings', {'settings': patch})),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : () => run(settings),
                    icon: const Icon(Icons.tune, size: 16),
                    label: const Text('抽取设置'),
                  ),
                ),
                IconButton(
                  tooltip: '另存为抽取规则',
                  onPressed: busy ? null : () => run(saveRule),
                  icon: const Icon(Icons.bookmark_add_outlined),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: busy ? null : () => run(() => apply('deal')),
              icon: const Icon(Icons.casino_outlined, size: 18),
              label: Text("抽取一批 · ${cfg['batchCount']} 张"),
            ),
            TextButton.icon(
              onPressed: busy ? null : () => run(() => pin(null)),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('选入素材'),
            ),
          ],
        ),
      ),
    );
  }

  Widget sheet(IdeaRow card, int i) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final id = card['id'] as String;
    final tokens = ideaRows(card['tokens']);
    final cast = ideaRows(card['characters']);
    final extras = supplements(card);
    final avoided = List<String>.from(card['avoidGroups'] ?? []);
    final groups = tokens
        .where((t) => t['locked'] != true)
        .map((t) => t['drawGroup'])
        .whereType<String>()
        .toSet();
    const names = {'bubble': '漫画气泡', 'sceneMeme': '整场景梗'};
    return Container(
      key: ValueKey(id),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: cs.surfaceContainerLow,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('第 ${i + 1} 张', style: theme.textTheme.titleMedium),
              if (card['customBrief'] != null)
                const Padding(
                  padding: EdgeInsets.only(left: 10),
                  child: Text('委托已编辑'),
                ),
              const Spacer(),
              TextButton.icon(
                onPressed: busy ? null : () => run(() => pin(card)),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('选入素材'),
              ),
              if (groups.isNotEmpty ||
                  avoided.isNotEmpty ||
                  (cards.length > 1 && tokens.any((t) => t['locked'] == true)))
                PopupMenuButton<String>(
                  tooltip: '卡片操作',
                  enabled: !busy,
                  itemBuilder: (_) => [
                    if (cards.length > 1 &&
                        tokens.any((t) => t['locked'] == true))
                      const PopupMenuItem(
                        value: 'spread',
                        child: Text('锁定素材同步到本批'),
                      ),
                    for (final g in groups.difference(avoided.toSet()))
                      PopupMenuItem(
                        value: 'avoid-$g',
                        child: Text('暂避${names[g] ?? g}并重抽'),
                      ),
                    for (final g in avoided)
                      PopupMenuItem(
                        value: 'allow-$g',
                        child: Text('恢复${names[g] ?? g}'),
                      ),
                  ],
                  onSelected: (v) => run(() async {
                    if (v == 'spread') {
                      await apply('spread', {'id': id});
                    } else if (v.startsWith('avoid-')) {
                      await apply('reroll', {
                        'id': id,
                        'avoid': v.substring(6),
                      });
                    } else if (v.startsWith('allow-')) {
                      await apply('restore-group', {
                        'id': id,
                        'group': v.substring(6),
                      });
                    }
                  }),
                ),
            ],
          ),
          for (final (group, name) in [('theme', '主题'), ('visual', '表现')])
            if (tokens.any((t) => t['group'] == group))
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 3,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      name,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    for (final t in tokens.where((t) => t['group'] == group))
                      FilterChip(
                        selected: t['locked'] == true,
                        backgroundColor: Color.alphaBlend(
                          (group == 'theme' ? cs.tertiary : cs.primary)
                              .withValues(alpha: 0.07),
                          cs.surfaceContainerLow,
                        ),
                        selectedColor: cs.secondaryContainer,
                        showCheckmark: false,
                        avatar: t['locked'] == true
                            ? const Icon(Icons.lock_outline, size: 14)
                            : null,
                        tooltip: [
                          t['categoryName'],
                          ...?t['requiredBy'] as List?,
                        ].whereType<String>().join(' · '),
                        label: Text(t['label']),
                        onSelected: busy
                            ? null
                            : (_) => run(
                                () =>
                                    apply('lock', {'id': id, 'token': t['id']}),
                              ),
                      ),
                  ],
                ),
              ),
          if (extras.isNotEmpty)
            Wrap(
              spacing: 6,
              children: [
                for (final e in extras)
                  InputChip(
                    label: Text(e['label']),
                    avatar: const Icon(Icons.hub_outlined, size: 14),
                    onDeleted: busy
                        ? null
                        : () => run(
                            () => apply('supplements', {
                              'id': id,
                              'items': extras
                                  .where((t) => t['id'] != e['id'])
                                  .toList(),
                            }),
                          ),
                  ),
              ],
            ),
          const Divider(),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (cast.isNotEmpty)
                      FilterChip(
                        selected: card['castLocked'] == true,
                        showCheckmark: false,
                        avatar: Icon(
                          card['castLocked'] == true
                              ? Icons.lock_outline
                              : Icons.people_outline,
                          size: 16,
                        ),
                        label: Text(
                          cast.map((c) => c['displayName']).join('、'),
                        ),
                        tooltip: '锁定或解锁这张卡的角色',
                        onSelected: busy
                            ? null
                            : (_) => run(() => apply('cast-lock', {'id': id})),
                      )
                    else
                      Text(
                        "${card['count']} 人",
                        style: theme.textTheme.bodySmall,
                      ),
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => run(() => associations(card)),
                      icon: const Icon(Icons.hub_outlined, size: 16),
                      label: const Text('素材联想'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () => run(() => apply('reroll', {'id': id})),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('重抽未锁定'),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => run(() => export('preview', card)),
                      icon: const Icon(Icons.article_outlined, size: 16),
                      label: const Text('预览委托文字'),
                    ),
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => run(() => export('copy', card)),
                      icon: const Icon(Icons.copy_outlined, size: 16),
                      label: const Text('复制委托文字'),
                    ),
                    if (widget.sendBrief != null)
                      FilledButton.tonalIcon(
                        onPressed: busy
                            ? null
                            : () => run(() => export('assistant', card)),
                        icon: const Icon(Icons.send_outlined, size: 16),
                        label: const Text('发送给助手'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
