import '../display_names.dart';
import '../../../l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_settings.dart';
import '../../../core/platform/desktop.dart';
import 'desktop_prompt_card.dart';
import 'collapsed_prompt_preview.dart';
import 'prompt_token_counts.dart';
import '../../../core/util/nai_tokenizer.dart';
import '../../editor/editor_models.dart'
    show PromptFoldLink, foldBodyDisabled, outputOf, parseFolds, pickEditorText;
import '../../editor/editor_page.dart';
import '../../editor/widgets/fold_icon.dart';
import '../../editor/editor_state.dart' show editorSessionsProvider;
import '../../editor/widgets/editor_settings_sheet.dart'
    show showDesktopEditorSettings;
import '../../editor/widgets/prompt_preset_menu_button.dart';
import '../../inspiration/codex/codex_actions.dart';
import '../../inspiration/codex/codex_favorites.dart';
import '../../inspiration/codex/codex_models.dart';
import '../../inspiration/codex/codex_providers.dart';
import '../../inspiration/tag_models.dart' show TagEntry, TagCategory;
import '../../inspiration/widgets/char_pick_sheet.dart';
import '../style_recipes.dart';
import '../canvas_state.dart';
import '../generate_state.dart';
import '../models.dart'
    show kMainSectionId, PromptSection, tokenLimitOf, maxCharactersOf;
import '../prompt_presets.dart';
import '../prompt_sections.dart';
import 'common.dart';
import 'section_save.dart';
import 'prompt_inline_name.dart';
import 'prompt_header_target.dart';
import 'prompt_reorder_scroll.dart';

/// 提示词卡:头部 token 进度条 + 正文 + 负面单行(带 +N 溢出与独立计数)。
/// 桌面标题行提供预设切换和编辑器设置。
///
/// 没分区时正文是两行段落预览;分了区就一格一行,操作照角色卡:点行编辑这一格、
/// 点名字改名、⏻ 停用、删除(可撤销)。
/// 主体那一行就是原来的主提示词,停用 / 删除只管它的正向(负面那行是整张卡的)。
/// 桌面右键分区标题或折叠预览，移动端长按分区，进入多选后可批量启停、删除、保存或合并。
class PromptCard extends ConsumerStatefulWidget {
  const PromptCard({super.key});

  @override
  ConsumerState<PromptCard> createState() => _PromptCardState();
}

class _PromptCardState extends ConsumerState<PromptCard> {
  static const _mainCardKey = 'section/$kMainSectionId';

  /// 点卡头的退出或做完一次合并、删除、保存就退出多选。
  bool _selecting = false;

  /// 勾了哪几格(分区 id,主体是 [kMainSectionId])。
  final _picked = <String>{};

  void _exitSelect() => setState(() {
    _selecting = false;
    _picked.clear();
  });

  /// 进多选,勾上 [id] 那一格。
  void _enterSelect(String id) {
    ref.read(editorSessionsProvider).flushPending();
    setState(() {
      _selecting = true;
      _picked
        ..clear()
        ..add(id);
    });
  }

  Future<void> _importFromLibrary(BuildContext context, WidgetRef ref) async {
    final canvasId = ref.read(canvasWorkspaceProvider).activeId;
    final picks = await showLibraryPickSheet(context);
    if (picks == null || !context.mounted) return;
    // 面板是模态的,开着时切不了画布;真切了(不该发生)就不写,免得写错地方
    if (ref.read(canvasWorkspaceProvider).activeId != canvasId) return;
    ref.read(editorSessionsProvider).flushPending();
    final index = ref.read(codexIndexProvider).value ?? const <CodexMeta>[];
    bool artistString(CodexFavorite f) =>
        f.entry.tags.trim().isNotEmpty &&
        index.any((m) => m.id == f.codexId && m.type == CodexType.string);
    // 一条一条按勾选顺序加:新格子都接在最后,顺序就是勾的先后
    final notifier = ref.read(generateProvider.notifier);
    final artists = <TagEntry>[];
    void addEntry(TagEntry entry) {
      notifier.addEntrySections([entry]);
      // 法典画师串也占画风位，最后选它就不能再提示前一条画风的配方。
      if (entry.category == TagCategory.artist) artists.add(entry);
    }

    var dropped = 0;
    for (final p in picks) {
      final t = p.tag, f = p.codex;
      if (t != null) {
        addEntry(t.entry);
      } else if (f != null && artistString(f)) {
        addEntry(
          TagEntry(
            id: 'codex_${f.entry.id}',
            category: TagCategory.artist,
            name: f.entry.title,
            positive: f.entry.tags,
          ),
        );
      } else if (f != null) {
        dropped += codexAddToPrompt(ref, f.entry, asSection: true).dropped;
      }
    }
    if (dropped > 0) {
      final cap = maxCharactersOf(ref.read(generateProvider).params.model);
      hintSnack(
        context,
        context.l10n.charactersFull(cap, dropped),
        icon: Icons.block_outlined,
      );
    }
    // 带推荐参数、且对得上当前模型的,弹窗问套不套(点了才写,不切模型)
    if (artists.isNotEmpty && context.mounted) {
      // 固定画风已在 addEntrySections 中套用最后一条的预设。
      if (!notifier.fixedStyleSubject) applyStylePromptPreset(ref, artists);
      await offerStyleRecipe(
        context,
        ref,
        notifier.fixedStyleSubject ? [artists.last] : artists,
        canvasId: canvasId,
      );
    }
  }

