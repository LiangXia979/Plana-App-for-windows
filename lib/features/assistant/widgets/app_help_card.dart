import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/extended_access.dart';
import '../../../l10n/l10n.dart';
import '../../desktop/desktop_profile_page.dart';
import '../../desktop/settings_catalog.dart';
import '../../profile/manual/user_manual_entry.dart';
import '../../tools/metadata_tool_link.dart';
import '../assistant_models.dart';
import '../assistant_state.dart';

/// Local answers are selectable plain text. A saved quote cannot be a
/// command, Markdown action, drawing prompt or proxy for a settings write.
class AppHelpCard extends ConsumerStatefulWidget {
  const AppHelpCard({super.key, required this.msg, required this.fontSize});
  final AssistantMsg msg;
  final double fontSize;
  @override
  ConsumerState<AppHelpCard> createState() => _AppHelpCardState();
}

class _AppHelpCardState extends ConsumerState<AppHelpCard> {
  bool _busy = false;
  Future<void> _resolve({bool cancel = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(assistantProvider.notifier)
          .resolvePreference(widget.msg.id, cancel: cancel);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final help = widget.msg.appHelp!;
    final scheme = Theme.of(context).colorScheme;
    final rows = settingsCatalog(
      context.l10n,
      retry: true,
      jpg: true,
      external: false,
      blocklist: true,
    );
    final destination = rows.where((r) => r.id == help.setting).firstOrNull;
    final area = help.area;
    final choosing =
        help.choices.isNotEmpty &&
        ref.watch(
          assistantProvider.select(
            (s) =>
                s.msgs.lastOrNull?.id == widget.msg.id &&
                !s.running &&
                s.queue.isEmpty,
          ),
        );
    final offer = help.change;
    final articles = help.articles.where(
      (a) => a.id != 'extended-access' || ref.watch(extendedAccessProvider),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.laptop_windows_outlined,
              color: scheme.primary,
              size: 15,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                help.partial
                    ? 'Plana · 手册部分核实'
                    : help.organized
                    ? 'Plana · AI 整理 · 使用手册'
                    : help.matched
                    ? 'Plana · AI 匹配 · 本机核实'
                    : help.aiAttempted
                    ? 'Plana · AI 查询 · 未确认'
                    : 'Plana · 本机助手',
                style: Theme.of(
                  context,
                ).textTheme.labelMedium?.copyWith(color: scheme.primary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SelectableText(
          widget.msg.text,
          style: TextStyle(fontSize: widget.fontSize, height: 1.5),
        ),
        if (help.expired) const Text('历史记录，操作已过期。请重新查询。'),
        if (help.feature?.target case final target?) ...[
          _FeatureCard(
            key: ValueKey('help-open-${target.name}'),
            title: target == ToolboxTarget.single
                ? '图片元数据'
                : target.location.split(' → ').last,
            path: target.location.replaceAll(' → ', ' / '),
            icon: switch (target) {
              ToolboxTarget.compare => Icons.compare_rounded,
              ToolboxTarget.weights => Icons.swap_horiz_rounded,
              ToolboxTarget.batch => Icons.photo_library_outlined,
              ToolboxTarget.templates => Icons.dashboard_customize_outlined,
              ToolboxTarget.single => Icons.image_search_outlined,
            },
            onTap: () =>
                ref.read(exportTemplateRequestProvider.notifier).open(target),
          ),
          if (target == ToolboxTarget.compare &&
              !widget.msg.text.contains('从图库选图'))
            Text(
              '从本地或图库选择两张带生成信息的原图，分别放入 A 和 B。',
              style: TextStyle(fontSize: widget.fontSize, height: 1.5),
            ),
        ],
        for (final article in articles)
          UserManualEntry(
            key: ValueKey(article.id),
            article: article,
            initialHeading: help.featureId?.startsWith('${article.id}#') == true
                ? help.topicHeading ?? help.featureId!.split('#').last
                : null,
            linkBuilder: help.topicLabel != null && help.feature?.target == null
                ? (open) => _FeatureCard(
                    icon: Icons.menu_book_outlined,
                    title: help.topicLabel ?? article.title,
                    path: '使用手册 / ${article.title}',
                    onTap: open,
                  )
                : null,
          ),
        if (help.choices.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, c) in help.choices.indexed)
                  OutlinedButton(
                    key: ValueKey('help-choice-${c.key}'),
                    onPressed: !choosing
                        ? null
                        : () {
                            final assistant = ref.read(
                              assistantProvider.notifier,
                            );
                            if (assistant.canChangeConversation &&
                                ref
                                        .read(assistantProvider)
                                        .msgs
                                        .lastOrNull
                                        ?.id ==
                                    widget.msg.id) {
                              assistant.submit('第${i + 1}个');
                            }
                          },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      textStyle: Theme.of(context).textTheme.labelLarge,
                    ),
                    child: Text(
                      '${i + 1}  ${c.label(rows)}',
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        if (destination != null || area != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                if (offer != null) ...[
                  FilledButton.tonal(
                    onPressed: _busy ? null : () => _resolve(),
                    child: Text(offer.applied ? '撤销' : '应用修改'),
                  ),
                  if (!offer.applied)
                    TextButton(
                      onPressed: _busy ? null : () => _resolve(cancel: true),
                      child: const Text('取消'),
                    ),
                ],
                TextButton.icon(
                  onPressed: () => destination != null
                      ? revealDesktopSetting(ref, destination)
                      : revealDesktopSettingsPage(ref, area!),
                  icon: const Icon(Icons.tune, size: 15),
                  label: const Text('前往设置'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    super.key,
    required this.title,
    required this.path,
    required this.icon,
    required this.onTap,
  });
  final String title, path;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Icon(icon, color: colors.primary, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        path,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.north_east_rounded,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
