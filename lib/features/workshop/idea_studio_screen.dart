import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'idea_workspace_provider.dart';
import 'idea_library_view.dart';
import 'manual_draw_view.dart';
import 'idea_options.dart';
import 'idea_workspace.dart';
import 'package:file_picker/file_picker.dart';
import 'tarot_card.dart';
import 'idea_draw_monitor.dart';

class IdeaStudioScreen extends StatefulWidget {
  const IdeaStudioScreen({super.key, this.workspace, this.sendBrief});
  final Future<void> Function(String)? sendBrief;
  final IdeaWorkspace? workspace;
  @override
  State<IdeaStudioScreen> createState() => _IdeaStudioScreenState();
}

class _IdeaStudioScreenState extends State<IdeaStudioScreen> {
  late final IdeaWorkspace api =
      widget.workspace ??
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(ideaWorkspaceProvider);
  IdeaRow? catalog;
  IdeaRow state = {'phase': 'idle', 'cards': []};
  IdeaRow options = {
    'planner': '',
    'writer': '',
    'preset': '',
    'scope': '',
    'plannerStream': false,
    'cast': <String>[],
    'noCast': false,
    'note': '',
  };
  Timer? timer;
  int tab = 0;
  String error = '', selected = '';
  String notice = '';
  bool pending = false;
  final drafts = <String, TextEditingController>{};
  final images = <String, Future<Uint8List>>{};
  bool get busy => state['phase'] == 'planning' || state['phase'] == 'drawing';
  List<IdeaRow> get cards => ideaRows(state['cards']);
  void _select(String id) => setState(() {
    selected = selected == id ? '' : id;
    notice = '';
  });

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    timer?.cancel();
    for (final c in drafts.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _catalog() async {
    final data = await api.request('ideas/catalog') as IdeaRow;
    if (mounted) setState(() => catalog = data);
  }

  void _adopt(IdeaRow next) {
    if (!mounted) return;
    setState(() {
      state = next;
      error = '';
      if (!cards.any((r) => r['id'] == selected)) selected = '';
    });
    timer?.cancel();
    if (busy) timer = Timer(const Duration(seconds: 2), _refresh);
  }

  Future<void> _refresh() async {
    try {
      _adopt(await api.request('constellation/state') as IdeaRow);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _connect() async {
    setState(() {
      pending = true;
      error = '';
    });
    try {
      await api.connect();
      await _catalog();
      await _refresh();
      if (mounted && state['options'] != null) {
        setState(() => options = state['options'] as IdeaRow);
      }
    } catch (e) {
      debugPrint('Idea workspace: $e');
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> _action(String name, IdeaRow body) async {
    if (pending || (busy && name != 'stop-plan')) return;
    setState(() {
      pending = true;
      error = '';
    });
    try {
      final data =
          await api.request('constellation/$name', body: body) as IdeaRow;
      _adopt(data);
      if (name == 'plan' && mounted) setState(() => selected = '');
      if (name == 'edit' && mounted) setState(() => notice = '已保存创作要求');
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> _options() async {
    if (catalog == null || pending) return;
    setState(() => pending = true);
    try {
      final data = await Future.wait<dynamic>([
        api.request('workshop/models'),
        api.request('ideas/ocs').then((v) => ideaRows(v['records'])),
      ]);
      if (!mounted) return;
      final result = await chooseIdeaOptions(
        context,
        options,
        ideaRows(catalog!['rulePresets']),
        ideaRows(data[1]),
        ideaRows(data[0]),
      );
      if (result != null && mounted) {
        final saved = await api.request('constellation/options', body: result);
        if (mounted) setState(() => options = saved['options'] as IdeaRow);
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final inset = box.maxWidth < 660 ? 14.0 : 30.0;
            return Padding(
              padding: EdgeInsets.fromLTRB(inset, 20, inset, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 24,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (Navigator.canPop(context)) const BackButton(),
                          Text(
                            '灵感工坊',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final (i, label, icon) in [
                              (0, '星座牌', Icons.style_outlined),
                              (4, '手动抽取', Icons.casino_outlined),
                              (1, '素材库', Icons.grid_view),
                              (2, '预设', Icons.tune),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 5),
                                child: Semantics(
                                  selected: tab == i,
                                  child: TextButton.icon(
                                    onPressed: () => setState(() => tab = i),
                                    icon: Icon(icon, size: 17),
                                    style: TextButton.styleFrom(
                                      backgroundColor: tab == i
                                          ? cs.secondaryContainer
                                          : Colors.transparent,
                                      foregroundColor: tab == i
                                          ? cs.onSecondaryContainer
                                          : cs.onSurfaceVariant,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 15,
                                        vertical: 11,
                                      ),
                                    ),
                                    label: Text(label),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (catalog == null && !pending && error.isNotEmpty)
                        TextButton.icon(
                          icon: const Icon(Icons.folder_open),
                          label: const Text('选择原 Idea 库'),
                          onPressed: () async {
                            final folder = await FilePicker.platform
                                .getDirectoryPath();
                            if (folder != null && mounted) {
                              api.importFrom = folder;
                              await _connect();
                            }
                          },
                        ),
                    ],
                  ),
                  const Divider(height: 24),
                  if (error.isNotEmpty ||
                      (tab == 0 && state['phase'] == 'error'))
                    Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            error.isNotEmpty ? error : (state['message'] ?? ''),
                            style: TextStyle(color: cs.error),
                          ),
                        ),
                        TextButton(
                          onPressed: pending ? null : _connect,
                          child: const Text('重新读取'),
                        ),
                      ],
                    ),
                  if (catalog == null) ...[
                    if (pending) const LinearProgressIndicator(),
                    const Spacer(),
                  ] else if (tab == 4)
                    Expanded(
                      child: ManualDrawView(
                        sendBrief: widget.sendBrief,
                        api: api,
                        catalog: catalog!,
                        reload: _catalog,
                      ),
                    )
                  else if (tab != 0)
                    Expanded(
                      child: IdeaLibraryView(
                        tab: tab,
                        api: api,
                        catalog: catalog!,
                        reload: _catalog,
                        useRule: (v) => setState(() {
                          options = {...options, 'preset': v};
                          tab = 0;
                        }),
                      ),
                    )
                  else
                    Expanded(
                      child: ListView(
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 14,
                            runSpacing: 6,
                            children: [
                              Text(
                                _ruleName(),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Wrap(
                                spacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    icon: const Icon(Icons.tune, size: 18),
                                    label: const Text('抽牌设置'),
                                    onPressed: pending || busy
                                        ? null
                                        : _options,
                                  ),
                                  if (state['phase'] == 'planning')
                                    FilledButton.icon(
                                      icon: const Icon(Icons.stop, size: 17),
                                      label: Text(
                                        state['stopping'] == true
                                            ? '正在停止…'
                                            : '停止抽牌',
                                      ),
                                      onPressed:
                                          pending || state['stopping'] == true
                                          ? null
                                          : () => _action('stop-plan', {}),
                                    )
                                  else
                                    FilledButton.icon(
                                      icon: const Icon(
                                        Icons.auto_awesome,
                                        size: 17,
                                      ),
                                      label: Text(
                                        cards.isEmpty ? '抽三张牌' : '重新抽牌',
                                      ),
                                      onPressed: pending || busy
                                          ? null
                                          : () => _action('plan', options),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          if (busy) ...[
                            const SizedBox(height: 12),
                            const LinearProgressIndicator(minHeight: 2),
                            const SizedBox(height: 6),
                            Text(state['message'] ?? ''),
                          ],
                          if (!busy &&
                              (state['message'] == '已停止抽牌' ||
                                  (state['phase'] == 'ready' &&
                                      cards.length < 3 &&
                                      cards.isNotEmpty)))
                            Text(state['message'] ?? ''),
                          if (cards.isEmpty && !busy)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 100),
                              child: Center(child: Text('等待抽牌')),
                            ),
                          if (cards.isNotEmpty)
                            LayoutBuilder(
                              builder: (context, space) {
                                final narrow = space.maxWidth < 495;
                                final width = narrow
                                    ? math.min(178.0, space.maxWidth * .68)
                                    : math.min(
                                        236.0,
                                        (space.maxWidth - 50) / 3,
                                      );
                                final deck = Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final (i, card) in cards.indexed) ...[
                                      if (i != 0)
                                        SizedBox(width: narrow ? 12 : 20),
                                      SizedBox(
                                        width: width,
                                        height: width / TarotCard.aspect,
                                        child: TarotCard(
                                          key: ValueKey(card['id']),
                                          index: i,
                                          materials: _materialNames(card),
                                          title: card['title'],
                                          selected: selected == card['id'],
                                          onTap: () =>
                                              _select(card['id'] as String),
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 25,
                                  ),
                                  child: narrow
                                      ? SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: deck,
                                        )
                                      : Center(child: deck),
                                );
                              },
                            ),
                          for (final card in cards.where(
                            (r) => r['id'] == selected,
                          ))
                            _details(card),
                          if (cards.isNotEmpty || state['runEvents'] != null)
                            _monitor(),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  List<String> _materialNames(IdeaRow card) => [
    ...ideaRows(card['materials']).map((t) => t['label'] as String),
    ...(card['supplements'] as List).cast<String>(),
  ];

  Widget _monitor() {
    final card = cards.where((c) => c['id'] == selected).firstOrNull;
    final audit = card?['audit'] as IdeaRow?;
    final logs = card == null ? state['runEvents'] : audit?['events'];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: IdeaDrawMonitor(
        events: logs == null ? null : ideaRows(logs),
        audit: audit,
        supplements: (card?['supplements'] as List? ?? []).cast<String>(),
      ),
    );
  }

  String _ruleName() {
    final rule = ideaRows(
      catalog!['rulePresets'],
    ).where((r) => r['id'] == options['preset']).firstOrNull;
    return rule?['name'] as String? ?? '自由抽牌';
  }

  Future<void> _chooseCardStyle(IdeaRow card) async {
    Future<List<IdeaRow>> readStyles() async =>
        ideaRows(await api.request('constellation/styles'));
    Future<List<IdeaRow>>? styles;
    final choice = await showDialog<IdeaRow>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('选择本张牌的画风'),
          content: SizedBox(
            width: 380,
            child: FutureBuilder<List<IdeaRow>>(
              future: styles ??= readStyles(),
              builder: (context, result) {
                if (result.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator(
                    semanticsLabel: '正在读取画风',
                  );
                }
                if (result.hasError) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SelectableText('画风读取失败\n${result.error}'),
                      TextButton.icon(
                        onPressed: () => update(() => styles = null),
                        icon: const Icon(Icons.refresh),
                        label: const Text('重试'),
                      ),
                    ],
                  );
                }
                final choices = [
                  {'id': '', 'name': '沿用创作页画风'},
                  ...result.requireData,
                ];
                return ListView.builder(
                  shrinkWrap: true,
                  itemCount: choices.length,
                  itemBuilder: (context, i) {
                    final row = choices[i];
                    final current = row['id'] == (card['style'] ?? '');
                    return ListTile(
                      selected: current,
                      title: Text(row['name']),
                      trailing: current ? const Icon(Icons.check) : null,
                      onTap: () => Navigator.pop(ctx, row),
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
    if (choice != null && mounted) {
      await _action('set-style', {
        'id': card['id'],
        'style': choice['id'],
        'styleName': choice['id'] == '' ? '' : choice['name'],
      });
    }
  }

  Widget _details(IdeaRow card) {
    final id = card['id'] as String;
    final editor = drafts.putIfAbsent(
      id,
      () => TextEditingController(text: card['brief']),
    );
    final cs = Theme.of(context).colorScheme;
    final locked = busy || pending;
    final done = card['image'] != null;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 930),
        child: Material(
          color: cs.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: cs.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        card['reserve'] == true
                            ? "${card['title']}（备选）"
                            : card['title'],
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    if (notice.isNotEmpty)
                      Text(
                        notice,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                  ],
                ),
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if ((card['cast'] as List).isNotEmpty)
                      Text(
                        (card['cast'] as List).join('　·　'),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    if (done)
                      Text(
                        '出图画风 · ${card['drawnStyleName'] ?? card['styleName'] ?? '无画风'}',
                      )
                    else
                      OutlinedButton.icon(
                        icon: const Icon(Icons.palette_outlined, size: 17),
                        label: Text(
                          '画风 · ${(card['styleName'] as String?)?.isNotEmpty == true ? card['styleName'] : '沿用创作页画风'}',
                        ),
                        onPressed: locked ? null : () => _chooseCardStyle(card),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  key: ValueKey(id),
                  controller: editor,
                  readOnly: done || busy,
                  minLines: 3,
                  maxLines: 14,
                  decoration: const InputDecoration(
                    labelText: '创作要求',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  '${card['audit'] == null ? '旧牌保存的素材' : '创作采用的素材'}　${_materialNames(card).join('、')}',
                ),
                if (card['audit'] != null)
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: editor,
                    builder: (context, value, _) => Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: SelectableText(
                        '${value.text == card['sourceBrief'] ? '选择依据' : '原方案的选择依据'}　${card['reason']}',
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                if (done) ...[
                  FutureBuilder<Uint8List>(
                    future: images.putIfAbsent(
                      '$id-${card['imageLabel']}',
                      () => api.image(id),
                    ),
                    builder: (context, result) => result.hasData
                        ? Image.memory(
                            result.requireData,
                            height: 260,
                            fit: BoxFit.contain,
                          )
                        : result.hasError
                        ? Text('${result.error}')
                        : const LinearProgressIndicator(),
                  ),
                  if (card['review'] != null)
                    SelectableText(card['review'].toString()),
                ] else
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: locked
                            ? null
                            : () => _action('edit', {
                                'id': id,
                                'brief': editor.text,
                              }),
                        child: const Text('保存修改'),
                      ),
                      FilledButton.icon(
                        onPressed: locked
                            ? null
                            : () => _action('draw', {
                                'id': id,
                                'brief': editor.text,
                              }),
                        icon: const Icon(Icons.brush_outlined, size: 17),
                        label: const Text('画这张'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
