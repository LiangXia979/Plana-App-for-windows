import 'package:flutter/material.dart';

import 'draw_setting_controls.dart';

class WorkshopDockHeader extends StatelessWidget {
  const WorkshopDockHeader({
    super.key,
    required this.stars,
    required this.onChanged,
    required this.openFull,
  });
  final bool stars;
  final ValueChanged<bool> onChanged;
  final VoidCallback openFull;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    Widget tab(String label, IconData icon, bool starTab) {
      final selected = stars == starTab;
      return Expanded(
        child: Semantics(
          selected: selected,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              backgroundColor: selected
                  ? settingSurface(theme)
                  : Colors.transparent,
              foregroundColor: selected ? cs.primary : cs.onSurfaceVariant,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 31),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.standard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              textStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: () => onChanged(starTab),
            icon: Icon(icon, size: 16),
            label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: .085),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: .65),
              ),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              children: [
                tab('手动抽取', Icons.casino_outlined, false),
                tab('星座牌', Icons.style_outlined, true),
              ],
            ),
          ),
        ),
        const SizedBox(width: 7),
        _DockButton('打开完整灵感工坊', Icons.open_in_new, openFull),
      ],
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton(this.label, this.icon, this.action);
  final String label;
  final IconData icon;
  final VoidCallback? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    return IconButton.outlined(
      tooltip: label,
      onPressed: action,
      icon: Icon(icon, size: 17),
      style: IconButton.styleFrom(
        side: BorderSide(color: cs.outlineVariant),
        backgroundColor: settingSurface(theme),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        fixedSize: const Size.square(35),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
      ),
    );
  }
}

class WorkshopDockActions extends StatelessWidget {
  const WorkshopDockActions({
    super.key,
    required this.label,
    required this.settingsLabel,
    required this.onSettings,
    required this.actionLabel,
    required this.icon,
    required this.onAction,
    this.ruleAnchor,
    this.pickRule,
  });

  final String label, settingsLabel, actionLabel;
  final VoidCallback? onSettings, onAction, pickRule;
  final IconData icon;
  final GlobalKey? ruleAnchor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final manual = ruleAnchor != null;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(9),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message: manual ? '选择抽取规则 · $label' : label,
                child: Material(
                  key: ruleAnchor,
                  clipBehavior: Clip.antiAlias,
                  color: settingSurface(theme),
                  shape: shape.copyWith(
                    side: BorderSide(color: cs.outlineVariant),
                  ),
                  child: InkWell(
                    key: manual ? const ValueKey('manual-rule-picker') : null,
                    onTap: pickRule,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 36),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (manual)
                            const Icon(Icons.keyboard_arrow_down, size: 17),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _DockButton(settingsLabel, Icons.tune, onSettings),
            const SizedBox(width: 6),
            FilledButton.icon(
              key: ValueKey(manual ? 'manual-deal' : 'dock-plan'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.standard,
                shape: shape,
                textStyle: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              onPressed: onAction,
              icon: Icon(icon, size: 16),
              label: Text(actionLabel),
            ),
          ],
        ),
        const Divider(height: 17),
      ],
    );
  }
}
