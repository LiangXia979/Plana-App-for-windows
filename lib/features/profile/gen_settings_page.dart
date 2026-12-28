import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/desktop.dart';
import '../../core/store/gen_settings.dart';
import '../../core/store/ui_prefs.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/settings_scaffold.dart';
import '../../l10n/l10n.dart';
import '../generate/gen_modules.dart';
import 'gallery_save_page.dart';
import 'widgets/prompt_rule_settings.dart';
import 'widgets/settings_anchor.dart';
import 'widgets/settings_ui.dart';

class GenSettingsPage extends ConsumerWidget {
  const GenSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(genSettingsProvider).value ?? const GenSettings();
    void patch(GenSettings Function(GenSettings) change) =>
        ref.read(genSettingsProvider.notifier).patch(change);

    final desktop = ref.watch(desktopModeProvider);
    final l = context.l10n;
    Widget mobileToggle(
      String label,
      bool value,
      ValueChanged<bool> onChanged,
    ) {
      return SwitchListTile(
        value: value,
        onChanged: onChanged,
        title: Text(
          label,
          style: context.texts.bodyMedium!.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        contentPadding: const EdgeInsets.fromLTRB(16, 2, 10, 2),
      );
    }

    Widget toggle(
      SettingId id,
      IconData icon,
      String label,
      String hint,
      bool value,
      ValueChanged<bool> onChanged,
    ) {
      if (!desktop) return mobileToggle(label, value, onChanged);
      return SettingAnchor(
        id,
        child: SettingsSwitchRow(
          icon: icon,
          title: label,
          subtitle: hint,
          value: value,
          onChanged: onChanged,
        ),
      );
    }

    return SettingsScaffold(
      appBar: AppBar(title: Text(l.generationSettings)),
      body: SettingsList(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
          const SettingsPageHeader(),

          if (desktop) SettingsLabel(l.profileGenerationBasics),
          SettingsCard(
            children: [
              if (!desktop)
                mobileToggle(
                  l.genNotify,
                  s.genNotify,
                  (v) => patch((x) => x.copyWith(genNotify: v)),
                ),
              toggle(
                SettingId.streamGen,
                Icons.photo_outlined,
                l.streamingGen,
                l.profileStreamHint,
                s.streamGen,
                (v) => patch((x) => x.copyWith(streamGen: v)),
              ),
              toggle(
                SettingId.straightAlpha,
                Icons.opacity_outlined,
                l.straightAlpha,
                l.profileAlphaHint,
                s.straightAlpha,
                (v) => patch((x) => x.copyWith(straightAlpha: v)),
              ),
              toggle(
                SettingId.retryOn429,
                Icons.replay_outlined,
                l.autoRetry,
                l.profileRetryHint,
                s.retryOn429,
                (v) => patch((x) => x.copyWith(retryOn429: v)),
              ),
              if (s.retryOn429) ...[
                SettingAnchor(
                  SettingId.retryDelay,
                  child: SettingsValueRow(
                    label: context.l10n.retryDelay,
                    value: s.retryDelaySecs > 0
                        ? context.l10n.secondsN(s.retryDelaySecs)
                        : context.l10n.immediately,
                    dialogTitle: context.l10n.retryDelay,
                    unit: context.l10n.unitSeconds,
                    current: s.retryDelaySecs,
                    zeroLabel: context.l10n.immediately,
                    min: 0,
                    max: 600,
                    onChanged: (v) =>
                        patch((x) => x.copyWith(retryDelaySecs: v)),
                  ),
                ),
                SettingAnchor(
                  SettingId.retryCount,
                  child: SettingsValueRow(
                    label: context.l10n.retryCount,
                    value: context.l10n.timesN(s.retryCount),
                    dialogTitle: context.l10n.retryCount,
                    unit: context.l10n.unitTimes,
                    current: s.retryCount,
                    min: 1,
                    max: 99,
                    onChanged: (v) => patch((x) => x.copyWith(retryCount: v)),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          if (desktop) ...[
            SettingsLabel(l.profilePromptRules),
            SettingsCard(
              children: promptRuleSettings(context, ref, desktop: true),
            ),
            const SizedBox(height: 16),
          ],
          const SettingAnchor(SettingId.modules, child: _ModulesSection()),
          if (!desktop) ...[
            const SizedBox(height: 16),
            const GalleryExportSettings(),
          ],
        ],
      ),
    );
  }
}

/// 创作页功能模块:开关控制显隐,长按拖动调顺序(与主页卡片即时同步)。
///
/// 三个父类**共用一张卡**,顶上切换 —— 原先三组各一张标签 + 一张卡平铺,
/// 十行开关加三个标题占掉大半页,而模块本就归属唯一父类:改 Anima 的排布
/// 时看着 NAI 那四行,除了让页面变长没有任何用。
///
/// 开了几个记在标题右侧,不然收起另外两组之后,「我是不是在别处关过什么」
/// 这件事就没处看了。
class _ModulesSection extends ConsumerStatefulWidget {
  const _ModulesSection();

  @override
  ConsumerState<_ModulesSection> createState() => _ModulesSectionState();
}

class _ModulesSectionState extends ConsumerState<_ModulesSection> {
  late GenProvider _tab = GenProvider.values.firstWhere(
    (e) => e.name == ref.read(uiPrefsProvider).genSettingsTab,
    orElse: () => GenProvider.nai,
  );

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(genModulesProvider).value ?? const GenModuleSettings();
    final order = s.orderOf(_tab);
    final on = order.where(s.isEnabled).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Row(
            children: [
              Text(
                context.l10n.createPageModules,
                style: context.texts.labelMedium!.copyWith(
                  color: context.scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                context.l10n.modulesOn(on, order.length),
                style: context.texts.labelMedium!.copyWith(
                  color: context.scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        SegmentedButton<GenProvider>(
          showSelectedIcon: false,
          segments: [
            for (final p in GenProvider.values)
              ButtonSegment(value: p, label: Text(providerLabel(p))),
          ],
          selected: {_tab},
          onSelectionChanged: (v) {
            ref
                .read(uiPrefsProvider.notifier)
                .patch((p) => p.copyWith(genSettingsTab: v.first.name));
            setState(() => _tab = v.first);
          },
        ),
        const SizedBox(height: 8),
        _ModulesCard(_tab),
      ],
    );
  }
}

class _ModulesCard extends ConsumerWidget {
  const _ModulesCard(this.provider);

  final GenProvider provider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(genModulesProvider).value ?? const GenModuleSettings();
    final notifier = ref.read(genModulesProvider.notifier);
    final scheme = context.scheme;
    // 管理页列该组全部模块(型号能力门槛只影响主页显隐,偏好在此常驻可调)
    final order = s.orderOf(provider);

    return SettingsCard(
      children: [
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          proxyDecorator: (child, index, animation) => Material(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12),
            elevation: 3,
            child: child,
          ),
          onReorderItem: (from, to) {
            notifier.patch((x) {
              final next = [...x.orderOf(provider)];
              next.insert(to, next.removeAt(from));
              return x.copyWith(order: {...x.order, provider: next});
            });
          },
          children: [
            for (var i = 0; i < order.length; i++)
              _ModuleRow(
                key: ValueKey(order[i]),
                index: i,
                module: order[i],
                enabled: s.isEnabled(order[i]),
                onChanged: (m, v) => notifier.patch(
                  (x) => x.copyWith(enabled: {...x.enabled, m: v}),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 单个模块行:抓手 + 图标 + 名称 + 开关;按住抓手即拖,整行长按也可拖。
class _ModuleRow extends StatelessWidget {
  const _ModuleRow({
    super.key,
    required this.index,
    required this.module,
    required this.enabled,
    required this.onChanged,
  });

  final int index;
  final GenModule module;
  final bool enabled;
  final void Function(GenModule, bool) onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final def = genModuleDef(module);
    return ReorderableDelayedDragStartListener(
      index: index,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 10, 4),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: SizedBox(
                width: 30,
                height: 40,
                child: Icon(Icons.reorder, size: 20, color: scheme.outline),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              def.icon,
              size: 20,
              color: enabled ? scheme.onSurfaceVariant : scheme.outline,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                genModuleLabel(context.l10n, def),
                style: context.texts.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w600,
                  color: enabled ? null : scheme.outline,
                ),
              ),
            ),
            Switch(value: enabled, onChanged: (v) => onChanged(module, v)),
          ],
        ),
      ),
    );
  }
}
