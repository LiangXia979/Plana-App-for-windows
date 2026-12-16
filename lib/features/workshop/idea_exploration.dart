import 'package:flutter/material.dart';

import 'draw_setting_controls.dart';
import 'idea_workspace.dart';

const _directions = [
  ('reframe', Icons.crop_rotate, '保留构思，换个画法', '沿用人物动作和情境，改变机位、取景或空间关系。'),
  ('mood', Icons.tonality_outlined, '保留画面感觉', '延续光色、氛围或表现方式，换一个情境。'),
  ('keep', Icons.push_pin_outlined, '保留指定素材', '选一项或多项，让它们成为新画面的起点。'),
  ('bold', Icons.auto_awesome_outlined, '再大胆一点', '保留主题或情感，重新设计动作、场景或画面关系。'),
  ('fresh', Icons.casino_outlined, '保留角色重抽', '沿用原来的角色，重新抽素材和构思。'),
  ('recast', Icons.shuffle, '换人重抽', '从 OC 库重新选角，优先避开这批牌的其他人。'),
];

Future<IdeaRow?> chooseExploration(
  BuildContext context,
  IdeaRow card, {
  bool redraw = false,
}) {
  final hasCast = (card['cast'] as List? ?? []).isNotEmpty;
  final canSwap = hasCast && card['origin']?['randomGirls'] != null;
  var mode = redraw ? (canSwap ? 'recast' : 'fresh') : _directions.first.$1;
  final keep = <String>{};
  final materials = ideaRows(card['materials']).where((m) => m['id'] != null);
  final note = card['origin']?['note'] as String?;
  final directions = _directions.where(
    (d) =>
        (d.$1 != 'keep' || materials.isNotEmpty) &&
        (d.$1 != 'recast' || canSwap),
  );
  return showDialog<IdeaRow>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final theme = Theme.of(context), cs = theme.colorScheme;
        final caption = theme.textTheme.bodySmall?.copyWith(
          color: cs.onSurfaceVariant,
        );
        final versionTip = card['previousId'] == null
            ? '可以在新旧两版之间切换。'
            : '只保留最近两版，继续将替换较早的版本。';
        Widget materialChip(IdeaRow material) {
          final id = material['id'] as String;
          final selected = keep.contains(id);
          return Semantics(
            selected: selected,
            button: true,
            child: OutlinedButton(
              key: ValueKey('keep-$id'),
              style: OutlinedButton.styleFrom(
                foregroundColor: selected ? cs.primary : cs.onSurface,
                backgroundColor: selected
                    ? Color.alphaBlend(
                        cs.primary.withValues(alpha: .16),
                        settingSurface(theme),
                      )
                    : settingSurface(theme),
                side: BorderSide(
                  color: selected ? cs.primary : cs.outlineVariant,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.standard,
              ),
              onPressed: () => update(() {
                if (!keep.remove(id)) keep.add(id);
              }),
              child: Text(material['label']),
            ),
          );
        }

        return AlertDialog(
          scrollable: true,
          backgroundColor: settingsBackground(theme),
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 18,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          titlePadding: const EdgeInsets.fromLTRB(22, 18, 14, 0),
          title: Row(
            children: [
              Expanded(child: Text('再构思 · ${card['title']}')),
              IconButton(
                tooltip: '关闭',
                icon: const Icon(Icons.close, size: 19),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          contentPadding: const EdgeInsets.fromLTRB(22, 6, 22, 8),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '只改这张牌，保留预设、素材范围和你的要求。会调用抽牌模型，不会出图。$versionTip',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                if (note != null && note.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SettingHint('保留你的要求　$note'),
                ],
                const SizedBox(height: 14),
                Text(
                  '选择再构思方式',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 7),
                RadioGroup<String>(
                  groupValue: mode,
                  onChanged: (value) => update(() => mode = value!),
                  child: SettingCard(
                    children: [
                      for (final (id, icon, title, detail) in directions)
                        Ink(
                          color: mode == id
                              ? cs.primary.withValues(alpha: .065)
                              : Colors.transparent,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              RadioListTile<String>(
                                visualDensity: VisualDensity.compact,
                                value: id,
                                selected: mode == id,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 3,
                                ),
                                controlAffinity:
                                    ListTileControlAffinity.trailing,
                                secondary: Icon(
                                  icon,
                                  size: 19,
                                  color: mode == id
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                                title: Text(
                                  id == 'fresh' && !hasCast ? '重新抽牌' : title,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: mode == id
                                        ? cs.primary
                                        : cs.onSurface,
                                  ),
                                ),
                                subtitle: Text(
                                  id == 'fresh' && !hasCast
                                      ? '按原条件重新抽素材和构思。'
                                      : detail,
                                  style: caption,
                                ),
                              ),
                              if (id == 'keep' && mode == id)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    53,
                                    4,
                                    14,
                                    13,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Wrap(
                                        alignment: WrapAlignment.spaceBetween,
                                        spacing: 8,
                                        children: [
                                          Text('点选要锁定的素材（可多选）', style: caption),
                                          Text(
                                            keep.isEmpty
                                                ? '请至少选 1 项'
                                                : '已选 ${keep.length} 项',
                                            style: caption?.copyWith(
                                              color: keep.isEmpty
                                                  ? cs.error
                                                  : cs.primary,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 7),
                                      Wrap(
                                        spacing: 7,
                                        runSpacing: 7,
                                        children: materials
                                            .map(materialChip)
                                            .toList(),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: mode == 'keep' && keep.isEmpty
                  ? null
                  : () => Navigator.pop(context, <String, dynamic>{
                      'mode': mode,
                      if (mode == 'keep') 'keep': keep.toList(),
                    }),
              child: const Text('重新构思这张牌'),
            ),
          ],
        );
      },
    ),
  );
}
