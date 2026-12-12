import 'dart:async';

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/completion_source.dart';
import '../data/suggestions.dart';
import 'suggestion_wiki_dialog.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';
import '../../generate/widgets/common.dart' show hintSnack;
import '../editor_models.dart';
import '../../../core/util/haptics.dart';
import '../../../l10n/l10n.dart';

/// 增强补全在应用内看附图与 Wiki，离线模式保留手动打开网页。
Future<void> openTagWiki(BuildContext context, String name) async {
  if (ProviderScope.containerOf(
        context,
        listen: false,
      ).read(effectiveCompletionSourceProvider) ==
      CompletionSource.enhanced) {
    await showSuggestionWikiDialog(
      context,
      suggestion: Suggestion(text: name, kind: SuggestionKind.tag),
      cache: {},
      showUse: false,
    );
    return;
  }
  final tag = name.trim().replaceAll(' ', '_');
  final uri = Uri.https('danbooru.donmai.us', '/wiki_pages/$tag');
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!ok && context.mounted) {
    hintSnack(context, context.l10n.cantOpenBrowser, icon: Icons.error_outline);
  }
}

class DesktopTagAction extends StatelessWidget {
  const DesktopTagAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.showLabel = false,
    this.color,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool showLabel;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (showLabel) {
      return TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: color ?? context.scheme.onSurfaceVariant,
          visualDensity: VisualDensity.compact,
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 15),
        label: Text(label),
      );
    }
    return SizedBox.square(
      dimension: 28,
      child: IconButton(
        tooltip: label,
        color: color ?? context.scheme.onSurfaceVariant,
        onPressed: onPressed,
        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
        padding: EdgeInsets.zero,
        iconSize: 16,
        icon: Icon(icon),
      ),
    );
  }
}

class DesktopWeightControl extends StatelessWidget {
  const DesktopWeightControl({
    super.key,
    required this.multiplier,
    required this.onStep,
    this.enabled = true,
    this.prefix = '',
    this.expanded = false,
    this.mixed = false,
  });
  final double multiplier;
  final ValueChanged<bool> onStep;
  final bool enabled, mixed, expanded;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    Widget step(bool up) => Tooltip(
      message: up
          ? context.l10n.increaseTagWeight
          : context.l10n.decreaseTagWeight,
      child: RepeatBtn(
        icon: up ? Icons.add : Icons.remove,
        enabled: enabled,
        size: 26,
        plain: true,
        step: () => onStep(up),
      ),
    );
    final readout = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Text(
        '$prefix×${mixed ? '—' : fmtMult(multiplier)}',
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.texts.labelMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
    final border = BorderSide(color: context.scheme.outlineVariant);
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: expanded
            ? RoundedRectangleBorder(
                side: border,
                borderRadius: BorderRadius.circular(8),
              )
            : StadiumBorder(side: border),
      ),
      child: Row(
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        children: [
          step(false),
          if (expanded)
            const VerticalDivider(width: 1, indent: 4, endIndent: 4),
          if (expanded) Expanded(child: readout) else readout,
          if (expanded)
            const VerticalDivider(width: 1, indent: 4, endIndent: 4),
          step(true),
        ],
      ),
    );
  }
}

/// Shared layout for a single tag, a block member and a selection of multiple tags.
class _PromptWeightStrip extends StatelessWidget {
  const _PromptWeightStrip({
    required this.multiplier,
    required this.onStep,
    required this.disabled,
    required this.onToggleDisabled,
    required this.onDelete,
    required this.onClear,
    required this.onCopy,
    this.onWiki,
    this.onSaveInspiration,
    this.member,
    this.tapGroupId,
    this.menuItems = const [],
    this.showMenuButton = false,
    this.selectionLabel,
  });