  void _togglePick(String id) => setState(
    () => _picked.contains(id) ? _picked.remove(id) : _picked.add(id),
  );

  @override
  Widget build(BuildContext context) {
    final desktop = ref.watch(desktopModeProvider);
    final state = ref.watch(generateProvider);
    final notifier = ref.read(generateProvider.notifier);
    final scheme = context.scheme;
    final sections = withMainRow(state.sections, state.prompt);
    final collapsible = ref.watch(
      themeSettingsProvider.select((t) => t.collapsiblePromptCards),
    );
    final mainCollapsed =
        desktop &&
        collapsible &&
        ref.watch(promptCardCollapsedProvider(_mainCardKey));
    void toggleMain() => ref
        .read(canvasWorkspaceProvider.notifier)
        .togglePromptCard(_mainCardKey);
    // 切了画布就退出多选:勾的是那张画布的格子
    ref.listen(
      canvasWorkspaceProvider.select((w) => w.activeId),
      (_, _) => _exitSelect(),
    );
    final selecting = _selecting && sections.isNotEmpty;
    // 桌面内嵌编辑器已有计数。仅在手机端读取卡头和负面预览需要的总量。
    int mobileTokens({required bool positive}) {
      final preset = ref.watch(activePromptPresetProvider);
      final main = mainEnabled(sections) ? state.prompt : '';
      return totalPromptTokens(
        ref.watch(naiTokenizerProvider).value,
        main: positive ? main : state.negativePrompt,
        parts: [
          ...sectionTexts(sections, positive: positive),
          for (final c in ref.watch(countedCharactersProvider))
            positive ? c.positive : c.negative,
        ],
        preset: (positive ? preset?.positive : preset?.negative) ?? '',
      );
    }

    late final promptTokens = mobileTokens(positive: true);
    late final limit = tokenLimitOf(state.params.model);
    late final over = promptTokens > limit;
    late final ratio = (promptTokens / limit).clamp(0.0, 1.0);
    // 窄屏只收紧公共圆形按钮尺寸,与角色卡头同一口径。
    final actionSize = MediaQuery.sizeOf(context).width < 350 ? 32.0 : 36.0;
    Widget editorTool(Widget button) => TapRegion(
      groupId: EditorPage.mainPromptTapGroup(
        ref.watch(canvasWorkspaceProvider.select((s) => s.activeId)),
      ),
      child: TextFieldTapRegion(child: button),
    );
    final showPicker =
        desktop &&
        ref.watch(themeSettingsProvider.select((s) => s.showQuickInspiration));
    final canClear = state.prompt.trim().isNotEmpty || sections.isNotEmpty;
    final clearLabel = sections.isEmpty
        ? context.l10n.clearPositivePrompt
        : context.l10n.clearPromptAndSections;
    final headerActions = <Widget>[
      if (desktop && sections.isEmpty)
        const PromptFullscreenButton(key: ValueKey('prompt-fullscreen-main')),
      if (desktop) editorTool(const PromptPresetMenuButton()),
      if (!desktop && canClear)
        RoundIconBtn(
          Icons.delete_sweep_outlined,
          size: actionSize,
          tooltip: clearLabel,
          color: scheme.onSurfaceVariant,
          onTap: () => _clearPositive(context, ref),
        ),
      RoundIconBtn(
        Icons.add,
        size: actionSize,
        tooltip: context.l10n.addSection,
        background: desktop ? scheme.primaryContainer : null,
        onTap: () {
          if (desktop) ref.read(editorSessionsProvider).flushPending();
          notifier.addSection();
        },
      ),
      if (desktop)
        editorTool(
          PromptMoreButton(
            key: const ValueKey('prompt-more'),
            items: [
              if (showPicker)
                MenuItemButton(
                  key: const ValueKey('prompt-quick-inspiration'),
                  autofocus: true,
                  leadingIcon: const Icon(Icons.library_add_outlined, size: 18),
                  onPressed: () => _importFromLibrary(context, ref),
                  child: Text(context.l10n.inspirationLibrary),
                ),
              editorTool(
                MenuItemButton(
                  key: const ValueKey('desktop-editor-settings'),
                  autofocus: !showPicker,
                  leadingIcon: const Icon(Icons.settings_outlined, size: 18),
                  onPressed: () => showDesktopEditorSettings(context),
                  child: Text(context.l10n.editorSettings),
                ),
              ),
            ],
            clearLabel: clearLabel,
            onClear: canClear ? () => _clearPositive(context, ref) : null,
          ),
        ),
    ];

    final canFoldMain = desktop && collapsible && sections.isEmpty;
    final header = Row(
      children: [
        IgnorePointer(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                canFoldMain
                    ? (mainCollapsed ? Icons.chevron_right : Icons.expand_more)
                    : Icons.subject,
                size: desktop ? 18 : 20,
                color: desktop ? scheme.primary : scheme.onSurfaceVariant,
              ),
              SizedBox(width: desktop ? 5 : 9),
              Text(
                context.l10n.prompt,
                style: context.texts.bodyLarge!.copyWith(
                  fontWeight: FontWeight.w600,
                  fontSize: desktop ? 13 : null,
                ),
              ),
            ],
          ),
        ),
        if (desktop) ...[
          const SizedBox(width: 2),
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 2,
              runSpacing: 4,
              children: headerActions,
            ),
          ),
        ] else ...[
          const SizedBox(width: 9),
          Text(
            '$promptTokens',
            style: mono(
              context,
              size: 11,
              weight: FontWeight.w700,
            ).copyWith(color: over ? scheme.error : scheme.onSurface),
          ),
          Expanded(
            child: Text(
              ' / $limit',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: mono(context, size: 11).copyWith(color: scheme.outline),
            ),
          ),
          for (var i = 0; i < headerActions.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            headerActions[i],
          ],
        ],
      ],
    );

    final card = Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: desktop
                ? const EdgeInsets.fromLTRB(8, 0, 8, 4)
                : EdgeInsets.fromLTRB(selecting ? 9 : 15, 8, 13, 4),
            child: selecting
                ? _selectHeader(context, sections, state.prompt, actionSize)
                : desktop && sections.isEmpty
                ? Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      Positioned.fill(
                        child: PromptHeaderTarget(
                          identifier: 'prompt-section-header-main',
                          label: !collapsible
                              ? context.l10n.prompt
                              : mainCollapsed
                              ? context.l10n.expandPrompt
                              : context.l10n.collapsePrompt,
                          onTap: collapsible
                              ? () {
                                  ref
                                      .read(editorSessionsProvider)
                                      .flushPending();
                                  toggleMain();
                                }
                              : null,
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 40),
                        child: header,
                      ),
                    ],
                  )
                : header,
          ),
          // token 用量进度条
          if (!desktop)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 2),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: ratio, end: ratio),
                  duration: Motion.medium,
                  builder: (_, v, _) => LinearProgressIndicator(
                    value: v,
                    minHeight: 3,
                    backgroundColor: scheme.surfaceContainerHighest,
                    color: over ? scheme.error : scheme.primary,
                  ),
                ),
              ),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (desktop && sections.isEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Visibility(
                        visible: !mainCollapsed,
                        maintainState: true,
                        child: const DesktopPromptCard(),
                      ),
                      if (mainCollapsed)
                        InkWell(
                          onTap: toggleMain,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                CollapsedPromptPreview(
                                  links: state.promptFoldLinks,
                                  key: const ValueKey(
                                    'collapsed-main-positive',
                                  ),
                                  draft: pickEditorText(
                                    state.promptRaw,
                                    state.prompt,
                                  ),
                                  emptyText: context.l10n.tapExpandPrompt,
                                  maxLines: 2,
                                  style: context.texts.bodyMedium,
                                ),
                                if (!state.params.isNaiMedium &&
                                    state.negativePrompt.isNotEmpty)
                                  CollapsedPromptPreview(
                                    links: state.promptFoldLinks,
                                    key: const ValueKey(
                                      'collapsed-main-negative',
                                    ),
                                    draft: pickEditorText(
                                      state.negativePromptRaw,
                                      state.negativePrompt,
                                    ),
                                    maxLines: 1,
                                    style: context.texts.bodySmall!.copyWith(
                                      color: scheme.error,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                )
              else if (sections.isEmpty)
                // 正面:段落预览
                InkWell(
                  onTap: () => _openEditor(context, positive: true),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(15, 12, 15, 10),
                    child: Text(
                      state.prompt.isEmpty
                          ? context.l10n.tapToEditPositive
                          : state.prompt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.bodyLarge!.copyWith(
                        height: 1.5,
                        color: state.prompt.isEmpty
                            ? scheme.outline
                            : scheme.onSurface,
                      ),
                    ),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: _SectionRows(
                    selecting: selecting,
                    picked: _picked,
                    onToggle: _togglePick,
                    onEnterSelect: _enterSelect,
                  ),
                ),
              // 负面:块标 + 单行(+N)+ 独立计数
              if (!desktop && !state.params.isNaiMedium)
                InkWell(
                  onTap: () => _openEditor(context, positive: false),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(15, 6, 15, 14),
                    child: Row(
                      children: [
                        Icon(Icons.block, size: 17, color: scheme.error),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            switch (negativePreview(state.negativePrompt)) {
                              '' => context.l10n.tapToEditNegative,
                              final s => s,
                            },
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.bodyMedium!.copyWith(
                              color: scheme.error,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${mobileTokens(positive: false)}',
                          style: mono(
                            context,
                            size: 12,
                            weight: FontWeight.w500,
                          ).copyWith(color: scheme.outline),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    return desktop ? PromptReorderBoundary(child: card) : card;
  }

  /// 多选态的卡头:左边退出 + 已选几格,右边停用 / 删除 / 存到灵感库 / 合并,
  /// 还是卡头那排圆钮。合并至少勾两格,存要勾的格里有不空的;用不了的灰着。
  Widget _selectHeader(
    BuildContext context,
    List<PromptSection> sections,
    String mainPrompt,
    double size,
  ) {
    final scheme = context.scheme;
    final notifier = ref.read(generateProvider.notifier);
    final picked = [
      for (final s in sections)
        if (_picked.contains(s.id)) s,
    ];
    final anyOn = picked.any((s) => s.enabled);
    final canMerge = picked.length >= 2;
    final canSave = picked.any(
      (s) => sectionSaveText(s, mainPrompt).positive.isNotEmpty,
    );
    final actions = <Widget>[
      RoundIconBtn(
        Icons.power_settings_new,
        size: size,
        tooltip: picked.isEmpty || anyOn
            ? context.l10n.disable
            : context.l10n.enable,
        color: picked.isEmpty ? scheme.outline : scheme.primary,
        onTap: picked.isEmpty
            ? null
            : () {
                ref.read(editorSessionsProvider).flushPending();
                notifier.setSectionsEnabled({
                  for (final s in picked) s.id,
                }, !anyOn);
              },
      ),
      RoundIconBtn(
        Icons.delete_outline,
        size: size,
        tooltip: context.l10n.delete,
        color: picked.isEmpty ? scheme.outline : scheme.error,
        onTap: picked.isEmpty ? null : () => _deletePicked(context, picked),
      ),
      RoundIconBtn(
        Icons.save_outlined,
        size: size,
        tooltip: context.l10n.saveToInspiration,
        color: canSave ? scheme.primary : scheme.outline,
        onTap: canSave ? _savePicked : null,
      ),
      // 合并是这一栏的正事:勾够两格就填主色
      Tooltip(
        message: context.l10n.merge,
        child: Material(
          color: canMerge ? scheme.primary : scheme.surfaceContainerHigh,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: canMerge ? () => _mergePicked(context, picked) : null,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(
                Icons.call_merge,
                size: 20,
                color: canMerge ? scheme.onPrimary : scheme.outline,
              ),
            ),
          ),
        ),
      ),
    ];
    final desktop = ref.watch(desktopModeProvider);
    return Row(
      children: [
        RoundIconBtn(
          Icons.close,
          size: size,
          tooltip: context.l10n.exitMultiSelect,
          color: scheme.onSurfaceVariant,
          onTap: _exitSelect,
        ),
        const SizedBox(width: 9),
        Text(
          context.l10n.selectedCount(picked.length),
          style: context.texts.bodyLarge!.copyWith(fontWeight: FontWeight.w600),
        ),
        if (desktop) ...[
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: actions,
            ),
          ),
        ] else ...[
          const Spacer(),
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            actions[i],
          ],
        ],
      ],
    );
  }

  /// 删掉勾的几格,提示条给撤销:整列分区放回,勾了主体还把它的正向放回,
  /// 还给删除时那张画布。
  void _deletePicked(BuildContext context, List<PromptSection> rows) {
    ref.read(editorSessionsProvider).flushPending();
    final s = ref.read(generateProvider);
    final old = (
      prompt: s.prompt,
      raw: s.promptRaw,
      links: s.promptFoldLinks,
      sections: s.sections,
    );
    final canvases = ref.read(canvasWorkspaceProvider.notifier);
    final canvasId = ref.read(canvasWorkspaceProvider).activeId;
    ref.read(generateProvider.notifier).removeSections({
      for (final s in rows) s.id,
    });
    _exitSelect();
    hintSnack(
      context,
      context.l10n.sectionsDeleted(rows.length),
      icon: Icons.delete_outline,
      actionLabel: context.l10n.undo,
      onAction: () => canvases.updatePrompts(
        canvasId,
        (p) => p.copyWith(
          prompt: old.prompt,
          promptRaw: old.raw,
          promptFoldLinks: old.links,
          sections: old.sections,
        ),
      ),
    );
  }

  /// 合并勾的几格(见 mergeSectionsIn),提示条给撤销:主体的词和整列分区放回。
  void _mergePicked(BuildContext context, List<PromptSection> rows) {
    ref.read(editorSessionsProvider).flushPending();
    final s = ref.read(generateProvider);
    final old = (
      prompt: s.prompt,
      raw: s.promptRaw,
      neg: s.negativePrompt,
      negRaw: s.negativePromptRaw,
      links: s.promptFoldLinks,
      sections: s.sections,
    );
    final canvases = ref.read(canvasWorkspaceProvider.notifier);
    final canvasId = ref.read(canvasWorkspaceProvider).activeId;
    final into = ref.read(generateProvider.notifier).mergeSections({
      for (final x in rows) x.id,
    });
    if (into == null) return;
    _exitSelect();
    hintSnack(
      context,
      context.l10n.mergedInto(promptSectionName(context.l10n, into)),
      icon: Icons.call_merge,
      actionLabel: context.l10n.undo,
      onAction: () => canvases.updatePrompts(
        canvasId,
        (p) => p.copyWith(
          prompt: old.prompt,
          promptRaw: old.raw,
          promptFoldLinks: old.links,
          negativePrompt: old.neg,
          negativePromptRaw: old.negRaw,
          sections: old.sections,
        ),
      ),
    );
  }

  /// 按画布中的顺序保存。取消选择保存方式时保留勾选。
  Future<void> _savePicked() async {
    ref.read(editorSessionsProvider).flushPending();
    final current = ref.read(generateProvider);
    final sources = withMainRow(
      current.sections,
      current.prompt,
    ).where((s) => _picked.contains(s.id)).toList();
    if (sources.isEmpty) return;
    if (await saveSectionsToLibrary(ref, sources) && mounted) {
      _exitSelect();
    }
  }

  void _openEditor(BuildContext context, {required bool positive}) {
    Navigator.of(context).push(sharedAxisRoute(EditorPage(positive: positive)));
  }

  /// 清空:主体的正向清空,分区整列清掉,主体的负面留着。撤销条挂几秒,
  /// 期间切了画布也要还给清空的那张。
  void _clearPositive(BuildContext context, WidgetRef ref) {
    ref.read(editorSessionsProvider).flushPending();
    final s = ref.read(generateProvider);
    final old = (
      prompt: s.prompt,
      raw: s.promptRaw,
      links: s.promptFoldLinks,
      sections: s.sections,
    );
    if (old.prompt.isEmpty && old.sections.isEmpty) return;
    final canvases = ref.read(canvasWorkspaceProvider.notifier);
    final canvasId = ref.read(canvasWorkspaceProvider).activeId;
    ref.read(generateProvider.notifier).clearPositive();
    final oldIds = {for (final x in old.sections) x.id};
    hintSnack(
      context,
      old.sections.isEmpty
          ? context.l10n.clearedPositivePrompt
          : context.l10n.clearedPromptAndSections,
      icon: Icons.delete_sweep_outlined,
      actionLabel: context.l10n.undo,
      onAction: () => canvases.updatePrompts(
        canvasId,
        (p) => p.copyWith(
          prompt: old.prompt,
          promptRaw: old.raw,
          promptFoldLinks: old.links,
          // 分区原样放回;撤销条挂着这几秒里新加的格子接在后面
          sections: old.sections.isEmpty
              ? null
              : normalizeSections([
                  ...old.sections,
                  for (final x in p.sections)
                    if (!x.isMain && !oldIds.contains(x.id)) x,
                ]),
        ),
      ),
    );
  }
}

