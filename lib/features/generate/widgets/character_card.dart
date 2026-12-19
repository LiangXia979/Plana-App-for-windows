import '../display_names.dart';
import '../../../l10n/l10n.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/net/remote_image.dart';
import '../../../core/platform/desktop.dart';
import '../../../core/theme/theme_settings.dart';
import '../../../core/util/nai_tokenizer.dart';
import '../../editor/editor_page.dart';
import '../../editor/editor_state.dart' show editorSessionsProvider;
import '../../editor/editor_models.dart' show pickEditorText;
import 'collapsed_prompt_preview.dart';
import '../../inspiration/widgets/char_pick_sheet.dart';
import '../../inspiration/character_library_cover.dart';
import '../../inspiration/widgets/tag_card.dart' show TagCardPreview;
import '../../inspiration/tag_models.dart' show TagCategory, tagCategoryDef;
import '../canvas_state.dart';
import '../char_position.dart';
import '../generate_state.dart';
import '../models.dart';
import 'common.dart';
import 'position_grid_dialog.dart';
import 'section_card.dart';
import 'desktop_prompt_card.dart';
import 'prompt_token_counts.dart';
import 'prompt_card.dart' show negativePreview;
import 'reference_image_preview.dart';
import 'prompt_inline_name.dart';
import 'prompt_header_target.dart';
import 'prompt_reorder_scroll.dart';

String _displayName(String name) =>
    name.characters.length <= 10 ? name : '${name.characters.take(10)}…';

TextStyle _nameStyle(BuildContext context) => context.texts.bodyLarge!.copyWith(
  fontSize: 13,
  fontWeight: FontWeight.w700,
);

double _textWidth(BuildContext context, String value, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: value, style: style),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: Directionality.of(context),
    maxLines: 1,
  )..layout();
  final width = painter.width.ceilToDouble();
  painter.dispose();
  return width;
}

/// 角色面板(定稿版):每个角色一张内嵌圆角小卡。
/// 行 1:电源开关 · 名称(点名字改名,+状态说明)· 站位徽章 · 删除
/// 行 2:提示词单行预览 + token 计数
class CharacterCard extends ConsumerWidget {
  const CharacterCard({super.key, this.reorderIndex});

  final int? reorderIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(generateProvider);
    final notifier = ref.read(generateProvider.notifier);
    final desktop = ref.watch(desktopModeProvider);
    final canvasId = desktop
        ? ref.watch(canvasWorkspaceProvider.select((w) => w.activeId))
        : null;
    final scheme = context.scheme;
    final chars = state.characters;
    var nameWidth = 0.0;
    if (desktop) {
      for (final char in chars) {
        final width =
            _textWidth(
              context,
              _displayName(promptCharacterName(context.l10n, char)),
              _nameStyle(context),
            ) +
            8;
        if (width > nameWidth) nameWidth = width;
      }
    }
    final cap = maxCharactersOf(state.params.model);
    final canAdd = chars.length < cap;
    final actionSize =
        !ref.watch(desktopModeProvider) &&
            MediaQuery.sizeOf(context).width < 350
        ? 32.0
        : 36.0;
    // 读数按**启用**数算:上限管的是进载荷的那几个,停用的不占额度。切模型时
    // 超出的尾巴会自动停用(见 GenerateNotifier._capEnabled),之后还标红就只剩
    // 一种来路 —— 用户在小槽位模型下自己又勾回来了,那确实该红。
    final active = chars.where((c) => c.enabled).length;