  final double multiplier;
  final ValueChanged<bool>? onStep;
  final bool disabled, showMenuButton;
  final VoidCallback? onToggleDisabled,
      onDelete,
      onWiki,
      onClear,
      onCopy,
      onSaveInspiration;
  final Tok? member;
  final Object? tapGroupId;
  final List<Widget> menuItems;
  final String? selectionLabel;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return LayoutBuilder(
      builder: (context, bounds) {
        final token = member;
        final labels =
            token != null &&
            bounds.maxWidth >=
                530 * MediaQuery.textScalerOf(context).scale(14) / 14;
        Widget strip(MenuController? menu) {
          final actions = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DesktopWeightControl(
                multiplier: multiplier,
                enabled: onStep != null,
                onStep: (up) => onStep?.call(up),
              ),
              const SizedBox(height: 14, child: VerticalDivider(width: 10)),
              DesktopTagAction(
                icon: disabled
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                label: disabled ? l.enable : l.disableTag,
                showLabel: labels,
                onPressed: onToggleDisabled,
              ),
              DesktopTagAction(
                icon: Icons.delete_outline,
                label: l.delete,
                color: context.scheme.error,
                showLabel: labels,
                onPressed: onDelete,
              ),
              DesktopTagAction(
                icon: Icons.language,
                label: l.danbooruWiki,
                color: context.scheme.primary,
                showLabel: labels,
                onPressed: onWiki,
              ),
              DesktopTagAction(
                key: const ValueKey('tag-reset-weight'),
                icon: Icons.restart_alt,
                label: l.studioResetWeight,
                onPressed: onClear,
              ),
              DesktopTagAction(
                key: const ValueKey('tag-copy'),
                icon: Icons.content_copy,
                label: l.copy,
                onPressed: onCopy,
              ),
              if (onSaveInspiration != null)
                DesktopTagAction(
                  key: const ValueKey('tag-save-inspiration'),
                  icon: Icons.library_add_outlined,
                  label: l.saveSelectionAsInspiration,
                  onPressed: onSaveInspiration,
                ),
              if (menu != null && showMenuButton)
                DesktopTagAction(
                  icon: Icons.more_horiz,
                  label: l.more,
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                ),
            ],
          );
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: token == null ? 4 : 12,
              vertical: 3,
            ),
            child: token != null && bounds.maxWidth >= 315
                ? Row(
                    children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: token.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (token.trans case final String t
                                  when t.isNotEmpty)
                                TextSpan(
                                  text: '  $t',
                                  style: context.texts.bodySmall?.copyWith(
                                    color: context.scheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: (bounds.maxWidth - 24) * .74,
                        ),
                        child: FittedBox(fit: BoxFit.scaleDown, child: actions),
                      ),
                    ],
                  )
                : FittedBox(fit: BoxFit.scaleDown, child: actions),
          );
        }

        return Semantics(
          container: true,
          label: selectionLabel,
          child: menuItems.isEmpty
              ? strip(null)
              : MenuAnchor(
                  menuChildren: [
                    for (final item in menuItems)
                      TextFieldTapRegion(
                        child: TapRegion(groupId: tapGroupId, child: item),
                      ),
                  ],
                  builder: (context, controller, _) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onSecondaryTapUp: (e) =>
                        controller.open(position: e.localPosition),
                    child: strip(controller),
                  ),
                ),
        );
      },
    );
  }
}

MenuItemButton _menuAction(String label, VoidCallback? action) =>
    MenuItemButton(onPressed: action, child: Text(label));

class TagPanel extends StatefulWidget {
  const TagPanel({
    super.key,
    required this.tok,
    required this.weightStep,
    required this.onSetMult,
    required this.onClear,
    required this.onToggleDisabled,
    required this.onDelete,
    this.member = false,
    this.showMenuButton = false,
    this.tapGroupId,
    this.onWrap,
    this.onSelectGroup,
    this.sdConvert,
    this.onRename,
    this.related = const [],
    this.onAddRelated,
    this.onClose,
  });