/// 分区正文：桌面拖动卡头排序、单击空白折叠；移动布局保留长按多选与把手。
class _SectionRows extends ConsumerWidget {
  const _SectionRows({
    required this.selecting,
    required this.picked,
    required this.onToggle,
    required this.onEnterSelect,
  });

  final bool selecting;
  final Set<String> picked;
  final ValueChanged<String> onToggle;

  final ValueChanged<String> onEnterSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(generateProvider);
    final notifier = ref.read(generateProvider.notifier);
    final tok = ref.watch(naiTokenizerProvider).value;
    final sections = withMainRow(state.sections, state.prompt);
    final desktop = ref.watch(desktopModeProvider);
    final canvasId = desktop
        ? ref.watch(canvasWorkspaceProvider.select((w) => w.activeId))
        : null;
    var k = 0; // 非主体分区的序号,改名留空时的默认名用
    return ReorderableListView(
      // Copies share section IDs; a canvas switch must cancel the old drag.
      key: desktop ? ValueKey(('sections', canvasId)) : null,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      // Desktop headers reorder directly; mobile keeps its selection handles.
      buildDefaultDragHandles: false,
      proxyDecorator: desktop ? desktopPromptDragProxy : _rowDragProxy,
      onReorderStart: (index) {
        ref.read(editorSessionsProvider).flushPending();
        // A focused text field can leave its selection overlay behind when
        // the card moves to the drag overlay. Finish editing before moving it.
        if (ref.read(desktopModeProvider)) {
          FocusManager.instance.primaryFocus?.unfocus();
        }
        dragStartHaptic(index);
      },
      onReorderEnd: dragEndHaptic,
      onReorderItem: (oldIndex, newIndex) {
        if (desktop && ref.read(canvasWorkspaceProvider).activeId != canvasId) {
          return;
        }
        notifier.reorderSections(oldIndex, newIndex);
      },
      children: [
        for (final (i, s) in sections.indexed)
          _SectionRow(
            key: ValueKey('sec${s.id}'),
            index: i,
            section: s,
            fallbackName: s.isMain
                ? '主体'
                : s.artist
                ? '画风'
                : '分区 ${++k}',
            draft: s.isMain
                ? pickEditorText(state.promptRaw, state.prompt)
                : pickEditorText(s.positiveRaw, s.positive),
            tokens: totalPromptTokens(
              tok,
              main: s.isMain ? state.prompt : s.positive,
            ),
            negTokens: state.params.isNaiMedium
                ? null
                : totalPromptTokens(
                    tok,
                    main: s.isMain ? state.negativePrompt : s.negative,
                  ),
            selecting: selecting,
            picked: picked.contains(s.id),
            onToggle: () => onToggle(s.id),
            onEnterSelect: () => onEnterSelect(s.id),
          ),
      ],
    );
  }
}

