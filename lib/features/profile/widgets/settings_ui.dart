import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_skin.dart';
import '../../../core/theme/app_theme.dart';
import '../../../l10n/l10n.dart';

/// 标准设置行的标题和说明，供「我的」里的开关和跳转项共用。
class SettingsRowTextTheme extends StatelessWidget {
  const SettingsRowTextTheme({super.key, required this.child});

  final Widget child;

  static TextStyle titleStyle(BuildContext context) =>
      context.texts.bodyMedium!.copyWith(fontWeight: FontWeight.w600);

  static TextStyle subtitleStyle(BuildContext context) => context
      .texts
      .labelSmall!
      .copyWith(color: context.scheme.outline, height: 1.5);

  @override
  Widget build(BuildContext context) => ListTileTheme.merge(
    titleTextStyle: titleStyle(context),
    subtitleTextStyle: subtitleStyle(context),
    child: child,
  );
}

/// 设置类页面共用版式:分组卡 + 单行条目。
class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return Lifted(
      radius: BorderRadius.circular(16),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  indent: 48,
                  color: scheme.outlineVariant.withValues(alpha: .35),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// 卡片外的小节标签。
class SettingsLabel extends StatelessWidget {
  const SettingsLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Text(
        text,
        style: context.texts.labelMedium!.copyWith(
          color: context.scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// 单行条目:图标 + 标题,右侧可选数据值,可点时带箭头。
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.valueColor,
    this.onTap,
    this.dropdown = false,
  });

  static const horizontalInset = 16.0;
  static const chevronSize = 18.0;

  final IconData icon;
  final String title;
  final String? value;
  final Color? valueColor;
  final VoidCallback? onTap;

  /// 外面包着下拉菜单:箭头换成朝下,点击交给菜单。
  final bool dropdown;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final label = Text(title, style: SettingsRowTextTheme.titleStyle(context));
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: horizontalInset,
          vertical: 13,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            if (dropdown) Expanded(flex: 3, child: label) else label,
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value ?? '',
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.bodySmall!.copyWith(
                  color: valueColor ?? scheme.onSurfaceVariant,
                ),
              ),
            ),
            if (onTap != null || dropdown) ...[
              const SizedBox(width: 4),
              Icon(
                dropdown ? Icons.expand_more : Icons.chevron_right,
                size: chevronSize,
                color: scheme.outline,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class SettingsSwitchRow extends StatelessWidget {
  const SettingsSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => onChanged(!value),
    child: SettingsControlRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      control: Switch(value: value, onChanged: onChanged),
    ),
  );
}

class SettingsControlRow extends StatelessWidget {
  const SettingsControlRow({
    super.key,
    required this.icon,
    required this.title,
    required this.control,
    this.subtitle,
    this.controlBelow = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget control;
  final bool controlBelow;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return LayoutBuilder(
      builder: (context, bounds) {
        final row = Row(
          children: [
            Icon(icon, size: 20, color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: SettingsRowTextTheme.titleStyle(context)),
                  if (subtitle case final sub?) ...[
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      style: SettingsRowTextTheme.subtitleStyle(context),
                    ),
                  ],
                ],
              ),
            ),
            if (!controlBelow) ...[
              const SizedBox(width: 8),
              // Long translations can otherwise take all the space from the title.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: bounds.maxWidth * .60),
                child: control,
              ),
            ],
          ],
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: controlBelow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    row,
                    Padding(
                      padding: const EdgeInsets.only(left: 32, top: 8),
                      child: control,
                    ),
                  ],
                )
              : row,
        );
      },
    );
  }
}

/// 数值设置行:点按弹输入框;[zeroLabel] 非空时提供「0 = 该档」快捷键。
class SettingsValueRow extends StatelessWidget {
  const SettingsValueRow({
    super.key,
    required this.label,
    required this.value,
    required this.dialogTitle,
    required this.unit,
    required this.current,
    required this.min,
    required this.max,
    required this.onChanged,
    this.zeroLabel,
  });

  final String label;
  final String value;
  final String dialogTitle;
  final String unit;
  final int current;
  final int min;
  final int max;
  final String? zeroLabel;
  final ValueChanged<int> onChanged;

  Future<void> _edit(BuildContext context) async {
    final ctl = TextEditingController(text: current > 0 ? '$current' : '');
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(dialogTitle),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(suffixText: unit),
          onSubmitted: (v) =>
              Navigator.of(ctx).pop(int.tryParse(v.trim()) ?? min),
        ),
        actions: [
          if (zeroLabel != null)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(0),
              child: Text(zeroLabel!),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(ctx).pop(int.tryParse(ctl.text.trim()) ?? min),
            child: Text(context.l10n.ok),
          ),
        ],
      ),
    );
    if (result != null) onChanged(result.clamp(min, max));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return InkWell(
      onTap: () => _edit(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: context.texts.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              value,
              style: context.texts.bodySmall!.copyWith(
                fontSize: 13,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 5),
            Icon(Icons.edit_outlined, size: 15, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}
