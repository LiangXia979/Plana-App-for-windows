import 'package:flutter/material.dart';
import '../inspiration/widgets/char_pick_sheet.dart';
import 'workshop_cast_library.dart';
import 'draw_setting_controls.dart';
import 'idea_workspace.dart';
import 'workshop_form.dart';

Future<List<String>?> pickWorkshopCast(
  BuildContext context,
  WorkshopCastLibrary library, {
  required List<String> selected,
  required int max,
  int min = 0,
}) async {
  final choices = await showCharPickSheet(
    context,
    max: max,
    cast: (selected: selected, library: library, min: min),
  );
  if (choices == null) return null;
  return [for (final pick in choices) library.roles[pick.entry.id]!.selection];
}

class IdeaCastControls extends StatelessWidget {
  const IdeaCastControls({
    super.key,
    required this.settings,
    required this.onChanged,
    this.workspace,
  });
  final IdeaRow settings;
  final ValueChanged<IdeaRow>? onChanged;
  final IdeaWorkspace? workspace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = settings['count'] as int? ?? 1;
    final enabled = settings['useOC'] != false;
    final selected = List<String>.from(settings['selected'] ?? const []);
    void resize(int n) => onChanged!({
      'count': n,
      if (selected.length > n) 'selected': selected.take(n).toList(),
    });
    final cs = theme.colorScheme;
    if (workspace != null) {
      Widget step(int delta) => IconButton(
        style: IconButton.styleFrom(
          minimumSize: const Size(26, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.standard,
        ),
        tooltip: delta < 0 ? '减少画面人数' : '增加画面人数',
        icon: Icon(delta < 0 ? Icons.remove : Icons.add, size: 16),
        onPressed: onChanged != null && count + delta >= 1 && count + delta <= 6
            ? () => resize(count + delta)
            : null,
      );
      return Row(
        children: [
          Tooltip(
            message: '画面人数',
            child: Container(
              padding: const EdgeInsets.only(left: 7),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.people_outline,
                    size: 14,
                    color: cs.onSurfaceVariant,
                  ),
                  step(-1),
                  SizedBox(
                    width: 16,
                    child: Text(
                      '$count',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  step(1),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _QuickCast(
              api: workspace!,
              settings: settings,
              enabled: enabled,
              count: count,
              selected: selected,
              onChanged: onChanged,
            ),
          ),
          const SizedBox(width: 5),
          Tooltip(
            message: '使用角色库',
            child: SizedBox(
              width: 38,
              height: 34,
              child: FittedBox(
                fit: BoxFit.contain,
                child: Switch(
                  key: const ValueKey('manual-use-cast'),
                  value: enabled,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: onChanged == null
                      ? null
                      : (v) => onChanged!({'useOC': v}),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return WorkshopPair(
      Row(
        children: [
          Icon(Icons.people_outline, size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: Text('画面人数', style: theme.textTheme.titleSmall)),
          if (onChanged != null)
            DrawStepper('画面人数', count, resize, min: 1, max: 6)
          else
            Text('$count'),
        ],
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: Row(
          children: [
            Icon(Icons.badge_outlined, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(child: Text('使用角色库', style: theme.textTheme.titleSmall)),
          ],
        ),
        value: enabled,
        onChanged: onChanged == null ? null : (v) => onChanged!({'useOC': v}),
      ),
      breakpoint: 460,
    );
  }
}

class _QuickCast extends StatefulWidget {
  const _QuickCast({
    required this.api,
    required this.settings,
    required this.enabled,
    required this.count,
    required this.selected,
    required this.onChanged,
  });
  final IdeaWorkspace api;
  final IdeaRow settings;
  final bool enabled;
  final int count;
  final List<String> selected;
  final ValueChanged<IdeaRow>? onChanged;
  @override
  State<_QuickCast> createState() => _QuickCastState();
}

class _QuickCastState extends State<_QuickCast> {
  bool _opening = false;

  Future<void> _pick() async {
    if (_opening) return;
    setState(() => _opening = true);
    final library = WorkshopCastLibrary()..start(widget.api, widget.settings);
    try {
      final selected = await pickWorkshopCast(
        context,
        library,
        max: widget.count,
        selected: widget.selected,
      );
      if (!mounted || selected == null || widget.onChanged == null) return;
      widget.onChanged!({'useOC': true, 'selected': selected});
    } catch (e) {
      if (mounted) _notice('无法打开快捷灵感库。$e');
    } finally {
      library.dispose();
      if (mounted) setState(() => _opening = false);
    }
  }

  void _notice(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final picked = widget.selected
        .take(widget.count)
        .where((s) => s.isNotEmpty)
        .length;
    final label = !widget.enabled
        ? '快捷角色库'
        : picked == 0
        ? '角色库 · 随机'
        : '已选 $picked/${widget.count} 人';
    return Tooltip(
      message: '打开快捷灵感库选择角色，空位随机抽取',
      child: Material(
        color: widget.enabled
            ? cs.primary.withValues(alpha: .07)
            : cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(
            color: widget.enabled
                ? cs.primary.withValues(alpha: .36)
                : cs.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('manual-quick-cast'),
          onTap: widget.onChanged == null || _opening ? null : _pick,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.grid_view_outlined,
                    size: 15,
                    color: widget.enabled ? cs.primary : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
