part of 'manual_draw_view.dart';

extension _ManualResults on _ManualDrawViewState {
  Widget sheet(IdeaRow card, int i, {bool paired = false}) {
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
        .toSet()
        .difference(avoided.toSet());
    final canSpread =
        cards.length > 1 && tokens.any((t) => t['locked'] == true);
    const names = {'bubble': '漫画气泡', 'sceneMeme': '整场景梗'};
    final castLocked = card['castLocked'] == true;
    final people = cast.map((c) => c['displayName']).join('、');

    Widget section(
      String title,
      List<IdeaRow> items,
      Color accent, {
      bool extra = false,
    }) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 5, right: 12),
              child: Column(
                children: [
                  Text(
                    title,
                    style: theme.textTheme.labelLarge?.copyWith(color: accent),
                  ),
                  Text(
                    '${items.length} 项',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  for (final t in items)
                    _DrawnMaterial(
                      row: t,
                      accent: accent,
                      extra: extra,
                      onTap: busy
                          ? null
                          : () => run(
                              () => extra
                                  ? apply('supplements', {
                                      'id': id,
                                      'items': extras
                                          .where((e) => e['id'] != t['id'])
                                          .toList(),
                                    })
                                  : apply('lock', {'id': id, 'token': t['id']}),
                            ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final content = tokens.where((t) => t['group'] == 'theme').toList();
    final visual = tokens.where((t) => t['group'] == 'visual').toList();
    return Container(
      key: ValueKey(id),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 8, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: cs.surfaceContainerLowest,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '第 ${i + 1} 张',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (cast.isNotEmpty)
                    FilterChip(
                      selected: castLocked,
                      showCheckmark: false,
                      avatar: Icon(
                        castLocked ? Icons.lock_outline : Icons.people_outline,
                        size: 16,
                      ),
                      label: Text(people),
                      tooltip: '$people\n${castLocked ? "解锁" : "锁定"}这张卡的角色',
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: busy
                          ? null
                          : (_) => run(() => apply('cast-lock', {'id': id})),
                    )
                  else
                    Text(
                      "${card['count']} 人 · 未指定角色",
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: busy ? null : () => run(() => pin(card)),
                    icon: const Icon(Icons.add, size: 16),
                    label: Text(paired ? '选入' : '选入素材'),
                  ),
                  TextButton.icon(
                    onPressed: busy
                        ? null
                        : () => run(() => associations(card)),
                    icon: const Icon(Icons.hub_outlined, size: 16),
                    label: Text(paired ? '联想' : '素材联想'),
                  ),
                  if (groups.isNotEmpty || avoided.isNotEmpty || canSpread)
                    PopupMenuButton<String>(
                      tooltip: '卡片操作',
                      enabled: !busy,
                      itemBuilder: (_) => [
                        if (canSpread)
                          const PopupMenuItem(
                            value: 'spread',
                            child: Text('锁定素材同步到本批'),
                          ),
                        for (final g in groups)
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
                        } else {
                          await apply('restore-group', {
                            'id': id,
                            'group': v.substring(6),
                          });
                        }
                      }),
                    ),
                ],
              ),
            ],
          ),
          if (content.isNotEmpty) section('内容', content, cs.tertiary),
          if (visual.isNotEmpty) section('画面', visual, cs.primary),
          if (extras.isNotEmpty)
            section('联想', extras, cs.secondary, extra: true),
          if (tokens.isEmpty)
            Text('本张没有抽取素材', style: theme.textTheme.bodySmall),
          if (avoided.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '本张暂避 ${avoided.map((g) => names[g] ?? g).join('、')}，可在卡片菜单恢复',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (card['direction'] case final String cue
              when cue.isNotEmpty && cue != cfg['direction'])
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                cue,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          if (card['customBrief'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '重抽或换素材会覆盖你改过的委托。',
                style: theme.textTheme.bodySmall?.copyWith(color: cs.primary),
              ),
            ),
          const Divider(height: 16),
          LayoutBuilder(
            builder: (context, bounds) {
              final compact =
                  bounds.maxWidth <
                  MediaQuery.textScalerOf(context).scale(14) * 34;
              const buttonStyle = ButtonStyle(
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 12),
                ),
              );
              final actions = [
                TextButton(
                  onPressed: busy
                      ? null
                      : () => run(() => export('preview', card)),
                  child: const Text('编辑委托'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => run(() => export('copy', card)),
                  child: const Text('复制委托'),
                ),
                if (widget.sendBrief != null)
                  FilledButton.tonalIcon(
                    style: buttonStyle,
                    onPressed: busy
                        ? null
                        : () => run(() => export('assistant', card)),
                    icon: const Icon(Icons.send_outlined, size: 16),
                    label: Text(paired ? '发给助手' : '发送给助手'),
                  ),
              ];
              return Wrap(
                alignment: compact
                    ? WrapAlignment.start
                    : WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    style: buttonStyle,
                    onPressed: busy
                        ? null
                        : () => run(() => apply('reroll', {'id': id})),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('重抽未锁定'),
                  ),
                  if (compact)
                    ...actions
                  else
                    Wrap(
                      spacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: actions,
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DrawnMaterial extends StatelessWidget {
  const _DrawnMaterial({
    required this.row,
    required this.accent,
    required this.extra,
    required this.onTap,
  });

  final IdeaRow row;
  final Color accent;
  final bool extra;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final locked = row['locked'] == true;
    final requiredBy = (row['requiredBy'] as List? ?? []).cast<String>();
    final category = row['categoryName'] as String? ?? '';
    final tag = row['names']?['en'] ?? row['tag'];
    final label = workshopLabel(row['label']);
    final action = locked ? '解锁' : '锁定，重抽时保留';
    final tint = locked ? cs.primary : accent;
    return Tooltip(
      message: [
        if (label != row['label']) row['label'],
        if (tag != null && tag != '') tag,
        if (requiredBy.isNotEmpty) '必抽分类 · ${requiredBy.join('、')}',
        if (extra) '点击右侧 × 移除联想' else '点击$action',
      ].join('\n'),
      child: Material(
        color: Color.alphaBlend(
          tint.withValues(alpha: locked ? .12 : .055),
          cs.surface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: tint.withValues(alpha: locked ? .64 : .16)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: extra ? null : onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(10, 5, extra ? 2 : 10, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (category.isNotEmpty || requiredBy.isNotEmpty)
                        Text(
                          [
                            if (category.isNotEmpty) category,
                            if (requiredBy.isNotEmpty)
                              requiredBy.contains(category) ? '必抽' : '组内必抽',
                          ].join(' · '),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: requiredBy.isEmpty
                                ? cs.onSurfaceVariant
                                : tint,
                          ),
                        ),
                      Text(
                        label,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                if (locked) ...[
                  const SizedBox(width: 7),
                  Icon(
                    Icons.lock_outline,
                    color: cs.primary,
                    size: 15,
                    semanticLabel: '已锁定',
                  ),
                ],
                if (extra)
                  IconButton(
                    tooltip: '移除$label',
                    onPressed: onTap,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 15),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