    final card = SectionCard(
      icon: Icons.group_outlined,
      title: ref.watch(desktopModeProvider)
          ? context.l10n.characterPrompts
          : context.l10n.characters,
      reorderIndex: reorderIndex,
      badge: CountBadge('$active / $cap', error: active > cap),
      actions: [
        if (desktop && chars.length == 1)
          PromptFullscreenButton(
            key: const ValueKey('character-fullscreen'),
            charId: chars.single.id,
          )
        else if (desktop && chars.length > 1)
          PopupMenuButton<String>(
            key: const ValueKey('character-fullscreen'),
            tooltip: context.l10n.desktopOpenFullScreenPromptEditor,
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.open_in_full, size: 16),
            style: IconButton.styleFrom(
              fixedSize: const Size(26, 32),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            itemBuilder: (_) => [
              for (final (i, c) in chars.indexed)
                PopupMenuItem(
                  value: c.id,
                  child: Text(
                    '${i + 1}. ${promptCharacterName(context.l10n, c)}',
                  ),
                ),
            ],
            onSelected: (id) {
              if (ref.read(canvasWorkspaceProvider).activeId == canvasId &&
                  ref
                      .read(generateProvider)
                      .characters
                      .any((c) => c.id == id)) {
                showDesktopPromptEditor(context, ref, charId: id);
              }
            },
          ),
        if (chars.isNotEmpty)
          RoundIconBtn(
            Icons.delete_sweep_outlined,
            size: actionSize,
            tooltip: context.l10n.clearAllCharacters,
            color: scheme.onSurfaceVariant,
            onTap: () => _confirmClear(context, notifier),
          ),
        if (desktop &&
            ref.watch(
              themeSettingsProvider.select((s) => s.showQuickInspiration),
            ))
          RoundIconBtn(
            Icons.grid_view,
            key: const ValueKey('character-quick-inspiration'),
            size: actionSize,
            tooltip: context.l10n.selectCharacter,
            color: scheme.onSurfaceVariant,
            onTap: canAdd
                ? () async {
                    final picks = await showCharPickSheet(
                      context,
                      max: cap - chars.length,
                    );
                    if (picks == null ||
                        !context.mounted ||
                        ref.read(canvasWorkspaceProvider).activeId !=
                            canvasId) {
                      return;
                    }
                    ref.read(editorSessionsProvider).flushPending();
                    final covers = {
                      for (final p in picks) p.entry.id: p.preview,
                    };
                    final result = notifier.addEntrySections(
                      picks.map((p) => p.entry),
                      plainAsCharacters: true,
                      previewOf: (e) => covers[e.id],
                    );
                    if (result.missing > 0) {
                      hintSnack(
                        context,
                        context.l10n.sceneMissingSlots(result.missing),
                        icon: Icons.block_outlined,
                      );
                    }
                  }
                : null,
          ),
        RoundIconBtn(
          Icons.add,
          size: actionSize,
          tooltip: context.l10n.addCharacter,
          color: canAdd ? null : scheme.outline,
          onTap: canAdd ? notifier.addCharacter : null,
        ),
      ],
      // 没有角色时整卡不可展开(展开体本就是空的),但保留一个静态 chevron 占位,
      // 让空卡卡头与下方各功能卡视觉对齐;箭头不接手势、不旋转、不点开空白。
      expanded: chars.isNotEmpty && state.openPanels.contains(Panel.characters),
      onHeaderTap: chars.isEmpty
          ? null
          : () => notifier.togglePanel(Panel.characters),
      chevronPlaceholder: chars.isEmpty,
      body: chars.isEmpty
          ? null
          // Desktop headers sort immediately; mobile retains long-press drag.
          : ReorderableListView(
              // Duplicated canvases share character IDs. Cancel an old drag
              // when changing canvases instead of reusing it on the new list.
              key: desktop ? ValueKey(('characters', canvasId)) : null,
              buildDefaultDragHandles: !ref.watch(desktopModeProvider),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              proxyDecorator: desktop ? desktopPromptDragProxy : dragProxy,
              onReorderStart: (index) {
                if (ref.read(desktopModeProvider)) {
                  ref.read(editorSessionsProvider).flushPending();
                  // Close text selection overlays before moving the editor.
                  FocusManager.instance.primaryFocus?.unfocus();
                }
                dragStartHaptic(index);
              },
              onReorderEnd: dragEndHaptic,
              onReorderItem: (oldIndex, newIndex) {
                if (desktop &&
                    ref.read(canvasWorkspaceProvider).activeId != canvasId) {
                  return;
                }
                notifier.reorderCharacters(oldIndex, newIndex);
              },
              children: [
                for (var i = 0; i < chars.length; i++)
                  Padding(
                    key: ValueKey('char${chars[i].id}'),
                    padding: EdgeInsets.only(top: i > 0 ? 9 : 0),
                    child: _CharacterTile(
                      char: chars[i],
                      index: i,
                      nameWidth: nameWidth,
                    ),
                  ),
              ],
            ),
    );
    return desktop ? PromptReorderBoundary(child: card) : card;
  }

  Future<void> _confirmClear(
    BuildContext context,
    GenerateNotifier notifier,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.clearAllCharactersQ),
        content: Text(context.l10n.clearAllCharactersBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: context.scheme.error,
              foregroundColor: context.scheme.onError,
            ),
            child: Text(context.l10n.clear),
          ),
        ],
      ),
    );
    if (ok == true) notifier.clearCharacters();
  }
}