/// 拖起来的那一行垫一层底色,不然半透明地叠在别的行上。
Widget _rowDragProxy(Widget child, int index, Animation<double> animation) =>
    AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = Curves.easeOut.transform(animation.value);
        return Transform.scale(
          scale: 1 + .03 * t,
          child: Material(
            color: context.scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        );
      },
    );

class _SectionRow extends ConsumerStatefulWidget {
  const _SectionRow({
    super.key,
    required this.index,
    required this.section,
    required this.fallbackName,
    required this.draft,
    required this.tokens,
    required this.negTokens,
    this.selecting = false,
    this.picked = false,
    this.onToggle,
    this.onEnterSelect,
  });

  /// 多选态：点行／点名字都是勾选；桌面仍可从卡头排序。
  final bool selecting;
  final bool picked;
  final VoidCallback? onToggle;

  /// 在列表里的位置(拖动排序用)。
  final int index;

  final VoidCallback? onEnterSelect;

  final PromptSection section;

  /// 改名留空时回落的名字。
  final String fallbackName;

  /// 这一格的编辑器草稿(折叠在预览里显示成名字)。
  final String draft;
  final int tokens;
  final int? negTokens;

  @override
  ConsumerState<_SectionRow> createState() => _SectionRowState();
}

class _SectionRowState extends ConsumerState<_SectionRow> {
  final _editorHeaderKey = GlobalKey();
  int get index => widget.index;
  PromptSection get section => widget.section;
  String get fallbackName => widget.fallbackName;
  String get draft => widget.draft;
  int get tokens => widget.tokens;
  int? get negTokens => widget.negTokens;
  bool get selecting => widget.selecting;
  bool get picked => widget.picked;
  VoidCallback? get onToggle => widget.onToggle;
  VoidCallback? get onEnterSelect => selecting ? null : widget.onEnterSelect;

