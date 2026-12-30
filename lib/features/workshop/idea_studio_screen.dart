import 'dart:async';
import 'dart:io' show ProcessException;
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/store/ui_prefs.dart';
import '../../core/theme/theme_settings.dart';
import '../generate/canvas_state.dart';
import '../assistant/agent_model.dart';
import 'idea_workspace_provider.dart';
import 'idea_library_view.dart';
import 'manual_draw_view.dart';
import 'idea_options.dart';
import 'idea_exploration.dart';
import 'rule_summary.dart';
import 'idea_workspace.dart';
import 'package:file_picker/file_picker.dart';
import 'tarot_card.dart';
import 'star_draw_stage.dart';
import 'idea_draw_monitor.dart';
import 'constellation_desk.dart';
import 'workshop_drawing.dart';
import 'workshop_sidebar.dart';
import 'draw_setting_controls.dart';
import '../shell/shell_state.dart';

class IdeaStudioScreen extends StatelessWidget {
  const IdeaStudioScreen({
    super.key,
    this.active = true,
    this.embedded = false,
    this.workspace,
    this.sendBrief,
  });
  final bool active, embedded;
  final Future<void> Function(String)? sendBrief;
  final IdeaWorkspace? workspace;
  @override
  Widget build(BuildContext context) {
    // Keep list rows, fields and popup routes on the same desktop body style.
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final body = text.bodyMedium!.copyWith(letterSpacing: 0);
    final caption = text.bodySmall!.copyWith(letterSpacing: 0);
    final heading = body.copyWith(fontWeight: FontWeight.w600);
    return Theme(
      data: theme.copyWith(
        textTheme: text.copyWith(
          titleLarge: text.titleLarge?.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
          titleMedium: body,
          titleSmall: heading,
          bodyLarge: body,
          bodyMedium: body,
          bodySmall: caption,
          labelLarge: embedded
              ? text.labelLarge
              : text.labelLarge?.copyWith(letterSpacing: 0),
          labelMedium: text.labelMedium?.copyWith(letterSpacing: 0),
        ),
        listTileTheme: theme.listTileTheme.copyWith(
          titleTextStyle: body,
          subtitleTextStyle: caption.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        dialogTheme: theme.dialogTheme.copyWith(
          titleTextStyle: heading.copyWith(fontSize: 18),
          contentTextStyle: body,
        ),
      ),
      child: _WorkshopPage(
        active: active,
        embedded: embedded,
        workspace: workspace,
        sendBrief: sendBrief,
      ),
    );
  }
}

class _WorkshopPage extends ConsumerStatefulWidget {
  const _WorkshopPage({
    required this.active,
    required this.embedded,
    required this.workspace,
    required this.sendBrief,
  });
  final bool active, embedded;
  final Future<void> Function(String)? sendBrief;
  final IdeaWorkspace? workspace;
  @override
  ConsumerState<_WorkshopPage> createState() => _IdeaStudioScreenState();
}

class _IdeaStudioScreenState extends ConsumerState<_WorkshopPage> {
  late final IdeaWorkspace api =
      widget.workspace ?? ref.read(ideaWorkspaceProvider);
  IdeaRow? catalog;
  IdeaRow state = {'phase': 'idle', 'cards': []};
  IdeaRow options = {
    'planner': '',
    'writer': '',
    'preset': '',
    'scope': '',
    'tokenBudget': defaultStarTokenBudget,
    'roleSources': {'follow': true},
    'plannerStream': false,
    'cast': <String>[],
    'noCast': false,
    'note': '',
  };
  Timer? timer;
  int _fullTab = 4, _drawTab = 4;
  int get tab => widget.embedded ? _drawTab : _fullTab;
  int manualRequest = 0;
  final visited = {4};
  void _visit(int value) {
    if (tab == 0) unawaited(_flushBriefs());
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _fullTab = value;
      if (value == 0 || value == 4) _drawTab = value;
      visited.add(value);
    });
  }

  Future<void> _explore(IdeaRow card, {bool redraw = false}) async {
    final choice = await chooseExploration(context, card, redraw: redraw);
    if (choice == null || !mounted) return;
    final id = card['id'] as String;
    await _action('explore', {
      'id': id,
      'brief': drafts[id]?.text ?? card['brief'],
      ...choice,
    });
  }

  String? manualRule;
  String error = '', selected = '';
  bool pending = false;

  final drafts = <String, TextEditingController>{};
  final _coverKeys = List.generate(3, (_) => GlobalKey());
  final images = <String, Future<Uint8List>>{};
  bool get _planning => state['phase'] == 'planning';
  bool get busy => _planning || state['phase'] == 'drawing';
  IconData get _planIcon => _planning ? Icons.stop : Icons.auto_awesome;
  String get _planLabel {
    if (_planning) return '停止抽牌';
    return cards.isEmpty ? '开始抽牌' : '重新抽牌';
  }

  VoidCallback? get _planAction {
    if (pending) return null;
    if (_planning) return () => _action('stop-plan', {});
    return busy ? null : () => _action('plan', options);
  }

  List<IdeaRow> get cards => ideaRows(state['cards']);
  void _select(String id) {
    unawaited(_flushBriefs());
    setState(() => selected = selected == id ? '' : id);
  }

  // A slow disk write must not lock the editor or replace a newer draft.
  // Keep at most one pending value per card and drain it before any deck change.
  final _dirtyBriefs = <String, String>{};
  Timer? _editTimer;
  Future<bool>? _saving;
  String _saveError = '';

  void _scheduleBrief(String id, String value) {
    _editTimer?.cancel();
    final text = value.trim();
    final wasDirty = _dirtyBriefs.containsKey(id);
    if (text.isEmpty) {
      // The worker requires a nonempty brief. Keep the last good saved copy.
      _dirtyBriefs.remove(id);
      if (_dirtyBriefs.isEmpty && _saveError.isNotEmpty) {
        setState(() => _saveError = '');
      }
    } else {
      _dirtyBriefs[id] = text;
    }
    if (widget.embedded && wasDirty != _dirtyBriefs.containsKey(id)) {
      setState(() {});
    }
    if (_dirtyBriefs.isEmpty) return;
    _editTimer = Timer(const Duration(milliseconds: 550), _flushBriefs);
  }

  Future<bool> _flushBriefs() {
    _editTimer?.cancel();
    if (_saving != null) return _saving!;
    if (_dirtyBriefs.isEmpty) return Future.value(true);
    return _saving = _saveBriefs().whenComplete(() => _saving = null);
  }

  Future<bool> _saveBriefs() async {
    try {
      while (_dirtyBriefs.isNotEmpty) {
        final entry = _dirtyBriefs.entries.first;
        await api.request(
          'constellation/edit',
          body: {'id': entry.key, 'brief': entry.value},
        );
        if (_dirtyBriefs[entry.key] == entry.value) {
          _dirtyBriefs.remove(entry.key);
        }
      }
      if (mounted && (widget.embedded || _saveError.isNotEmpty)) {
        setState(() => _saveError = '');
      }
      return true;
    } catch (e) {
      if (_dirtyBriefs.isEmpty) return true;
      if (mounted) setState(() => _saveError = '创作要求未能自动保存，草稿已保留。$e');
      return false;
    }
  }

  Future<Uint8List> _image(IdeaRow card) => images.putIfAbsent(
    "${card['id']}-${card['imageRevision'] ?? ''}",
    () => api.image(card['id']),
  );

  void _goToCanvas(IdeaRow card) {
    final id = card['canvasId'] as String?;
    if (id != null && ref.read(canvasWorkspaceProvider).find(id) != null) {
      ref.read(canvasWorkspaceProvider.notifier).select(id);
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('原画布已关闭。可以用「写词填入画布」重新创建。')));
      return;
    }
    ref.read(shellIndexProvider.notifier).select(kTabCreate);
  }

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void didUpdateWidget(_WorkshopPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) unawaited(_flushBriefs());
  }

  @override
  void dispose() {
    timer?.cancel();
    unawaited(_flushBriefs());
    for (final c in drafts.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _catalog({bool builtin = false}) async {
    final data =
        await api.request(builtin ? 'ideas/builtin' : 'ideas/catalog')
            as IdeaRow?;
    if (mounted) setState(() => catalog = data);
  }

  void _adopt(IdeaRow next) {
    if (!mounted) return;
    setState(() {
      final before = cards.indexWhere((c) => c['id'] == selected);
      final replacing =
          state['phase'] == 'planning' && state['active'] == selected;
      state = next;
      error = '';
      final live = cards.map((c) => c['id']).toSet();
      if (!live.contains(selected)) {
        final other = cards
            .where((c) => c['previousId'] == selected)
            .firstOrNull;
        selected =
            other?['id'] ??
            (replacing && before >= 0 && before < cards.length
                ? cards[before]['id']
                : '');
      }
      for (final id
          in drafts.keys.where((key) => !live.contains(key)).toList()) {
        final old = drafts.remove(id)!;
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
      final keep = {
        for (final c in cards) "${c['id']}-${c['imageRevision'] ?? ''}",
      };
      images.removeWhere((key, _) => !keep.contains(key));
    });
    timer?.cancel();
    if (busy) {
      // Observe the worker's intermediate receipts without making model calls.
      final drawingHand = _planning && state['active'] == null;
      timer = Timer(
        drawingHand
            ? const Duration(milliseconds: 600)
            : const Duration(seconds: 2),
        _refresh,
      );
    }
  }

  Future<void> _refresh() async {
    // A poll sent before Stop must not lock the desk again or replace a redraw.
    final previous = state;
    try {
      final next = await api.request('constellation/state') as IdeaRow;
      if (identical(previous, state)) _adopt(next);
    } catch (e) {
      if (mounted && identical(previous, state)) setState(() => error = '$e');
    }
  }

  Future<void> _connect({bool builtin = false}) async {
    setState(() {
      pending = true;
      error = '';
    });
    try {
      await api.connect();
      await _catalog(builtin: builtin);
      if (catalog == null) return;
      await _refresh();
      if (mounted && state['options'] != null) {
        setState(() => options = state['options'] as IdeaRow);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error =
              e is ProcessException &&
                  const {2, 3, 126, 193}.contains(e.errorCode)
              ? '无法启动灵感工坊。请完整解压便携包或重新运行安装程序，恢复内置的 Python 运行环境。'
              : '$e',
        );
      }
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
      if (name == 'plan' || name == 'explore') {
        final planner = options['planner'] as String? ?? '';
        if (planner.isEmpty) await ref.read(assistantModelPrefProvider.future);
        if (!mounted) return;
        final issue = starPlannerIssue(
          planner.isEmpty
              ? ref.read(effectiveAssistantModelKeyProvider)
              : planner,
        );
        if (issue != null) {
          await _showOptions(plannerError: issue);
          return;
        }
      }
      if (name != 'stop-plan' && !await _flushBriefs()) return;
      if (name == 'plan' && await api.manualSave == false) {
        throw StateError('手动抽取的修改未能保存，请先核对设置。');
      }
      if (!mounted) return;
      final data =
          await api.request(
                'constellation/$name',
                body: {
                  ...body,
                  if (name == 'write' || name == 'draw')
                    'writer': options['writer'],
                },
              )
              as IdeaRow;
      _adopt(data);
      if (data['roleWarning'] case final String warning when mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(warning)));
      }
      if (name == 'plan' && mounted) setState(() => selected = '');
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
      await _showOptions();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> _showOptions({String? plannerError}) async {
    if (catalog == null) return;
    final roles = api.readLibraries == null
        ? ideaRows((await api.request('ideas/ocs'))['records'])
        : const <IdeaRow>[];
    if (!mounted) return;
    final result = await chooseIdeaOptions(
      context,
      {...options},
      ideaRows(catalog!['rulePresets']),
      roles,
      const [],
      ideaRows(catalog!['categories']),
      catalog!['ruleMaterials'] ?? const <String, dynamic>{},
      api,
      plannerError,
    );
    if (result != null && mounted) {
      final saved = await api.request('constellation/options', body: result);
      if (!mounted) return;
      setState(() => options = saved['options'] as IdeaRow);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chatMode = ref.watch(
      uiPrefsProvider.select((p) => p.workshopChatMode),
    );
    final newCanvas =
        !widget.embedded &&
        ref.watch(uiPrefsProvider.select((p) => p.workshopNewCanvas));
    ref.listen(workshopRunProvider, (before, after) {
      if (before != null && after == null && state['phase'] == 'drawing') {
        // Let the worker commit the final image before replacing its preview.
        timer?.cancel();
        timer = Timer(const Duration(milliseconds: 150), _refresh);
      }
    });
    final activeCard = cards.where((c) => c['id'] == selected).firstOrNull;
    final animate =
        ref.watch(
          themeSettingsProvider.select(
            (settings) => settings.workshopDrawAnimation,
          ),
        ) &&
        widget.active &&
        tab == 0 &&
        error.isEmpty &&
        !MediaQuery.disableAnimationsOf(context);
    final orbiting =
        animate && _planning && state['active'] == null && activeCard == null;
    final noNewCards = state['phase'] == 'empty';
    final showRunFirst =
        state['runEvents'] != null &&
        (state['phase'] == 'planning' ||
            state['phase'] == 'error' ||
            noNewCards);
    return Scaffold(
      backgroundColor: widget.embedded
          ? settingsBackground(Theme.of(context))
          : null,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final inset = widget.embedded
                ? 10.0
                : box.maxWidth < 660
                ? 14.0
                : 22.0;
            return Padding(
              padding: EdgeInsets.fromLTRB(inset, 12, inset, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.embedded)
                    WorkshopDockHeader(
                      stars: tab == 0,
                      onChanged: (stars) => _visit(stars ? 0 : 4),
                      openFull: () {
                        _visit(tab);
                        ref
                            .read(shellIndexProvider.notifier)
                            .select(kTabWorkshop);
                      },
                    )
                  else
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        if (Navigator.canPop(context)) const BackButton(),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final (i, label, icon) in [
                                (4, '手动抽取', Icons.casino_outlined),
                                (0, '星座牌', Icons.style_outlined),
                                (1, '素材库', Icons.grid_view),
                                (2, '规则与模板', Icons.tune),
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: Semantics(
                                    selected: tab == i,
                                    child: TextButton.icon(
                                      onPressed: () => _visit(i),
                                      icon: box.maxWidth < 510
                                          ? null
                                          : Icon(icon, size: 17),
                                      style: TextButton.styleFrom(
                                        backgroundColor: tab == i
                                            ? cs.secondaryContainer
                                            : Colors.transparent,
                                        foregroundColor: tab == i
                                            ? cs.onSecondaryContainer
                                            : cs.onSurfaceVariant,
                                        padding: EdgeInsets.symmetric(
                                          horizontal: box.maxWidth < 510
                                              ? 8
                                              : 15,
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
                        if (catalog != null &&
                            tab == 4 &&
                            widget.sendBrief != null)
                          SegmentedButton<WorkshopChatMode>(
                            key: const ValueKey('workshop-chat-mode'),
                            style: SegmentedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.symmetric(
                                horizontal: box.maxWidth < 550 ? 6 : 12,
                              ),
                            ),
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: WorkshopChatMode.current,
                                label: Text('沿用同一对话'),
                                tooltip: '将委托发到 AI 助手当前打开的对话，保留上下文',
                              ),
                              ButtonSegment(
                                value: WorkshopChatMode.newChat,
                                label: Text('自动创建新对话'),
                                tooltip: '每次发送委托时，自动为这张卡新建对话',
                              ),
                              ButtonSegment(
                                value: WorkshopChatMode.temporary,
                                label: Text('临时对话'),
                                tooltip: '连续发送到同一段临时聊天，不写入对话历史',
                              ),
                            ],
                            selected: {chatMode},
                            onSelectionChanged: (modes) => ref
                                .read(uiPrefsProvider.notifier)
                                .patch(
                                  (p) => p.copyWith(
                                    workshopChatMode: modes.single,
                                  ),
                                ),
                          ),
                        if (catalog != null && tab == 0)
                          SegmentedButton<bool>(
                            key: const ValueKey('workshop-canvas-mode'),
                            style: SegmentedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.symmetric(
                                horizontal: box.maxWidth < 550 ? 6 : 12,
                              ),
                            ),
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: false,
                                label: Text('沿用同一画布'),
                                tooltip: '按 AI 助手的导入方式写入当前画布',
                              ),
                              ButtonSegment(
                                value: true,
                                label: Text('新建画布'),
                                tooltip: '每次写词或出图时新建画布，沿用画风和预设',
                              ),
                            ],
                            selected: {newCanvas},
                            onSelectionChanged: pending || busy
                                ? null
                                : (v) => ref
                                      .read(uiPrefsProvider.notifier)
                                      .patch(
                                        (p) => p.copyWith(
                                          workshopNewCanvas: v.single,
                                        ),
                                      ),
                          ),
                        if (catalog != null && tab == 0)
                          Wrap(
                            spacing: 8,
                            runSpacing: 3,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _ruleBadge(),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.tune, size: 18),
                                label: const Text('抽牌设置'),
                                onPressed: pending || busy ? null : _options,
                              ),
                              FilledButton.icon(
                                icon: Icon(_planIcon, size: 17),
                                label: Text(_planLabel),
                                onPressed: _planAction,
                              ),
                            ],
                          ),
                      ],
                    ),
                  if (widget.embedded)
                    const SizedBox(height: 8)
                  else
                    const Divider(height: 18),
                  if (_saveError.isNotEmpty)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _saveError,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: cs.error),
                          ),
                        ),
                        TextButton(
                          onPressed: _flushBriefs,
                          child: const Text('重试保存'),
                        ),
                      ],
                    ),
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
                    if (!pending)
                      Expanded(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '从哪里开始？',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                '内置 48 个分类和 43 套抽取规则，无需角色库。也可以导入已有的素材和抽卡记录。',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  FilledButton(
                                    onPressed: () => _connect(builtin: true),
                                    child: const Text('使用内置素材库'),
                                  ),
                                  OutlinedButton.icon(
                                    icon: const Icon(Icons.folder_open),
                                    label: const Text('导入已有 Idea 库'),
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
                            ],
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                  ] else
                    Expanded(
                      key: const ValueKey('workshop-pages'),
                      child: IndexedStack(
                        sizing: StackFit.expand,
                        index: tab == 4 ? 3 : tab,
                        children: [
                          for (final i in [0, 1, 2, 4])
                            if (!visited.contains(i))
                              const SizedBox.shrink()
                            else
                              TickerMode(
                                enabled: i == tab && widget.active,
                                child: switch (i) {
                                  0 => Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (widget.embedded)
                                        WorkshopDockActions(
                                          label: '${_ruleName()} · 当前画布',
                                          onSettings: pending || busy
                                              ? null
                                              : _options,
                                          settingsLabel: '抽牌设置',
                                          actionLabel: _planLabel,
                                          icon: _planIcon,
                                          onAction: _planAction,
                                        ),
                                      if (busy && !orbiting) ...[
                                        const LinearProgressIndicator(
                                          minHeight: 2,
                                        ),
                                        Text(
                                          state['message'] ?? '',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                      if (!busy &&
                                          (noNewCards ||
                                              (state['phase'] == 'ready' &&
                                                  state['message'] != '已停止抽牌' &&
                                                  cards.length < 3 &&
                                                  cards.isNotEmpty)))
                                        Text(state['message'] ?? ''),
                                      Expanded(
                                        child: activeCard == null
                                            ? StarDrawStage(
                                                enabled: animate,
                                                embedded: widget.embedded,
                                                state: state,
                                                coverKeys: _coverKeys,
                                                monitor: _monitor(),
                                                child: _overview(showRunFirst),
                                              )
                                            : ConstellationDesk(
                                                embedded: widget.embedded,
                                                briefStatus:
                                                    !_dirtyBriefs.containsKey(
                                                      selected,
                                                    )
                                                    ? BriefStatus.saved
                                                    : _saveError.isEmpty
                                                    ? BriefStatus.saving
                                                    : BriefStatus.failed,
                                                cards: cards,
                                                selected: activeCard,
                                                locked: pending || busy,
                                                newCanvas: newCanvas,
                                                api: api,
                                                writer:
                                                    options['writer']
                                                        as String? ??
                                                    '',
                                                editor: drafts.putIfAbsent(
                                                  selected,
                                                  () => TextEditingController(
                                                    text: activeCard['brief'],
                                                  ),
                                                ),
                                                onSelect: _select,
                                                onReroll: (card) => _explore(
                                                  card,
                                                  redraw: true,
                                                ),
                                                onExplore: () =>
                                                    _explore(activeCard),
                                                action: _action,
                                                send: widget.sendBrief,
                                                image: _image,
                                                openCanvas: () =>
                                                    _goToCanvas(activeCard),
                                                monitor: _monitor(
                                                  showRunFirst
                                                      ? null
                                                      : activeCard,
                                                ),
                                                onBriefChanged: _scheduleBrief,
                                                onBriefBlur: _flushBriefs,
                                              ),
                                      ),
                                    ],
                                  ),
                                  4 => ManualDrawView(
                                    key: ValueKey(manualRequest),
                                    embedded: widget.embedded,
                                    initialRule: manualRule,
                                    sendBrief: widget.sendBrief,
                                    api: api,
                                    catalog: catalog!,
                                    onRevision: (value) {
                                      if (mounted && catalog != null) {
                                        setState(
                                          () => catalog = {
                                            ...catalog!,
                                            'revision': value,
                                          },
                                        );
                                      }
                                    },
                                    reload: _catalog,
                                  ),
                                  _ => IdeaLibraryView(
                                    tab: i,
                                    api: api,
                                    catalog: catalog!,
                                    reload: _catalog,
                                    onUseManual: (id) {
                                      manualRule = id;
                                      manualRequest++;
                                      _visit(4);
                                    },
                                    useRule: (v) {
                                      final rule = ideaRows(
                                        catalog!['rulePresets'],
                                      ).firstWhere((r) => r['id'] == v);
                                      options = {
                                        ...options,
                                        'preset': v,
                                        if (usesRestricted(rule['settings']))
                                          'scope': 'reviewed',
                                      };
                                      _visit(0);
                                    },
                                  ),
                                },
                              ),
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

  Widget _overview(bool showRunFirst) {
    final cs = Theme.of(context).colorScheme;
    final hand = cards;
    return LayoutBuilder(
      builder: (context, viewport) => ListView(
        children: [
          if (showRunFirst) _monitor(),
          if (hand.isEmpty && !busy)
            Padding(
              padding: EdgeInsets.symmetric(
                vertical: viewport.maxHeight < 450 ? 20 : 60,
              ),
              child: Column(
                children: [
                  const StarCoverFan(),
                  const SizedBox(height: 18),
                  Text(
                    '让 AI 帮你挑灵感',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.embedded
                        ? '对话模型会选出最多 3 张牌。点开一张牌查看素材和创作要求，点击绘制才会出图。'
                        : '对话模型会选出最多 3 张牌。点击封面查看详情，点牌名旁的按钮翻面看素材。点击绘制才会出图。',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: () => _visit(4),
                    icon: const Icon(Icons.casino_outlined, size: 18),
                    label: const Text('只抽本地素材'),
                  ),
                ],
              ),
            ),
          if (widget.embedded)
            for (final (index, card) in hand.indexed)
              StarOverviewTile(
                key: ValueKey('dock-${card['id']}'),
                coverKey: _coverKeys[index],
                card: card,
                draft: drafts[card['id']]?.text.trim(),
                index: index,
                onOpen: () => _select(card['id']),
                onReroll: pending || busy
                    ? null
                    : () => _explore(card, redraw: true),
              )
          else if (hand.isNotEmpty)
            _deck(hand, viewport),
          if (!widget.embedded &&
              !showRunFirst &&
              (hand.isNotEmpty || state['runEvents'] != null))
            _monitor(),
        ],
      ),
    );
  }

  Widget _deck(List<IdeaRow> hand, BoxConstraints viewport) {
    final gap = viewport.maxWidth < 600 ? 10.0 : 20.0;
    final margin = viewport.maxHeight < 460 ? 12.0 : 24.0;
    final room = (viewport.maxWidth - (hand.length - 1) * gap) / hand.length;
    final scroll = room < 128;
    // Allow for the caption and its gap before sizing the artwork.
    final heightLimit =
        (viewport.maxHeight - 2 * margin - TarotCard.captionExtent) *
        StarCoverArt.aspect;
    final width = math.min(
      scroll ? 178.0 : room,
      heightLimit.clamp(148.0, 236.0),
    );
    final deck = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, card) in hand.indexed) ...[
          if (i != 0) SizedBox(width: gap),
          SizedBox(
            key: _coverKeys[i],
            width: width,
            child: TarotCard(
              key: ValueKey(card['id']),
              cover: StarCover.resolve(card['coverId'], i),
              materials: starMaterials(card),
              title: card['title'],
              onTap: () => _select(card['id'] as String),
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(vertical: margin),
      child: scroll
          ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: deck)
          : Center(child: deck),
    );
  }

  Widget _ruleBadge() {
    final cs = Theme.of(context).colorScheme;
    final scope = switch (options['scope']) {
      'common' => '常用精选',
      'reviewed' => '全部已审核',
      _ => '精选和全部已审核',
    };
    final role = options['preset'] == designRuleId
        ? '新角色'
        : options['noCast'] == true
        ? '不使用 OC'
        : options['randomCast'] == true
        ? '随机 OC'
        : (options['cast'] as List? ?? []).isNotEmpty
        ? '指定 OC'
        : '按规则';
    return Container(
      constraints: const BoxConstraints(maxWidth: 280),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border.all(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$role · ${_ruleName()} · $scope',
        style: Theme.of(context).textTheme.bodySmall,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _monitor([IdeaRow? card]) {
    final audit = card?['audit'] as IdeaRow?;
    final logs = card == null ? state['runEvents'] : audit?['events'];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: IdeaDrawMonitor(
        events: logs == null ? null : ideaRows(logs),
        audit: audit,
        embedded: widget.embedded,
        materials: widget.embedded && card != null
            ? starMaterials(card)
            : const [],
        reason: widget.embedded && card != null ? card['reason'] : null,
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
}