class _CharacterTile extends ConsumerStatefulWidget {
  const _CharacterTile({
    required this.char,
    required this.index,
    required this.nameWidth,
  });

  final CharacterPrompt char;
  final double nameWidth;

  /// 行序,只用来算改名留空时回落的默认名。
  final int index;

  @override
  ConsumerState<_CharacterTile> createState() => _CharacterTileState();
}

class _CharacterTileState extends ConsumerState<_CharacterTile> {
  CharacterPrompt get char => widget.char;
  int get index => widget.index;
  String get _cardKey => 'character/${char.id}';
  void _toggleCard() =>
      ref.read(canvasWorkspaceProvider.notifier).togglePromptCard(_cardKey);
  bool _avatarPreviewOpen = false;
  final _nameKey = GlobalKey();
  final _editorHeaderKey = GlobalKey();

  String? get _avatar {
    if (char.avatar?.isNotEmpty == true) return char.avatar;
    if (char.source == null &&
        char.foldLinks.isEmpty &&
        !isUnboundWorkshopCharacter(char)) {
      return null;
    }
    return ref.watch(characterLibraryCoverProvider(char)).value;
  }

  Future<void> _pickAvatar() async {
    final canvas = ref.read(canvasWorkspaceProvider).activeId;
    final id = char.id;
    ref.read(editorSessionsProvider).flushPending();
    final picks = await showCharPickSheet(context);
    if (!mounted ||
        picks == null ||
        picks.isEmpty ||
        ref.read(canvasWorkspaceProvider).activeId != canvas) {
      return;
    }
    final current = ref
        .read(generateProvider)
        .characters
        .where((c) => c.id == id)
        .firstOrNull;
    if (current == null) return;
    final pick = picks.first;
    if ((current.positive.isNotEmpty || current.negative.isNotEmpty) &&
        !await confirmDialog(
          context,
          title: context.l10n.replaceCharacter,
          message: context.l10n.replaceFromInspiration(pick.entry.name),
          confirmLabel: context.l10n.replace,
        )) {
      return;
    }
    if (!mounted || ref.read(canvasWorkspaceProvider).activeId != canvas) {
      return;
    }
    ref
        .read(generateProvider.notifier)
        .replaceCharacterEntry(id, pick.entry, pick.preview);
  }

  Future<void> _previewAvatar(String avatar) async {
    if (_avatarPreviewOpen) return;
    _avatarPreviewOpen = true;
    try {
      await showImageProviderPreview(
        context,
        image: avatar.startsWith('http')
            ? RemoteImageProvider(
                avatar,
                version: RemoteImageStore.versionOf(avatar),
              )
            : FileImage(File(avatar)),
        title: promptCharacterName(context.l10n, char),
        errorMessage: context.l10n.avatarUnavailable,
      );
    } finally {
      _avatarPreviewOpen = false;
    }
  }