  final Tok tok;
  final double weightStep;
  final bool member, showMenuButton;
  final Object? tapGroupId;
  final ValueChanged<double> onSetMult;
  final VoidCallback onClear, onToggleDisabled, onDelete;
  final VoidCallback? onSelectGroup, sdConvert, onClose;
  final ValueChanged<bool>? onWrap;
  final ValueChanged<String>? onRename, onAddRelated;
  final List<String> related;

  @override
  State<TagPanel> createState() => _TagPanelState();
}

class _TagPanelState extends State<TagPanel> {
  final _name = TextEditingController();
  bool _renaming = false;

  void _startRename() {
    final name = widget.tok.name;
    _name.value = TextEditingValue(
      text: name,
      selection: TextSelection(baseOffset: 0, extentOffset: name.length),
    );
    setState(() => _renaming = true);
  }

  void _endRename({bool save = false}) {
    final name = _name.text.trim();
    setState(() => _renaming = false);
    if (save && name.isNotEmpty && name != widget.tok.name) {
      widget.onRename?.call(name);
    }
  }

  @override
  void didUpdateWidget(TagPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tok.name != widget.tok.name) _renaming = false;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tok = widget.tok, l = context.l10n;
    if (_renaming) {
      return Row(
        children: [
          Expanded(
            child: TextField(
              autofocus: true,
              controller: _name,
              maxLines: 1,
              decoration: InputDecoration(isDense: true, hintText: l.renameTag),
              onSubmitted: (_) => _endRename(save: true),
            ),
          ),
          DesktopTagAction(
            icon: Icons.check,
            label: l.confirm,
            onPressed: () => _endRename(save: true),
          ),
          DesktopTagAction(
            icon: Icons.close,
            label: l.cancel,
            onPressed: _endRename,
          ),
        ],
      );
    }
    return _PromptWeightStrip(
      member: widget.member ? tok : null,
      tapGroupId: widget.tapGroupId,
      showMenuButton: widget.showMenuButton,
      multiplier: tok.tagMult,
      onStep: tok.disabled
          ? null
          : (up) => widget.onSetMult(
              tok.numWeight + (up ? widget.weightStep : -widget.weightStep),
            ),
      disabled: tok.disabled,
      onToggleDisabled: widget.onToggleDisabled,
      onDelete: widget.onDelete,
      onWiki: () => openTagWiki(context, tok.name),
      onClear: widget.onClear,
      onCopy: () => Clipboard.setData(ClipboardData(text: tok.name)),
      menuItems: [
        if (widget.onWrap case final wrap?) ...[
          _menuAction('[ ]', tok.disabled ? null : () => wrap(false)),
          _menuAction('{ }', tok.disabled ? null : () => wrap(true)),
        ],
        if (widget.onSelectGroup case final select?)
          _menuAction(l.selectWholeGroup, select),
        if (widget.sdConvert case final convert?)
          _menuAction(l.sdWeightConvertShort, convert),
        if (widget.onRename != null) _menuAction(l.rename, _startRename),
        if (widget.onAddRelated case final add? when widget.related.isNotEmpty)
          SubmenuButton(
            menuChildren: [
              for (final tag in widget.related)
                TextFieldTapRegion(
                  child: TapRegion(
                    groupId: widget.tapGroupId,
                    child: _menuAction(tag, () => add(tag)),
                  ),
                ),
            ],
            child: Text(l.related),
          ),
        if (widget.onClose case final close?) _menuAction(l.close, close),
      ],
    );
  }
}

/// Text ranges and noncontiguous chip selections operate on the same set of units.
class BatchPanel extends StatelessWidget {
  const BatchPanel({
    super.key,
    required this.count,
    required this.mult,
    required this.canWeight,
    required this.canDisable,
    required this.anyEnabled,
    required this.onCopy,
    required this.onStepMult,
    required this.onClearWeight,
    required this.onToggleDisabled,
    required this.onDelete,
    required this.onClose,
    required this.onWrap,
    this.onSaveInspiration,
    this.onExtract,
    this.onSelectGroup,
    this.onTogglePlacing,
    this.showMenuButton = false,
    this.placing = false,
    this.tapGroupId,
  });

