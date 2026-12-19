part of 'manual_draw_view.dart';

extension _ManualResults on _ManualDrawViewState {
  Widget sheet(IdeaRow card, int i, {bool paired = false}) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final dock = widget.embedded;
    final id = card['id'] as String;
    final tokens = ideaRows(card['tokens']);
    final cast = ideaRows(card['characters']);
    final extras = supplements(card);
    final avoided = List<String>.from(card['avoidGroups'] ?? []);
    const names = {'bubble': '漫画气泡', 'sceneMeme': '整场景梗'};
    final groups = <String>{
      if (dock) ...names.keys,
      ...tokens
          .where((t) => t['locked'] != true)
          .map((t) => t['drawGroup'])
          .whereType<String>(),
    }..removeAll(avoided);
    if (dock) {
      groups.removeAll(
        tokens.where((t) => t['locked'] == true).map((t) => t['drawGroup']),
      );
    }
    final canSpread =
        cards.length > 1 && tokens.any((t) => t['locked'] == true);
    final castLocked = card['castLocked'] == true;
    final people = cast.map((c) => c['displayName']).join('、');
    final origins = cast
        .map((c) => [c['displayName'], ?c['sourceLabel']].join(' · '))
        .join('\n');
    final linkStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
      minimumSize: const Size(0, 30),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      textStyle: theme.textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
    );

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
              padding: const EdgeInsets.only(top: 2, right: 12),
              child: Column(
                children: [
                  Text(
                    title,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (!dock)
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
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final t in items)
                    _DrawnMaterial(
                      compact: dock,
                      row: t,
                      accent: accent,
                      extra: extra,
                      onTap: busy
                          ? null
                          : extra
                          ? () => run(
                              () => apply('supplements', {
                                'id': id,
                                'items': extras
                                    .where((e) => e['id'] != t['id'])
                                    .toList(),
                              }),
                            )
                          : () => changeLock(id, t['id']),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final toolStyle = IconButton.styleFrom(
      fixedSize: const Size.square(28),
      minimumSize: Size.zero,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    Widget cardAction(
      String label,
      String hint,
      IconData icon,
      Future<void> Function() action,
    ) {
      final onPressed = busy ? null : () => run(action);
      if (!dock) {
        return TextButton.icon(
          style: linkStyle,
          onPressed: onPressed,
          icon: Icon(icon, size: 16),
          label: Text(label),
        );
      }
      return IconButton(
        tooltip: hint,
        style: toolStyle.copyWith(
          backgroundColor: WidgetStatePropertyAll(
            cs.primary.withValues(alpha: .09),
          ),
          foregroundColor: WidgetStatePropertyAll(cs.primary),
        ),
        icon: Icon(icon, size: 15),
        onPressed: onPressed,
      );
    }

    final heading = Text(
      '第 ${i + 1} 张',
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    );
    final badge = cast.isNotEmpty
        ? Tooltip(
            message: '$origins\n${castLocked ? "解锁" : "锁定"}这张卡的角色',
            child: Material(
              color: castLocked
                  ? cs.secondaryContainer
                  : cs.primary.withValues(alpha: .08),
              shape: StadiumBorder(
                side: BorderSide(
                  color: cs.primary.withValues(alpha: castLocked ? .65 : .32),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: busy ? null : () => changeLock(id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!dock || castLocked) ...[
                        Icon(
                          castLocked
                              ? Icons.lock_outline
                              : Icons.people_outline,
                          size: 14,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          people,
                          maxLines: dock ? 1 : null,
                          overflow: dock ? TextOverflow.ellipsis : null,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        : Text(
            dock ? '自由角色' : "${card['count']} 人 · 未指定角色",
            maxLines: dock ? 1 : null,
            overflow: dock ? TextOverflow.ellipsis : null,
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          );
    final tools = Wrap(
      spacing: dock ? 4 : 0,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        cardAction('选入', '选入素材到此张卡', Icons.add, () => pin(card)),
        cardAction(
          '联想',
          '按当前素材做联想',
          Icons.hub_outlined,
          () => associations(card),
        ),
        if (groups.isNotEmpty || avoided.isNotEmpty || canSpread)
          PopupMenuButton<String>(
            tooltip: '卡片操作',
            iconSize: 17,
            padding: EdgeInsets.zero,
            style: toolStyle,
            enabled: !busy,
            itemBuilder: (_) => [
              if (canSpread)
                const PopupMenuItem(value: 'spread', child: Text('锁定素材同步到本批')),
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
                await apply('reroll', {'id': id, 'avoid': v.substring(6)});
              } else {
                await apply('restore-group', {
                  'id': id,
                  'group': v.substring(6),
                });
              }
            }),
          ),
      ],
    );

    final content = tokens.where((t) => t['group'] == 'theme').toList();
    final visual = tokens.where((t) => t['group'] == 'visual').toList();
    return Container(
      key: ValueKey(id),
      margin: const EdgeInsets.only(bottom: 12),
      padding: dock
          ? const EdgeInsets.all(11)
          : const EdgeInsets.fromLTRB(14, 8, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: cs.surfaceContainerLowest,
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (dock)
            Row(
              children: [
                heading,
                const SizedBox(width: 6),
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: badge),
                ),
                const SizedBox(width: 4),
                tools,
              ],
            )
          else
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [heading, badge],
                ),
                tools,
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
          if (ruleCaption(card['direction']) case final cue?
              when cue != ruleCaption(cfg['direction']))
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
          if (paired) const Spacer(),
          const Divider(height: 16),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              Tooltip(
                message: '重抽未锁定的素材和角色',
                child: dock
                    ? OutlinedButton.icon(
                        style: linkStyle.copyWith(
                          side: WidgetStatePropertyAll(
                            BorderSide(color: cs.outlineVariant),
                          ),
                        ),
                        onPressed: busy
                            ? null
                            : () => run(() => apply('reroll', {'id': id})),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('重抽'),
                      )
                    : TextButton.icon(
                        style: linkStyle,
                        onPressed: busy
                            ? null
                            : () => run(() => apply('reroll', {'id': id})),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('重抽'),
                      ),
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: dock ? 5 : 3,
                runSpacing: 4,
                children: [
                  cardAction(
                    '编辑',
                    '编辑委托',
                    Icons.edit_outlined,
                    () => export('preview', card),
                  ),
                  cardAction(
                    '复制',
                    '复制委托',
                    Icons.copy_outlined,
                    () => export('copy', card),
                  ),
                  if (widget.sendBrief != null)
                    if (dock)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          visualDensity: VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          textStyle: theme.textTheme.labelMedium,
                        ),
                        icon: const Icon(Icons.send_outlined, size: 15),
                        onPressed: busy
                            ? null
                            : () => run(() => export('assistant', card)),
                        label: const Text('发给助手'),
                      )
                    else
                      FilledButton.tonal(
                        style: linkStyle.copyWith(
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 13, vertical: 5),
                          ),
                        ),
                        onPressed: busy
                            ? null
                            : () => run(() => export('assistant', card)),
                        child: const Text('发给助手'),
                      ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DrawnMaterial extends StatelessWidget {
  const _DrawnMaterial({
    required this.compact,
    required this.row,
    required this.accent,
    required this.extra,
    required this.onTap,
  });

  final IdeaRow row;
  final Color accent;
  final bool extra, compact;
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
        if (category.isNotEmpty) category,
        row['label'],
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
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: tint.withValues(alpha: locked ? .64 : .24)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: extra ? null : onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(8, 3, extra ? 2 : 8, 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        if (!compact &&
                            (category.isNotEmpty || requiredBy.isNotEmpty))
                          TextSpan(
                            text:
                                '${[if (category.isNotEmpty) category, if (requiredBy.isNotEmpty) requiredBy.contains(category) ? '必抽' : '组内必抽'].join(' · ')}  ',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: requiredBy.isEmpty
                                  ? cs.onSurfaceVariant
                                  : tint,
                            ),
                          ),
                        TextSpan(text: label),
                      ],
                    ),
                    style:
                        (compact
                                ? theme.textTheme.bodySmall
                                : theme.textTheme.bodyMedium)
                            ?.copyWith(fontWeight: FontWeight.w500),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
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
                    style: compact
                        ? IconButton.styleFrom(
                            minimumSize: Size.zero,
                            fixedSize: const Size.square(22),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                          )
                        : null,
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