  @override
  Widget build(BuildContext context) {
    final notifier = ref.read(generateProvider.notifier);
    final scheme = context.scheme;
    final s = section;
    final limit = ref.watch(
      generateProvider.select((g) => tokenLimitOf(g.params.model)),
    );
    final links = s.isMain
        ? ref.watch(generateProvider.select((g) => g.promptFoldLinks))
        : s.foldLinks;
    final collapsible = ref.watch(
      themeSettingsProvider.select((t) => t.collapsiblePromptCards),
    );
    if (ref.watch(desktopModeProvider)) {
      final cardKey = 'section/${s.id}';
      final collapsed =
          collapsible && ref.watch(promptCardCollapsedProvider(cardKey));
      final canvasId = ref.watch(
        canvasWorkspaceProvider.select((w) => w.activeId),
      );
      final canvases = ref.read(canvasWorkspaceProvider.notifier);
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Opacity(
          opacity: promptCardOpacity(s.enabled),
          child: Material(
            color: scheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                color: selecting && picked
                    ? scheme.primary
                    : scheme.outlineVariant,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              // Feedback belongs to the controls, not the whole embedded editor.
              // Selection remains visible through the checkbox and card border.
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              splashFactory: NoSplash.splashFactory,
              canRequestFocus: false,
              onTap: selecting ? onToggle : null,
              onSecondaryTap: selecting ? onToggle : null,
              child: Column(
                children: [
                  Padding(
                    key: _editorHeaderKey,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        if (selecting)
                          Checkbox(
                            key: ValueKey('prompt-section-pick-${s.id}'),
                            value: picked,
                            onChanged: (_) => onToggle?.call(),
                            visualDensity: VisualDensity.compact,
                          ),
                        Expanded(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 40),
                            child: Stack(
                              alignment: Alignment.centerLeft,
                              children: [
                                Positioned.fill(
                                  child: PromptHeaderTarget(
                                    identifier: 'prompt-section-header-${s.id}',
                                    label: selecting
                                        ? context.l10n.selectSection
                                        : !collapsible
                                        ? context.l10n.sectionPrompt
                                        : collapsed
                                        ? context.l10n.expandSectionPrompt
                                        : context.l10n.collapseSectionPrompt,
                                    reorderIndex: index,
                                    onEnterSelect: onEnterSelect,
                                    onTap: selecting
                                        ? onToggle
                                        : collapsible
                                        ? () {
                                            ref
                                                .read(editorSessionsProvider)
                                                .flushPending();
                                            canvases.togglePromptCard(cardKey);
                                          }
                                        : null,
                                    child: !selecting && collapsible
                                        ? Align(
                                            alignment: Alignment.centerRight,
                                            child: Icon(
                                              collapsed
                                                  ? Icons.chevron_right
                                                  : Icons.expand_more,
                                              size: 16,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                                Padding(
                                  padding: EdgeInsets.only(
                                    right: !selecting && collapsible ? 18 : 4,
                                  ),
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: Wrap(
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 4,
                                      runSpacing: 2,
                                      children: [
                                        PromptInlineName(
                                          identifier:
                                              'prompt-section-name-${s.id}',
                                          identity: (canvasId, s.id),
                                          reorderIndex: index,
                                          name: promptSectionName(
                                            context.l10n,
                                            s,
                                          ),
                                          fallbackName: fallbackName,
                                          onSelect: selecting ? onToggle : null,
                                          onEnterSelect: onEnterSelect,
                                          labelMaxWidth: 120,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 5,
                                          ),
                                          style: context.texts.labelMedium!
                                              .copyWith(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: s.enabled
                                                    ? scheme.onSurface
                                                    : scheme.outline,
                                              ),
                                          onRename: (name) => canvases
                                              .updatePrompts(canvasId, (p) {
                                                final rows = withMainRow(
                                                  p.sections,
                                                  p.prompt,
                                                );
                                                if (!rows.any(
                                                  (row) => row.id == s.id,
                                                )) {
                                                  return p;
                                                }
                                                return p.copyWith(
                                                  sections: normalizeSections([
                                                    for (final row in rows)
                                                      if (row.id == s.id)
                                                        row.copyWith(name: name)
                                                      else
                                                        row,
                                                  ]),
                                                );
                                              }),
                                        ),
                                        if (!s.enabled)
                                          const IgnorePointer(
                                            child: _SectionDisabledBadge(),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (!selecting) ...[
                          PromptFullscreenButton(
                            key: ValueKey('prompt-fullscreen-${s.id}'),
                            sectionId: s.isMain ? null : s.id,
                          ),
                          IconButton(
                            constraints: const BoxConstraints.tightFor(
                              width: 28,
                              height: 32,
                            ),
                            padding: EdgeInsets.zero,
                            tooltip: s.enabled
                                ? context.l10n.disableSection
                                : context.l10n.enableSection,
                            onPressed: () {
                              ref.read(editorSessionsProvider).flushPending();
                              notifier.updateSection(s.id, enabled: !s.enabled);
                            },
                            icon: Icon(
                              Icons.power_settings_new,
                              size: 18,
                              color: s.enabled
                                  ? scheme.primary
                                  : scheme.outline,
                            ),
                          ),
                          IconButton(
                            constraints: const BoxConstraints.tightFor(
                              width: 28,
                              height: 32,
                            ),
                            padding: EdgeInsets.zero,
                            tooltip: context.l10n.deleteSection,
                            onPressed: () => _remove(context, ref),
                            icon: Icon(
                              Icons.delete_outline,
                              size: 18,
                              color: scheme.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Visibility(
                    visible: !selecting && !collapsed,
                    maintainState: true,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                      child: Column(
                        children: [
                          Divider(
                            height: 1,
                            color: scheme.outlineVariant.withValues(alpha: .6),
                          ),
                          DesktopPromptCard(
                            key: ValueKey('desktop-section-editor-${s.id}'),
                            scrollAnchor: _editorHeaderKey,
                            sectionId: s.isMain ? null : s.id,
                            framed: false,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (selecting || collapsed)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onSecondaryTap: onEnterSelect,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: CollapsedPromptPreview(
                                links: links,
                                key: ValueKey('collapsed-section-${s.id}'),
                                draft: draft,
                                enabled: s.enabled,
                                style: context.texts.bodyMedium!.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            PromptTokenCounts(
                              limit: limit,
                              positive: tokens,
                              negative: negTokens,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // 停用只弱化内容,操作按钮保持可用(同角色卡)
    final on = s.enabled;
    // 与角色卡的开关 / 删除同一尺寸(窄屏同样收到 32)
    final btnSize = MediaQuery.sizeOf(context).width < 350 ? 32.0 : 36.0;
    return InkWell(
      onLongPress: onEnterSelect,
      onTap: selecting
          ? onToggle
          : () => Navigator.of(context).push(
              sharedAxisRoute(
                EditorPage(positive: true, sectionId: s.isMain ? null : s.id),
              ),
            ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(selecting ? 0 : 15, 4, 13, 4),
        child: Row(
          children: [
            if (selecting)
              // 按下就能拖;把手连同左边距一起算,图标和卡头的退出钮对齐
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 0, 8, 0),
                  child: SizedBox(
                    width: 24,
                    height: btnSize,
                    child: Icon(
                      Icons.drag_indicator,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _NameChip(
                  name: promptSectionName(context.l10n, s),
                  enabled: on,
                  onTap: selecting
                      ? onToggle!
                      : () => _rename(context, notifier),
                ),
                if (!on) const _SectionDisabledBadge(),
              ],
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Preview(draft: draft, enabled: on, links: links),
            ),
            const SizedBox(width: 8),
            PromptTokenCounts(
              limit: limit,
              positive: tokens,
              negative: negTokens,
            ),
            const SizedBox(width: 6),
            if (selecting)
              // 勾选圈放在删除钮那一格,和卡头最右那颗对齐
              SizedBox(
                width: btnSize,
                height: btnSize,
                child: Center(child: _PickDot(picked: picked)),
              )
            else ...[
              RoundIconBtn(
                Icons.power_settings_new,
                size: btnSize,
                color: on ? scheme.primary : scheme.outline,
                tooltip: on
                    ? context.l10n.disableKeepConfig
                    : context.l10n.enable,
                onTap: () => notifier.updateSection(s.id, enabled: !on),
              ),
              const SizedBox(width: 6),
              RoundIconBtn(
                Icons.delete_outline,
                size: btnSize,
                color: scheme.error,
                tooltip: context.l10n.deleteSection,
                onTap: () => _remove(context, ref),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 点名字改名,同角色卡:留空 = 回到默认名。默认名存原文,框里显示译名。
  Future<void> _rename(BuildContext context, GenerateNotifier notifier) async {
    final l = context.l10n;
    final shown = promptSectionName(l, section);
    var draft = shown;
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.rename),
        content: TextFormField(
          initialValue: draft,
          onChanged: (value) => draft = value,
          autofocus: true,
          decoration: InputDecoration(
            isDense: true,
            hintText: sectionDisplayName(l, fallbackName),
          ),
          onFieldSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft),
            child: Text(l.save),
          ),
        ],
      ),
    );
    if (name == null) return; // 取消
    final trimmed = name.trim();
    if (trimmed.isNotEmpty && trimmed == shown) return;
    notifier.updateSection(
      section.id,
      name: trimmed.isEmpty ? fallbackName : trimmed,
    );
  }

  /// 直接删,不弹确认;提示条给撤销,还回删除时那张画布的原位。删的是主体:
  /// 它的正向一并清空,撤销连正向一起放回。
  void _remove(BuildContext context, WidgetRef ref) {
    ref.read(editorSessionsProvider).flushPending();
    final canvases = ref.read(canvasWorkspaceProvider.notifier);
    final canvasId = ref.read(canvasWorkspaceProvider).activeId;
    final s = ref.read(generateProvider);
    final old = (prompt: s.prompt, raw: s.promptRaw, links: s.promptFoldLinks);
    final r = ref.read(generateProvider.notifier).removeSection(section.id);
    if (r == null) return;
    hintSnack(
      context,
      context.l10n.deletedNamed(promptSectionName(context.l10n, r.section)),
      icon: Icons.delete_outline,
      actionLabel: context.l10n.undo,
      onAction: () => canvases.updatePrompts(
        canvasId,
        (p) => p.sections.any((x) => x.id == r.section.id)
            ? p
            : p.copyWith(
                prompt: r.section.isMain ? old.prompt : null,
                promptRaw: r.section.isMain ? old.raw : null,
                promptFoldLinks: r.section.isMain ? old.links : null,
                sections: restoreSection(
                  p.sections,
                  r.section,
                  r.index,
                  main: r.main,
                ),
              ),
      ),
    );
  }
}

/// 多选态行尾的勾选圈。
class _PickDot extends StatelessWidget {
  const _PickDot({required this.picked});

  final bool picked;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return AnimatedContainer(
      duration: Motion.fast,
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: picked ? scheme.primary : Colors.transparent,
        border: picked ? null : Border.all(color: scheme.outline, width: 1.5),
      ),
      child: picked
          ? Icon(Icons.check, size: 16, color: scheme.onPrimary)
          : null,
    );
  }
}

/// 分区名:桌面为无底色标题,移动端保留填色小签;停用时弱化。点它改名。
class _SectionDisabledBadge extends StatelessWidget {
  const _SectionDisabledBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: Text(
          context.l10n.desktopDisabledLabel,
          style: context.texts.labelSmall?.copyWith(color: scheme.onSurface),
        ),
      ),
    );
  }
}

class _NameChip extends StatelessWidget {
  const _NameChip({
    required this.name,
    required this.enabled,
    required this.onTap,
  });

  final String name;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return Material(
      color: !enabled ? Colors.transparent : scheme.primaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: enabled
            ? BorderSide.none
            : BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 76),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.labelMedium!.copyWith(
                fontWeight: FontWeight.w600,
                color: !enabled ? scheme.outline : scheme.onPrimaryContainer,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一行预览:折叠(画师串等)显示成它的名字,其余照定稿写法。
class _Preview extends StatelessWidget {
  const _Preview({
    required this.draft,
    required this.enabled,
    required this.links,
  });

  final List<PromptFoldLink> links;

  final String draft;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    // 停用:字灰掉再加一道删除线,一眼看出这一格不进载荷
    final style = context.texts.bodyMedium!.copyWith(
      color: enabled ? scheme.onSurfaceVariant : scheme.outline,
      decoration: enabled ? null : TextDecoration.lineThrough,
      decorationColor: scheme.outline,
    );
    final disabledFolds = <String>{};
    final pieces = previewPieces(draft, disabledFolds: disabledFolds);
    final icons = foldIconsOf(links);
    if (pieces.isEmpty) {
      return Text(
        context.l10n.tapToEdit,
        maxLines: 1,
        style: context.texts.bodyMedium!.copyWith(color: scheme.outline),
      );
    }
    final spans = <InlineSpan>[];
    for (var i = 0; i < pieces.length; i++) {
      final p = pieces[i];
      if (i > 0) {
        // 折叠签之间空一格就够,纯文本之间照写逗号
        final pill = p.fold || pieces[i - 1].fold;
        spans.add(TextSpan(text: pill ? ' ' : ', '));
      }
      spans.add(
        p.fold
            ? WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text.rich(
                    foldLabelSpan(p.text, icons[p.text]),
                    style: context.texts.labelMedium!.copyWith(
                      color: disabledFolds.contains(p.text)
                          ? scheme.outline
                          : style.color,
                      decoration: disabledFolds.contains(p.text)
                          ? TextDecoration.lineThrough
                          : style.decoration,
                      decorationColor: style.decorationColor,
                    ),
                  ),
                ),
              )
            : TextSpan(text: p.text),
      );
    }
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

/// 预览片段:折叠只取名字,折叠之间的文字取定稿(禁用词剔掉)。
List<({String text, bool fold})> previewPieces(
  String draft, {
  Set<String>? disabledFolds,
}) {
  String clean(String s) =>
      outputOf(s).replaceAll(RegExp(r'^[,，\s]+|[,，\s]+$'), '');
  final out = <({String text, bool fold})>[];
  var at = 0;
  for (final f in parseFolds(draft)) {
    if (disabledFolds != null &&
        foldBodyDisabled(draft.substring(f.bodyStart, f.bodyEnd))) {
      disabledFolds.add(f.name.trim());
    }
    final before = clean(draft.substring(at, f.start));
    if (before.isNotEmpty) out.add((text: before, fold: false));
    if (f.name.trim().isNotEmpty) out.add((text: f.name.trim(), fold: true));
    at = f.end;
  }
  final rest = clean(draft.substring(at));
  if (rest.isNotEmpty) out.add((text: rest, fold: false));
  return out;
}

/// 负面预览:前 3 个 tag + "+N" 溢出提示;没写返回空串。提示词卡与角色卡共用。
String negativePreview(String neg) {
  final tags = neg
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  if (tags.isEmpty) return '';
  final shown = tags.take(3).join(', ');
  final extra = tags.length - 3;
  return extra > 0 ? '$shown +$extra' : shown;
}