  final int count;
  final double mult;
  final bool canWeight, canDisable, anyEnabled, placing, showMenuButton;
  final Object? tapGroupId;
  final ValueChanged<bool> onWrap, onStepMult;
  final VoidCallback onCopy, onClearWeight, onToggleDisabled, onDelete, onClose;
  final VoidCallback? onSaveInspiration,
      onExtract,
      onSelectGroup,
      onTogglePlacing;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final has = count > 0;
    final weight = has && canWeight;
    return _PromptWeightStrip(
      selectionLabel: placing ? l.tapPlusToMove : l.selectedItems(count),
      tapGroupId: tapGroupId,
      showMenuButton: showMenuButton,
      multiplier: mult,
      onStep: weight ? onStepMult : null,
      disabled: canDisable && !anyEnabled,
      onToggleDisabled: has && canDisable ? onToggleDisabled : null,
      onDelete: has ? onDelete : null,
      onClear: weight ? onClearWeight : null,
      onCopy: has ? onCopy : null,
      onSaveInspiration: has ? onSaveInspiration : null,
      menuItems: [
        _menuAction('[ ]', weight ? () => onWrap(false) : null),
        _menuAction('{ }', weight ? () => onWrap(true) : null),
        if (onSelectGroup != null)
          _menuAction(l.selectWholeGroup, onSelectGroup),
        if (onExtract != null && has)
          _menuAction(l.extractAsSection, onExtract),
        if (onTogglePlacing != null) _menuAction(l.move, onTogglePlacing),
        _menuAction(l.close, onClose),
      ],
    );
  }
}

/// 按住持续步进按钮:点=一步;按住≥350ms 后每 90ms 触发一次 [step],
/// 越按越快(每 5 步周期 −15ms,下限 40ms)。松手或超出按钮范围停止。
///
/// 导出给编辑器设置里的加减行复用 —— 那边的字号/步进是大范围连续调,
/// 没有连发就得点几十下。
class RepeatBtn extends StatefulWidget {
  const RepeatBtn({
    super.key,
    required this.icon,
    required this.enabled,
    required this.step,
    this.size = 38,
    this.plain = false,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback step;

  /// 圆钮直径。精简版收到 32(图标跟着缩)。
  final double size;
  final bool plain;

  @override
  State<RepeatBtn> createState() => _RepeatBtnState();
}

class _RepeatBtnState extends State<RepeatBtn> {
  Timer? _hold;
  Timer? _tick;
  int _ticks = 0;

  void _startHold() {
    _hold?.cancel();
    _tick?.cancel();
    _hold = Timer(const Duration(milliseconds: 350), () {
      Haptics.selection();
      _scheduleNext();
    });
  }

  void _scheduleNext() {
    if (!widget.enabled) return _stop();
    // 越按越快
    final period = (90 - (_ticks ~/ 5) * 15).clamp(40, 90);
    _tick = Timer(Duration(milliseconds: period), () {
      widget.step();
      _ticks++;
      _scheduleNext();
    });
  }

  void _stop() {
    _hold?.cancel();
    _tick?.cancel();
    _hold = null;
    _tick = null;
    _ticks = 0;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return Listener(
      onPointerDown: (event) {
        if (!widget.enabled || event.buttons != kPrimaryButton) return;
        _startHold();
      },
      onPointerUp: (_) => _stop(),
      onPointerCancel: (_) => _stop(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.step : null,
        child: Material(
          color: widget.plain
              ? Colors.transparent
              : scheme.surfaceContainerHighest,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: Icon(
              widget.icon,
              size: widget.size >= 38 ? 20 : 18,
              color: widget.enabled ? scheme.onSurface : scheme.outlineVariant,
            ),
          ),
        ),
      ),
    );
  }
}