  /// 点名字改名。留空 = 回到默认的「角色 N」,N 按当前行序算,与新增时同一口径
  /// (名字本就不是稳定句柄,认人靠 id)。
  ///
  /// 名字只在 app 内显示:载荷里没有这一项,导入也读不回来,所以改名不影响出图,
  /// 也不必跟着图走。
  Future<void> _rename(BuildContext context, GenerateNotifier notifier) async {
    final l = context.l10n;
    final fallback = '角色 ${index + 1}';
    final shown = promptCharacterName(l, char);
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
            // 留空就按默认编号显示
            hintText: characterDisplayName(l, fallback),
          ),
          onFieldSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft),
            child: Text(context.l10n.save),
          ),
        ],
      ),
    );
    if (name == null) return; // 取消
    final trimmed = name.trim();
    if (trimmed.isNotEmpty && trimmed == shown) return;
    notifier.updateCharacter(
      char.id,
      name: trimmed.isEmpty ? fallback : trimmed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final notifier = ref.read(generateProvider.notifier);
    final desktop = ref.watch(desktopModeProvider);
    if (!desktop) return _buildMobile(context, ref);
    final scheme = context.scheme;
    final enabled = char.enabled;
    final collapsible = ref.watch(
      themeSettingsProvider.select((t) => t.collapsiblePromptCards),
    );
    final compact =
        collapsible && ref.watch(promptCardCollapsedProvider(_cardKey));
    // 只有站位徽章的写法跟模型走(见下),select 一下别让整张卡跟着全局状态重建。
    final isV5 = ref.watch(
      generateProvider.select((s) => isNai5Model(s.params.model)),
    );
    // AUTO 是整张图的档(官方 AI's Choice = use_coords false),不是这张卡的属性:
    // 坐标一直在,只是模型不理会。同样 select 一下,别让整张卡跟着全局重建。
    final autoPos = ref.watch(
      generateProvider.select((s) => !s.params.useCoords),
    );

    return Opacity(
      opacity: promptCardOpacity(enabled),
      child: Material(
        color: desktop ? scheme.surface : scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: desktop
              ? BorderSide(color: scheme.outlineVariant)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: desktop
              ? null
              : () => Navigator.of(context).push(
                  sharedAxisRoute(EditorPage(positive: true, charId: char.id)),
                ),
          child: Padding(
            // 上边距保持 10:行 1 高度由那枚删除按钮(40)定死,加了也只是把
            // 开关和名字整体往下推。加高的是下边距,见行 2 那里。
            padding: desktop
                ? const EdgeInsets.all(12)
                : const EdgeInsets.fromLTRB(12, 10, 8, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KeyedSubtree(
                  key: _editorHeaderKey,
                  child: _header(
                    context,
                    ref,
                    notifier,
                    autoPos: autoPos,
                    isV5: isV5,
                    compact: compact,
                    collapsible: collapsible,
                  ),
                ),
                if (compact)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: InkWell(
                      onTap: _toggleCard,
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                CollapsedPromptPreview(
                                  links: char.foldLinks,
                                  key: ValueKey(
                                    'collapsed-character-${char.id}-positive',
                                  ),
                                  draft: pickEditorText(
                                    char.positiveRaw,
                                    char.positive,
                                  ),
                                  emptyText: context.l10n.tapExpandPrompt,
                                  enabled: enabled,
                                  maxLines: 2,
                                  style: context.texts.bodyMedium,
                                ),
                                if (!ref.watch(
                                      generateProvider.select(
                                        (s) => s.params.isNaiMedium,
                                      ),
                                    ) &&
                                    char.negative.isNotEmpty)
                                  CollapsedPromptPreview(
                                    links: char.foldLinks,
                                    key: ValueKey(
                                      'collapsed-character-${char.id}-negative',
                                    ),
                                    draft: pickEditorText(
                                      char.negativeRaw,
                                      char.negative,
                                    ),
                                    enabled: enabled,
                                    maxLines: 1,
                                    style: context.texts.bodySmall!.copyWith(
                                      color: scheme.error,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          PromptTokenCounts(
                            limit: ref.watch(
                              generateProvider.select(
                                (s) => tokenLimitOf(s.params.model),
                              ),
                            ),
                            positive: totalPromptTokens(
                              ref.watch(naiTokenizerProvider).value,
                              main: char.positive,
                            ),
                            negative:
                                ref.watch(
                                  generateProvider.select(
                                    (s) => s.params.isNaiMedium,
                                  ),
                                )
                                ? null
                                : totalPromptTokens(
                                    ref.watch(naiTokenizerProvider).value,
                                    main: char.negative,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Visibility(
                  visible: !compact,
                  maintainState: true,
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      Divider(
                        height: 16,
                        color: scheme.outlineVariant.withValues(alpha: .6),
                      ),
                      DesktopPromptCard(
                        key: ValueKey(char.id),
                        scrollAnchor: _editorHeaderKey,
                        charId: char.id,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Let the action group move below the name rather than wrapping position
  /// labels or squeezing all useful name text out of a narrow sidebar.
  Widget _header(
    BuildContext context,
    WidgetRef ref,
    GenerateNotifier notifier, {
    required bool autoPos,
    required bool isV5,
    required bool compact,
    required bool collapsible,
  }) {
    final scheme = context.scheme;
    final enabled = char.enabled;
    final id = char.id;
    final canvasId = ref.watch(
      canvasWorkspaceProvider.select((w) => w.activeId),
    );
    final canvases = ref.read(canvasWorkspaceProvider.notifier);
    final position = autoPos
        ? 'AUTO'
        : positionChipLabel(char.position, grid: !isV5);
    final positionWidth = _textWidth(
      context,
      position,
      mono(context, size: 12, weight: FontWeight.w700),
    ).clamp(36.0, double.infinity);
    final statusWidth = enabled
        ? 0.0
        : 4 +
              _textWidth(
                context,
                context.l10n.desktopDisabled,
                context.texts.labelSmall!,
              );
    // Reserve empty space after the name in either layout for click/drag.
    const emptyWidth = 12.0;
    final leadingWidth =
        34 + 5 + 38 + widget.nameWidth + statusWidth + emptyWidth;
    final actionsWidth = 16 + 15 + 5 + positionWidth + 2 + 30;
    final requiredWidth = leadingWidth + 8 + actionsWidth;
    final avatar = _avatar;
    final quick = ref.watch(
      themeSettingsProvider.select((s) => s.showQuickInspiration),
    );
    final leading = Row(
      children: [
        Tooltip(
          message: quick
              ? (avatar == null
                    ? context.l10n.selectCharacter
                    : context.l10n.quickAvatarHint)
              : (avatar == null ? '' : context.l10n.desktopImagePreview),
          child: InkWell(
            key: ValueKey('character-avatar-${char.id}'),
            onTap: avatar == null
                ? (quick ? _pickAvatar : null)
                : () => _previewAvatar(avatar),
            onSecondaryTap: quick && avatar != null ? _pickAvatar : null,
            borderRadius: BorderRadius.circular(8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 34,
                height: 34,
                child: TagCardPreview(
                  url: avatar,
                  name: char.name,
                  decodeWidth: 34,
                  alignment: Alignment.topCenter,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 5),
        // 电源开关(裸图标)
        IconButton(
          onPressed: () => notifier.updateCharacter(char.id, enabled: !enabled),
          icon: Icon(
            Icons.power_settings_new,
            size: 24,
            color: enabled ? scheme.primary : scheme.outline,
          ),
          // 与参考图那枚同款:字号 + 启用时的主色底托(见 RefEnableToggle)
          style: IconButton.styleFrom(
            backgroundColor: enabled
                ? scheme.primary.withValues(alpha: .12)
                : Colors.transparent,
          ),
          tooltip: enabled
              ? context.l10n.disableKeepConfig
              : context.l10n.enable,
          visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
        ),
        // 名称 + 状态说明:占满中间,把尾部(徽章+删除)顶到最右
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: PromptInlineName(
                  key: _nameKey,
                  identifier: 'character-name-$id',
                  identity: (canvasId, id),
                  reorderIndex: index,
                  name: promptCharacterName(context.l10n, char),
                  displayName: _displayName(
                    promptCharacterName(context.l10n, char),
                  ),
                  labelMaxWidth: widget.nameWidth,
                  fallbackName: '角色 ${index + 1}',
                  style: _nameStyle(context).copyWith(
                    color: enabled ? scheme.onSurface : scheme.outline,
                  ),
                  onRename: (name) => canvases.updatePrompts(canvasId, (p) {
                    if (!p.characters.any((c) => c.id == id)) return p;
                    return p.copyWith(
                      characters: [
                        for (final c in p.characters)
                          if (c.id == id) c.copyWith(name: name) else c,
                      ],
                    );
                  }),
                ),
              ),
              if (!enabled) ...[
                const SizedBox(width: 4),
                // 不给 Flexible:状态标签是定长的,该让角色名去挤。
                // 原先两个都 flex:1 平分,标签分到的一半装不下,
                // 就从尾巴开始吃 —— 屏幕上只剩「已禁用 ·…」。
                IgnorePointer(
                  child: Text(
                    context.l10n.desktopDisabled,
                    style: context.texts.labelSmall!.copyWith(
                      color: scheme.outline,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: emptyWidth),
      ],
    );
    final actions = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 2,
      runSpacing: 4,
      children: [
        // 站位徽章
        Material(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(17),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('character-position-${char.id}'),
            onTap: () => showPositionGridDialog(context, char.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.grid_on,
                    size: 15,
                    color: autoPos ? scheme.onSurfaceVariant : scheme.primary,
                  ),
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: BoxConstraints(minWidth: positionWidth),
                    child: Text(
                      position,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      softWrap: false,
                      style: mono(context, size: 12, weight: FontWeight.w700)
                          .copyWith(
                            color: autoPos
                                ? scheme.onSurfaceVariant
                                : scheme.primary,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SizedBox(
          width: 30,
          height: 40,
          child: IconButton(
            onPressed: () => _remove(context, ref),
            icon: Icon(
              Icons.delete_outline,
              size: 20,
              color: scheme.error.withValues(alpha: .85),
            ),
            tooltip: context.l10n.deleteCharacter,
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < requiredWidth;
        return Stack(
          children: [
            Positioned.fill(
              child: PromptHeaderTarget(
                identifier: 'character-header-$id',
                label: !collapsible
                    ? context.l10n.characterPrompts
                    : compact
                    ? context.l10n.expandCharacterPrompt
                    : context.l10n.collapseCharacterPrompt,
                reorderIndex: index,
                onTap: collapsible
                    ? () {
                        ref.read(editorSessionsProvider).flushPending();
                        _toggleCard();
                      }
                    : null,
              ),
            ),
            // The target sits behind controls, never around them. Buttons and
            // editable names win hit testing; empty row space reaches it.
            if (narrow)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  leading,
                  const SizedBox(height: 4),
                  Align(alignment: Alignment.centerRight, child: actions),
                ],
              )
            else
              Row(
                children: [
                  Expanded(child: leading),
                  const SizedBox(width: 8),
                  actions,
                ],
              ),
          ],
        );
      },
    );
  }

  void _remove(BuildContext context, WidgetRef ref) {
    ref.read(editorSessionsProvider).flushPending();
    final canvases = ref.read(canvasWorkspaceProvider.notifier);
    final canvasId = ref.read(canvasWorkspaceProvider).activeId;
    final chars = ref.read(generateProvider).characters;
    final at = chars.indexWhere((c) => c.id == char.id);
    if (at < 0) return;
    final removed = chars[at];
    ref.read(generateProvider.notifier).removeCharacter(removed.id);
    hintSnack(
      context,
      context.l10n.deletedNamed(promptCharacterName(context.l10n, removed)),
      icon: Icons.delete_outline,
      actionLabel: context.l10n.undo,
      onAction: () => canvases.updatePrompts(
        canvasId,
        (p) => p.characters.any((c) => c.id == removed.id)
            ? p
            : p.copyWith(
                characters: [...p.characters]
                  ..insert(at.clamp(0, p.characters.length), removed),
              ),
      ),
    );
  }

  void _openEditor(BuildContext context, {required bool positive}) =>
      Navigator.of(
        context,
      ).push(sharedAxisRoute(EditorPage(positive: positive, charId: char.id)));

  Widget _buildMobile(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(generateProvider.notifier);
    final scheme = context.scheme;
    final enabled = char.enabled;
    // 只有站位徽章的写法跟模型走(见下),select 一下别让整张卡跟着全局状态重建。
    final isV5 = ref.watch(
      generateProvider.select((s) => isNai5Model(s.params.model)),
    );
    // AUTO 是整张图的档(官方 AI's Choice = use_coords false),不是这张卡的属性:
    // 坐标一直在,只是模型不理会。同样 select 一下,别让整张卡跟着全局重建。
    final autoPos = ref.watch(
      generateProvider.select((s) => !s.params.useCoords),
    );
    final compact = ref.watch(
      themeSettingsProvider.select((t) => t.compactCharCards),
    );
    final avatar = compact ? null : _avatar;
    final tokenizer = ref.watch(naiTokenizerProvider).value;
    final hasNeg =
        !ref.watch(generateProvider.select((s) => s.params.isNaiMedium)) &&
        char.negative.trim().isNotEmpty;
    final positionLabel = autoPos
        ? 'AUTO'
        : positionChipLabel(char.position, grid: !isV5);
    final controlSize = MediaQuery.sizeOf(context).width < 350 ? 32.0 : 36.0;
    // 停用只弱化内容,操作按钮保持可用。
    final posColor = enabled ? scheme.primary : scheme.outline;
    final negColor = enabled ? scheme.error : scheme.outline;
    final promptStyle = context.texts.bodyMedium!;
    final countStyle = mono(
      context,
      size: 12,
      weight: FontWeight.w500,
    ).copyWith(color: scheme.outline, height: 1.25);

    final name = InkWell(
      onTap: () => _rename(context, notifier),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Text(
          promptCharacterName(context.l10n, char),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.texts.bodyLarge!.copyWith(
            fontWeight: FontWeight.w700,
            color: enabled ? scheme.onSurface : scheme.outline,
          ),
        ),
      ),
    );
    final toggleBtn = RoundIconBtn(
      Icons.power_settings_new,
      size: controlSize,
      color: enabled ? scheme.primary : scheme.outline,
      onTap: () => notifier.updateCharacter(char.id, enabled: !enabled),
      tooltip: enabled ? context.l10n.disableKeepConfig : context.l10n.enable,
    );
    final deleteBtn = RoundIconBtn(
      Icons.delete_outline,
      size: controlSize,
      color: scheme.error,
      onTap: () => _remove(context, ref),
      tooltip: context.l10n.deleteCharacter,
    );
    void openPosition() => showPositionGridDialog(context, char.id);
    final positionTip = context.l10n.setCharPosition(positionLabel);
    final positive = Row(
      crossAxisAlignment: compact
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.end,
      children: [
        // 紧凑版的位置签排在正向预览左侧
        if (compact) ...[
          _PositionChip(
            label: positionLabel,
            auto: autoPos || positionLabel == 'AUTO',
            enabled: enabled,
            onTap: openPosition,
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            char.positive.isEmpty
                ? context.l10n.tapToEditPrompt
                : char.positive,
            maxLines: compact || hasNeg ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: promptStyle.copyWith(
              color: char.positive.isEmpty || !enabled
                  ? scheme.outline
                  : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
    final negative = InkWell(
      onTap: () => _openEditor(context, positive: false),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Icon(Icons.block, size: 14, color: negColor),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                negativePreview(char.negative),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: promptStyle.copyWith(color: negColor),
              ),
            ),
          ],
        ),
      ),
    );
    // 提示词区:正负两行预览,右侧 token 数上正向、下负面(同分区行)
    final prompts = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              positive,
              if (hasNeg) ...[SizedBox(height: compact ? 2 : 4), negative],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(right: 4, bottom: 3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${totalPromptTokens(tokenizer, main: char.positive)}',
                style: countStyle,
              ),
              Text(
                ref.watch(generateProvider.select((s) => s.params.isNaiMedium))
                    ? '—'
                    : '${totalPromptTokens(tokenizer, main: char.negative)}',
                style: countStyle.copyWith(color: negColor),
              ),
            ],
          ),
        ),
      ],
    );

    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openEditor(context, positive: true),
        child: Padding(
          // 紧凑版没有头像垫在左边,文字离卡边留宽一些
          padding: compact
              ? const EdgeInsets.fromLTRB(14, 8, 8, 8)
              : const EdgeInsets.all(8),
          child: compact
              // 紧凑:名称 + 三个圆钮一行,下面位置签 + 提示词铺满整行。
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: name),
                        const SizedBox(width: 4),
                        RoundIconBtn(
                          Icons.location_on_outlined,
                          size: controlSize,
                          color: posColor,
                          onTap: openPosition,
                          tooltip: positionTip,
                        ),
                        const SizedBox(width: 6),
                        toggleBtn,
                        const SizedBox(width: 6),
                        deleteBtn,
                      ],
                    ),
                    const SizedBox(height: 6),
                    prompts,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Avatar(
                      key: ValueKey('character-avatar-${char.id}'),
                      url: avatar,
                      name: promptCharacterName(context.l10n, char),
                      enabled: enabled,
                      onTap: avatar == null
                          ? null
                          : () => _previewAvatar(avatar),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 名称与三个等大的公共圆形按钮共用顶行。
                          Row(
                            children: [
                              Expanded(child: name),
                              const SizedBox(width: 4),
                              RoundIconBtn(
                                Icons.location_on_outlined,
                                size: controlSize,
                                color: posColor,
                                onTap: openPosition,
                                tooltip: positionTip,
                              ),
                              const SizedBox(width: 6),
                              toggleBtn,
                              const SizedBox(width: 6),
                              deleteBtn,
                            ],
                          ),
                          // 坐标读数与名字分开,位置按钮只占一个图标的宽度。
                          Row(
                            children: [
                              Icon(
                                Icons.location_on_outlined,
                                size: 14,
                                color: posColor,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  autoPos
                                      ? context.l10n.aiChoicePosition
                                      : positionLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.texts.bodySmall!.copyWith(
                                    fontWeight: FontWeight.w500,
                                    color: posColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          // 名称和提示词都占满预览图右侧。
                          prompts,
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// 紧凑角色卡正向预览左侧的位置签:定了位是填色签,自动定位 / 停用是描边灰字。
/// 点它打开定位面板。
class _PositionChip extends StatelessWidget {
  const _PositionChip({
    required this.label,
    required this.auto,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool auto;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final filled = enabled && !auto;
    return Material(
      color: filled ? scheme.primaryContainer : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: filled
            ? BorderSide.none
            : BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          child: Text(
            auto ? context.l10n.aiChoice : label,
            maxLines: 1,
            style: context.texts.labelMedium!.copyWith(
              fontWeight: FontWeight.w600,
              color: filled
                  ? scheme.onPrimaryContainer
                  : enabled
                  ? scheme.onSurfaceVariant
                  : scheme.outline,
            ),
          ),
        ),
      ),
    );
  }
}

/// 停用时头像去色。
const _greyscale = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0,
]);

/// 竖向头像:固定使用角色库的 832:1216 比例,不随提示词高度拉伸。
/// 有图时，轻点查看原图。
class _Avatar extends StatelessWidget {
  const _Avatar({
    super.key,
    required this.url,
    required this.name,
    required this.enabled,
    required this.onTap,
  });

  final String? url;
  final String name;
  final bool enabled;
  final VoidCallback? onTap;

  static const width = 72.0;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final slot = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.person_outline,
          size: 24,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
    final aspect = tagCategoryDef(TagCategory.character).previewAspect;
    Widget child = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: url == null
          ? slot
          : TagCardPreview(
              url: url,
              name: name,
              decodeWidth: width,
              placeholder: slot,
            ),
    );
    if (!enabled) {
      child = Opacity(
        opacity: .55,
        child: ColorFiltered(colorFilter: _greyscale, child: child),
      );
    }
    return Tooltip(
      message: url == null ? '' : context.l10n.desktopImagePreview,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: width,
          child: AspectRatio(aspectRatio: aspect, child: child),
        ),
      ),
    );
  }
}
