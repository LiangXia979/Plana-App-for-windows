import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/desktop.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/desktop_panel_dialog.dart';
import '../../../core/ui/ime_name_field.dart';
import '../../../l10n/l10n.dart';
import '../../generate/widgets/common.dart' show confirmDialog, hintSnack;
import '../../generate/widgets/prompt_reorder_scroll.dart'
    show desktopPromptDragProxy;
import '../tag_library.dart';
import '../tag_models.dart';

part 'category_editor_sheet.dart';

Future<void> showCategoryManagerSheet(BuildContext context) {
  final desktop = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(desktopModeProvider);
  if (desktop) {
    return showDialog<void>(
      context: context,
      builder: (_) => const _ManagerSheet(desktop: true),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _ManagerSheet(desktop: false),
  );
}

class _ManagerSheet extends ConsumerStatefulWidget {
  const _ManagerSheet({required this.desktop});
  final bool desktop;

  @override
  ConsumerState<_ManagerSheet> createState() => _ManagerSheetState();
}

class _ManagerSheetState extends ConsumerState<_ManagerSheet> {
  final _scroll = ScrollController();
  bool _editing = false;
  TagCategoryDef? _editDef;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(tagLibraryProvider).value ?? const TagLibraryState();
    if (_editing) {
      return _EditSheet(edit: _editDef, desktop: true, onResult: _finishEditor);
    }
    final keys = lib.visibleTabKeys, l = context.l10n;
    final notifier = ref.read(tagLibraryProvider.notifier);
    final list = ReorderableListView.builder(
      key: const PageStorageKey('inspiration-category-order'),
      scrollController: _scroll,
      primary: false,
      shrinkWrap: true,
      buildDefaultDragHandles: false,
      padding: widget.desktop
          ? const EdgeInsets.only(right: 9)
          : EdgeInsets.zero,
      proxyDecorator: desktopPromptDragProxy,
      onReorderItem: notifier.moveTab,
      itemCount: keys.length,
      itemBuilder: (_, i) {
        final key = keys[i], rowKey = ValueKey(key);
        final row = _row(lib, key, i, keys.length);
        if (!widget.desktop) {
          return ReorderableDelayedDragStartListener(
            key: rowKey,
            index: i,
            child: row,
          );
        }
        return ReorderableDragStartListener(
          key: rowKey,
          index: i,
          child: MouseRegion(cursor: SystemMouseCursors.grab, child: row),
        );
      },
    );
    final addButton = FilledButton.icon(
      onPressed: () => _openEditor(),
      icon: const Icon(Icons.add, size: 17),
      label: Text(l.newCategory),
    );
    if (widget.desktop) {
      return DesktopPanelDialog(
        width: 452,
        title: l.manageInspirationCategories,
        icon: Icons.dashboard_customize_outlined,
        subtitle: l.categoryManageHint,
        scrollableBody: true,
        body: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.textScalerOf(context).scale(392),
          ),
          child: Scrollbar(
            key: const ValueKey('category-manager-scrollbar'),
            controller: _scroll,
            thumbVisibility: true,
            interactive: true,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: list,
            ),
          ),
        ),
        leadingAction: Text(
          l.categoryManagerCount(keys.length, keys.where(_removable).length),
          style: context.texts.labelMedium?.copyWith(
            color: context.scheme.onSurfaceVariant,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.done),
          ),
          addButton,
        ],
      );
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: const Icon(Icons.dashboard_customize_outlined),
              title: Text(l.categoryLabel),
            ),
            Flexible(child: list),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
              child: addButton,
            ),
          ],
        ),
      ),
    );
  }

  bool _removable(String key) =>
      kRemovableBuiltins.contains(key) ||
      (tagCategoryByWebId(key)?.isCustom ?? false);

  Widget _row(TagLibraryState lib, String key, int index, int length) {
    final scheme = context.scheme, l = context.l10n;
    final cat = key == kCodexTabKey ? null : tagCategoryByWebId(key);
    final def = cat == null ? null : tagCategoryDef(cat);
    final label = def?.label ?? codexTabLabel();
    final icon = def?.icon ?? Icons.menu_book_outlined;
    final custom = cat?.isCustom ?? false;
    void edit() => custom ? _openEditor(def) : _rename(context, ref, lib, key);
    final count = cat == null ? null : lib.of(cat).length;
    final canRemove = _removable(key);
    final move = ref.read(tagLibraryProvider.notifier).moveTab;
    Widget action(
      String tip,
      IconData icon,
      VoidCallback? press, {
      bool danger = false,
    }) => IconButton(
      tooltip: tip,
      onPressed: press,
      icon: Icon(icon, size: widget.desktop ? 16 : 20),
      color: danger ? scheme.error : scheme.onSurfaceVariant,
      style: widget.desktop
          ? IconButton.styleFrom(
              minimumSize: const Size(28, 32),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            )
          : null,
    );
    final editButton = action(
      custom ? l.edit : l.renameShort,
      Icons.edit_outlined,
      edit,
    );
    final deleteButton = canRemove
        ? action(
            l.delete,
            Icons.delete_outline,
            () => _remove(context, ref, lib, def!),
            danger: true,
          )
        : SizedBox(width: widget.desktop ? 28 : 48);
    if (!widget.desktop) {
      return ListTile(
        dense: true,
        onTap: edit,
        leading: Icon(icon, size: 20),
        title: Text(label),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (count != null) Text('$count'),
            editButton,
            deleteButton,
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Color.alphaBlend(
          scheme.primary.withValues(alpha: .05),
          scheme.surfaceContainerLowest,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: edit,
          mouseCursor: SystemMouseCursors.grab,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    color: scheme.surfaceContainerLowest,
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: .5),
                    ),
                  ),
                  child: Icon(icon, color: scheme.primary, size: 18),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Wrap(
                    spacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (custom)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            child: Text(
                              l.sizeCustom,
                              style: context.texts.labelSmall?.copyWith(
                                color: scheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (count != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '$count',
                      style: mono(
                        context,
                        size: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                action(
                  l.categoryMoveUp,
                  Icons.arrow_upward,
                  index > 0 ? () => move(index, index - 1) : null,
                ),
                action(
                  l.categoryMoveDown,
                  Icons.arrow_downward,
                  index + 1 < length ? () => move(index, index + 1) : null,
                ),
                editButton,
                deleteButton,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openEditor([TagCategoryDef? def]) async {
    if (widget.desktop) {
      setState(() {
        _editDef = def;
        _editing = true;
      });
      return;
    }
    final form = await showCategoryEditSheet(context, edit: def);
    if (mounted && form != null) await _saveForm(form, def);
  }

  void _finishEditor(CategoryForm? form) {
    final def = _editDef;
    setState(() {
      _editing = false;
      _editDef = null;
    });
    if (form != null) _saveForm(form, def);
  }

  Future<void> _saveForm(CategoryForm v, TagCategoryDef? def) async {
    final notifier = ref.read(tagLibraryProvider.notifier);
    if (def != null) {
      await notifier.updateCategory(
        TagCategoryDef.custom(
          id: def.webId,
          label: v.label,
          iconName: v.iconName,
          layout: v.layout,
        ),
      );
      return;
    }
    final lib = ref.read(tagLibraryProvider).value;
    for (final d in kTagCategoryDefs) {
      if ((d.label == v.label || builtinCategoryLabel(d.webId) == v.label) &&
          (lib?.isRemoved(d.webId) ?? false)) {
        await notifier.restoreBuiltin(d.webId);
        return;
      }
    }
    await notifier.addCategory(
      label: v.label,
      iconName: v.iconName,
      layout: v.layout,
    );
  }

  /// 内置类别(含法典)改名:清空或改回原名 = 恢复原名。
  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    TagLibraryState lib,
    String key,
  ) async {
    final current = key == kCodexTabKey
        ? codexTabLabel()
        : tagCategoryDef(tagCategoryByWebId(key)!).label;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameCategoryDialog(initialName: current),
    );
    if (name == null || !context.mounted) return;
    final label = name.trim();
    if (label.isNotEmpty &&
        label != current &&
        takenCategoryLabels(lib, except: key).contains(label)) {
      hintSnack(
        context,
        context.l10n.categoryExists,
        icon: Icons.error_outline,
      );
      return;
    }
    await ref.read(tagLibraryProvider.notifier).renameBuiltin(key, label);
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    TagLibraryState lib,
    TagCategoryDef def,
  ) async {
    final n = lib.of(def.key).length;
    final builtin = !def.key.isCustom;
    final entries = n == 0
        ? context.l10n.categoryEmpty
        : context.l10n.categoryDeleteN(n);
    final ok = await confirmDialog(
      context,
      title: context.l10n.deleteNamedQ(def.label),
      message: builtin
          ? '$entries\n${context.l10n.categoryReAdd(builtinCategoryLabel(def.webId))}'
          : entries,
      confirmLabel: context.l10n.delete,
    );
    if (!ok || !context.mounted) return;
    final notifier = ref.read(tagLibraryProvider.notifier);
    builtin
        ? await notifier.removeBuiltin(def.key)
        : await notifier.removeCategory(def.key);
  }
}

typedef CategoryForm = ({String label, String iconName, TagCardLayout layout});

/// 页签上现有的名字(除了 [except] 那一类),起名查重用。删掉的场景 / 其他
/// 不算 —— 同名新建就是把它加回来。
Set<String> takenCategoryLabels(TagLibraryState lib, {String? except}) => {
  for (final k in lib.visibleTabKeys)
    if (k != except)
      k == kCodexTabKey
          ? codexTabLabel()
          : tagCategoryDef(tagCategoryByWebId(k)!).label,
};
