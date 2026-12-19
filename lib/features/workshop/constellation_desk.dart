import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/anlas_provider.dart';
import '../../core/net/backend_client.dart' show AgentCharacter;
import '../../core/ui/external_image_drag.dart';
import '../../core/ui/image_drop.dart';
import '../gallery/result_clipboard.dart';
import '../gallery/save_settings.dart';
import '../assistant/assistant_models.dart' show DrawProposal, promptTextOf;
import '../assistant/assistant_settings.dart';
import '../editor/inspiration_shortcuts.dart';
import '../generate/canvas_state.dart';
import '../generate/gen_jobs.dart';
import '../generate/cost.dart';
import '../generate/generate_state.dart';
import '../generate/models.dart';
import '../inspiration/character_library_cover.dart';
import '../inspiration/public_tags.dart';
import '../inspiration/tag_editor_page.dart' show TagDraft;
import '../inspiration/tag_library.dart';
import '../inspiration/tag_models.dart';
import '../inspiration/widgets/tag_card.dart';
import 'draw_setting_controls.dart';
import 'idea_workspace.dart';
import 'tarot_card.dart';
import 'workshop_drawing.dart';
import 'workshop_select.dart';
import 'writer_preview.dart';

List<String> starMaterials(IdeaRow card) => [
  for (final m in ideaRows(card['materials'] ?? [])) m['label'] as String,
  ...(card['supplements'] as List? ?? []).cast<String>(),
];

String _cast(IdeaRow c) => (c['cast'] as List? ?? []).join(' · ');

// Use the same completed character prompts as the card preview. They already
// include the local character forms, even if the original library has changed.
TagDraft starInspirationDraft(String title, IdeaRow written) {
  final text = promptTextOf(
    DrawProposal(
      positive: written['prompt'] ?? '',
      negative: written['negative'] ?? '',
      characters: [
        for (final role in ideaRows(written['characters'] ?? []))
          AgentCharacter(
            name: role['name'] ?? '',
            positive: role['positive'] ?? '',
            negative: role['negative'] ?? '',
          ),
      ],
    ),
  );
  return (
    name: title.trim(),
    positive: text.positive,
    negative: text.negative,
    tags: const [],
  );
}

String _status(IdeaRow c) => c['image'] != null
    ? '已出图'
    : c['canvasId'] != null
    ? '已填画布'
    : c['written'] != null
    ? '已写词'
    : '待绘';

/// Keep the cover visible in the sidebar, including after a drawing finishes.
class StarOverviewTile extends StatelessWidget {
  const StarOverviewTile({
    super.key,
    this.coverKey,
    required this.card,
    this.draft,
    required this.index,
    required this.onOpen,
    required this.onReroll,
  });
  final IdeaRow card;
  final Key? coverKey;
  final String? draft;
  final int index;
  final VoidCallback onOpen;
  final VoidCallback? onReroll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final cover = StarCover.resolve(card['coverId'], index);
    final cast = _cast(card);
    final materials = starMaterials(card);
    final reason = (card['reason'] as String? ?? '').trim();
    final summary = reason.isNotEmpty
        ? reason
        : draft ?? card['brief'] as String? ?? '';
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
    );
    Widget pill(String text, {bool status = false}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: status && card['image'] != null
            ? cs.secondaryContainer
            : settingsBackground(theme),
        border: status
            ? null
            : Border.all(color: cs.outlineVariant.withValues(alpha: .72)),
        borderRadius: BorderRadius.circular(status ? 20 : 6),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          color: status && card['image'] != null
              ? cs.onSecondaryContainer
              : cs.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Material(
        color: settingSurface(theme),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: cs.outlineVariant),
          borderRadius: BorderRadius.circular(14),
        ),
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                SizedBox(
                  key: coverKey,
                  width: (MediaQuery.sizeOf(context).width * .20).clamp(62, 80),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: AspectRatio(
                      aspectRatio: cover.aspect,
                      child: cover.illustration(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              card['title'],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          pill(_status(card), status: true),
                        ],
                      ),
                      if (materials.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Row(
                          children: [
                            for (final (i, tag)
                                in materials.take(3).indexed) ...[
                              if (i > 0) const SizedBox(width: 4),
                              Flexible(child: pill(tag)),
                            ],
                          ],
                        ),
                      ],
                      if (summary.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          summary,
                          key: ValueKey('dock-reason-${card['id']}'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: caption,
                        ),
                      ],
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              cast.isEmpty ? '自由角色' : cast,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: caption,
                            ),
                          ),
                          OutlinedButton.icon(
                            key: ValueKey("reroll-${card['id']}"),
                            onPressed: onReroll,
                            icon: const Icon(Icons.refresh, size: 14),
                            label: const Text('换这张'),
                            style: OutlinedButton.styleFrom(
                              textStyle: theme.textTheme.labelSmall,
                              minimumSize: const Size(0, 25),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.standard,
                              side: BorderSide(color: cs.outlineVariant),
                            ),
                          ),
                        ],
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
}

enum BriefStatus { saved, saving, failed }

class ConstellationDesk extends ConsumerStatefulWidget {
  const ConstellationDesk({
    super.key,
    this.embedded = false,
    this.briefStatus = BriefStatus.saved,
    required this.cards,
    required this.selected,
    required this.editor,
    required this.locked,
    required this.newCanvas,
    required this.api,
    this.writer = '',
    required this.onSelect,
    required this.onReroll,
    required this.onExplore,
    required this.action,
    required this.send,
    required this.image,
    required this.openCanvas,
    required this.monitor,
    required this.onBriefChanged,
    required this.onBriefBlur,
  });
  final List<IdeaRow> cards;
  final IdeaRow selected;
  final TextEditingController editor;
  final bool locked, newCanvas, embedded;
  final BriefStatus briefStatus;
  final IdeaWorkspace api;
  final String writer;
  final ValueChanged<String> onSelect;
  final ValueChanged<IdeaRow> onReroll;
  final VoidCallback onExplore;
  final Future<void> Function(String, IdeaRow) action;
  final Future<void> Function(String)? send;
  final Future<Uint8List> Function(IdeaRow) image;
  final VoidCallback openCanvas;
  final Widget monitor;
  final void Function(String id, String value) onBriefChanged;
  final VoidCallback onBriefBlur;

  @override
  ConsumerState<ConstellationDesk> createState() => _DeskState();
}

class _DeskState extends ConsumerState<ConstellationDesk> {
  IdeaRow get card => widget.selected;
  String get id => card['id'];
  bool get done => card['image'] != null;
  ThemeData get theme => Theme.of(context);
  ColorScheme get cs => theme.colorScheme;
  bool sending = false;
  late Future<List<IdeaRow>> styles = readStyles();

  Future<List<IdeaRow>> readStyles() async =>
      ideaRows(await widget.api.request('constellation/styles'));

  Future<void> _send() async {
    final brief = widget.editor.text.trim();
    if (sending || brief.isEmpty || widget.send == null) return;
    setState(() => sending = true);
    try {
      final cast = _cast(card);
      await widget.send!([if (cast.isNotEmpty) '角色 · $cast', brief].join('\n'));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> _render(String name) async {
    final text = widget.editor.text.trim();
    if (text.isEmpty || widget.locked) return;
    final workspace = ref.read(canvasWorkspaceProvider);
    await widget.action(name, {
      'id': id,
      'brief': text,
      'canvasId': workspace.activeId,
      'newCanvas': widget.newCanvas,
      if (name == 'draw' && done) 'redraw': true,
    });
  }

  @override
  Widget build(BuildContext context) {
    // The dock renders into the active canvas, which already displays the result.
    final live =
        !widget.embedded &&
        ref.watch(workshopPreviewProvider(id).select((job) => job != null));
    final showArt = !widget.embedded && (done || live);
    final library =
        ref.watch(tagLibraryProvider).value?.entries ?? const <TagEntry>[];
    final style = library.where((e) => e.id == card['style']).firstOrNull;
    final castId = (card['castIds'] as List?)?.firstOrNull;
    final remotePreview = castId is String && castId.startsWith('ext:')
        ? ref.watch(externalCharacterCoverProvider(castId)).value
        : (card['castPreviews'] as List?)?.firstOrNull;
    final role = remotePreview is String
        ? TagEntry(
            id: castId,
            category: TagCategory.character,
            name: card['cast'].first,
            previews: [remotePreview],
          )
        : characterFormByIdentity(
            library,
            castId,
            (card['cast'] as List?)?.firstOrNull,
          );
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = widget.embedded || box.maxWidth < 730;
        final railWidth = (box.maxWidth * .205).clamp(195.0, 260.0);
        final detail = Material(
          color: settingSurface(theme),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: cs.outlineVariant),
            borderRadius: BorderRadius.circular(16),
          ),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final split = showArt && bounds.maxWidth >= 745;
              final header = _header(role, style);
              final compact =
                  widget.embedded ||
                  bounds.maxHeight < 415 ||
                  bounds.maxWidth < 530;
              final body = SingleChildScrollView(
                key: ValueKey('star-scroll-$id'),
                primary: false,
                padding: EdgeInsets.all(bounds.maxWidth < 530 ? 10 : 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (compact) ...[
                      header,
                      if (widget.embedded)
                        const SizedBox(height: 10)
                      else
                        const Divider(height: 20),
                    ],
                    _brief(),
                    if (showArt && !split) ...[
                      const SizedBox(height: 12),
                      SizedBox(height: 370, child: _artwork(live)),
                    ],
                    if (!widget.embedded) _notes(),
                    widget.monitor,
                    if (widget.embedded)
                      Container(
                        margin: const EdgeInsets.only(top: 9),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: cs.primary.withValues(alpha: .075),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '写词和绘图会使用当前画布。打开完整灵感工坊可查看成图和提示词。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              );
              return Column(
                mainAxisSize: widget.embedded
                    ? MainAxisSize.min
                    : MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!compact) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: header,
                    ),
                    const Divider(height: 1),
                  ],
                  Flexible(
                    fit: widget.embedded ? FlexFit.loose : FlexFit.tight,
                    child: split
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: body),
                              const VerticalDivider(width: 1),
                              SizedBox(
                                width: (bounds.maxWidth * .335).clamp(
                                  277.0,
                                  380.0,
                                ),
                                child: ColoredBox(
                                  color: cs.primary.withValues(alpha: .035),
                                  child: Padding(
                                    padding: const EdgeInsets.all(13),
                                    child: _artwork(live),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : body,
                  ),
                  if (!widget.embedded) const Divider(height: 1),
                  _actions(style, bounds.maxWidth),
                ],
              );
            },
          ),
        );
        if (narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.embedded)
                _dockNavigation()
              else
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      TextButton.icon(
                        onPressed: () => widget.onSelect(''),
                        icon: const Icon(Icons.style_outlined, size: 16),
                        label: const Text('总览'),
                      ),
                      for (final (index, c) in widget.cards.indexed) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: ChoiceChip(
                            showCheckmark: false,
                            label: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _cardThumbnail(c, index, width: 18),
                                const SizedBox(width: 6),
                                Text(c['title']),
                              ],
                            ),
                            selected: c['id'] == id,
                            onSelected: (_) => widget.onSelect(c['id']),
                          ),
                        ),
                        if (c['id'] == id)
                          IconButton(
                            tooltip: '换这张',
                            onPressed: widget.locked
                                ? null
                                : () => widget.onReroll(c),
                            icon: const Icon(Icons.refresh, size: 17),
                          ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              if (widget.embedded)
                Flexible(child: detail)
              else
                Expanded(child: detail),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: railWidth, child: _rail()),
            const SizedBox(width: 16),
            Expanded(child: detail),
          ],
        );
      },
    );
  }

  Widget _dockNavigation() {
    ButtonStyle chip({
      bool selected = false,
      double inset = 6,
    }) => OutlinedButton.styleFrom(
      padding: EdgeInsets.symmetric(horizontal: inset),
      minimumSize: const Size(0, 28),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      backgroundColor: selected ? cs.primaryContainer : settingSurface(theme),
      foregroundColor: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
      side: BorderSide(
        color: selected ? cs.primary.withValues(alpha: .4) : cs.outlineVariant,
      ),
      textStyle: theme.textTheme.labelLarge,
      shape: const StadiumBorder(),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          OutlinedButton(
            style: chip(inset: 8),
            onPressed: () => widget.onSelect(''),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 3,
              children: [
                // Match the visual center of the Windows Chinese glyphs.
                Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.arrow_back_ios_rounded, size: 11),
                ),
                Text('总览', maxLines: 1),
              ],
            ),
          ),
          for (final c in widget.cards)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Tooltip(
                  message: c['title'],
                  child: Semantics(
                    selected: c['id'] == id,
                    child: OutlinedButton(
                      style: chip(selected: c['id'] == id),
                      onPressed: () => widget.onSelect(c['id']),
                      child: Text(
                        c['title'],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _rail() => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              '本批 ${widget.cards.length} 张星座牌',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            onPressed: () => widget.onSelect(''),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 5),
            ),
            child: Text(widget.cards.length == 3 ? '总览三张牌' : '总览'),
          ),
        ],
      ),
      Expanded(
        child: ListView(
          primary: false,
          padding: const EdgeInsets.only(bottom: 8),
          children: [
            for (final (index, c) in widget.cards.indexed) _mini(c, index),
          ],
        ),
      ),
    ],
  );

  Widget _cardThumbnail(IdeaRow c, int index, {double width = 52}) {
    final cover = StarCover.resolve(c['coverId'], index);
    return ClipRRect(
      borderRadius: BorderRadius.circular(width * .1),
      child: SizedBox(
        width: width,
        height: width / cover.aspect,
        child: c['image'] == null
            ? cover.illustration()
            : _picture(c, thumbnail: true),
      ),
    );
  }

  Widget _mini(IdeaRow c, int index) {
    final active = c['id'] == id;
    final cover = StarCover.resolve(c['coverId'], index);
    final ink = cover.ink;
    final base = Color.lerp(Colors.white, cover.tint, active ? .82 : .42)!;
    final tags = starMaterials(c);
    final cast = _cast(c);
    Widget pill(String text, {bool status = false}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: status
            ? c['image'] != null
                  ? const Color(0xffd3f3e7)
                  : cover.tint
            : Colors.white.withValues(alpha: .88),
        borderRadius: BorderRadius.circular(status ? 18 : 6),
        border: status ? null : Border.all(color: ink.withValues(alpha: .25)),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: status && c['image'] != null ? const Color(0xff165a4b) : ink,
          fontSize: status ? 11 : 12,
          fontWeight: status ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Semantics(
        selected: active,
        child: Material(
          key: ValueKey("mini-${c['id']}"),
          color: base,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
            side: active
                ? BorderSide(color: cs.primary, width: 2.4)
                : BorderSide(color: ink.withValues(alpha: .22)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.onSelect(c['id']),
            hoverColor: ink.withValues(alpha: .065),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 11, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c['title'],
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontFamily: 'Ma Shan Zheng',
                            color: ink,
                            fontSize: 18,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      pill(_status(c), status: true),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _cardThumbnail(c, index),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final name in tags.take(3)) pill(name),
                            if (tags.length > 3) pill('+${tags.length - 3}'),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          cast.isEmpty ? '自由角色' : cast,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: ink.withValues(alpha: .9),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      OutlinedButton.icon(
                        key: ValueKey("reroll-${c['id']}"),
                        onPressed: widget.locked
                            ? null
                            : () => widget.onReroll(c),
                        icon: const Icon(Icons.refresh, size: 14),
                        label: const Text('换这张'),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: ink.withValues(alpha: .4)),
                          foregroundColor: ink,
                          disabledForegroundColor: ink.withValues(alpha: .5),
                          textStyle: theme.textTheme.bodySmall,
                          minimumSize: const Size(0, 25),
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(TagEntry? entry, IconData icon) {
    if (entry == null) return Icon(icon, size: 16);
    final url = entry.publicId == null
        ? entry.previewUrl
        : tagPreviewOf(
            entry,
            ref.watch(tagCoverPreviewsProvider(entry.category)),
          );
    if (url == null) return Icon(icon, size: 16);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox.square(
        dimension: 22,
        child: TagCardPreview(url: url, name: entry.name, decodeWidth: 28),
      ),
    );
  }

  Widget _header(TagEntry? role, TagEntry? style) {
    final cast = _cast(card);
    final current = ref.watch(
      generateProvider.select((s) => (s.params.width, s.params.height)),
    );
    final ratios = {
      'auto': 'AI 自动决定',
      'canvas': '沿用画布 (${current.$1} × ${current.$2})',
      'portrait': '竖图 (832 × 1216)',
      'landscape': '横图 (1216 × 832)',
      'square': '方图 (1024 × 1024)',
    };
    final ratio = card['ratio'] as String? ?? 'auto';
    final selectedStyle = card['style'] as String? ?? '';
    final name =
        style?.name ??
        ((card['styleName'] as String? ?? '').isEmpty
            ? '沿用创作页画风'
            : card['styleName']);
    final title = Wrap(
      alignment: widget.embedded
          ? WrapAlignment.spaceBetween
          : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 9,
      runSpacing: 5,
      children: [
        Text(
          "${card['title']}${card['reserve'] == true ? '（备选）' : ''}",
          style: widget.embedded
              ? theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                )
              : theme.textTheme.titleLarge,
        ),
        if (cast.isNotEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(5, 3, 9, 3),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: .07),
              border: Border.all(color: cs.primary.withValues(alpha: .25)),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _thumbnail(role, Icons.people_outline),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    cast,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    final styleSelect = FutureBuilder<List<IdeaRow>>(
      future: styles,
      builder: (context, result) {
        if (result.hasError) {
          return Row(
            children: [
              Expanded(
                child: Text(
                  '画风读取失败，$name',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  styles = readStyles();
                }),
                child: const Text('重试'),
              ),
            ],
          );
        }
        final data = result.data ?? [];
        return WorkshopSelect<String>(
          id: 'star-style',
          compact: true,
          singleLine: widget.embedded,
          leading: widget.embedded
              ? null
              : _thumbnail(style, Icons.palette_outlined),
          summary: '画风 · $name',
          value: selectedStyle,
          choices: result.hasData
              ? {
                  '': '沿用创作页画风',
                  for (final r in data) r['id'] as String: r['name'] as String,
                }
              : {},
          onChanged: (v) => widget.action('set-style', {
            'id': id,
            'style': v,
            'styleName': v.isEmpty
                ? ''
                : data.firstWhere((r) => r['id'] == v)['name'],
          }),
        );
      },
    );
    final ratioSelect = WorkshopSelect<String>(
      id: 'star-ratio',
      compact: true,
      singleLine: widget.embedded,
      value: ratio,
      leading: widget.embedded
          ? null
          : const Icon(Icons.aspect_ratio, size: 16),
      summary: widget.embedded ? ratios[ratio] : '比例 · ${ratios[ratio]}',
      choices: ratios,
      onChanged: (v) => widget.action('set-ratio', {'id': id, 'ratio': v}),
    );
    return LayoutBuilder(
      builder: (context, b) {
        final controls = AbsorbPointer(
          absorbing: widget.locked,
          child: Row(
            children: [
              Expanded(flex: 11, child: styleSelect),
              const SizedBox(width: 8),
              Expanded(flex: 10, child: ratioSelect),
            ],
          ),
        );
        if (widget.embedded ||
            b.maxWidth < MediaQuery.textScalerOf(context).scale(610)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [title, const SizedBox(height: 7), controls],
          );
        }
        return Row(
          children: [
            Expanded(child: title),
            const SizedBox(width: 10),
            SizedBox(
              width: (b.maxWidth * .55).clamp(410.0, 495.0),
              child: controls,
            ),
          ],
        );
      },
    );
  }

  Future<void> _saveInspiration(IdeaRow written) async {
    final draft = starInspirationDraft(card['title'] ?? '', written);
    final TagLibraryState library =
        ref.read(tagLibraryProvider).value ??
        await ref.read(tagLibraryProvider.future);
    if (!mounted) return;
    await showPromptInspirationEditor(
      ref,
      library,
      preferredCategory: TagCategory.scene,
      draft: draft,
    );
  }

  Widget _brief() {
    final dock = widget.embedded;
    final actionStyle = TextButton.styleFrom(
      backgroundColor: cs.primary.withValues(alpha: .09),
      foregroundColor: cs.primary,
      shape: const StadiumBorder(),
      padding: EdgeInsets.symmetric(horizontal: dock ? 4 : 12),
      minimumSize: Size(0, dock ? 26 : 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      textStyle: theme.textTheme.labelMedium,
    );
    Widget toolLabel(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: dock ? 14 : 16),
        SizedBox(width: dock ? 3 : 8),
        Text(text),
      ],
    );
    final tools = Wrap(
      spacing: dock ? 4 : 6,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '创作要求',
          style: dock
              ? theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                )
              : theme.textTheme.titleSmall,
        ),
        TextButton(
          key: ValueKey('explore-$id'),
          style: actionStyle,
          onPressed: widget.locked ? null : widget.onExplore,
          child: toolLabel(Icons.explore_outlined, '再构思'),
        ),
        if (card['previousId'] != null)
          TextButton(
            style: actionStyle,
            onPressed: widget.locked
                ? null
                : () => widget.action('switch', {
                    'id': id,
                    'brief': widget.editor.text,
                  }),
            child: toolLabel(Icons.swap_horiz, '切换版本'),
          ),
        ValueListenableBuilder(
          valueListenable: widget.editor,
          builder: (context, value, _) => TextButton(
            key: const ValueKey('star-writer-preview'),
            onPressed: widget.locked || value.text.trim().isEmpty
                ? null
                : () => showWriterPreview(
                    context,
                    widget.api,
                    id,
                    value.text.trim(),
                    widget.writer,
                  ),
            style: actionStyle,
            child: toolLabel(
              Icons.visibility_outlined,
              dock ? '写词预览' : '写词前预览',
            ),
          ),
        ),
        ValueListenableBuilder(
          valueListenable: widget.editor,
          builder: (context, value, _) {
            final written = card['written'] as IdeaRow?;
            final missing = (written?['prompt'] as String? ?? '')
                .trim()
                .isEmpty;
            final changed =
                written?['brief'] != null &&
                written!['brief'] != value.text.trim();
            return Tooltip(
              message: missing
                  ? '请先写词填入画布或绘制，再保存提示词'
                  : changed
                  ? '创作要求已修改，请先重新写词'
                  : '保存主提示词和各角色的正负提示词',
              child: TextButton(
                key: const ValueKey('star-save-inspiration'),
                style: actionStyle,
                onPressed: widget.locked || missing || changed
                    ? null
                    : () => _saveInspiration(written!),
                child: toolLabel(Icons.library_add_outlined, '存为灵感库'),
              ),
            );
          },
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (dock)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              tools,
              ValueListenableBuilder(
                valueListenable: widget.editor,
                builder: (context, value, _) {
                  if (value.text.trim().isEmpty) return const SizedBox.shrink();
                  final status = widget.briefStatus;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (status == BriefStatus.saved) ...[
                        Icon(Icons.check, size: 13, color: cs.onSurfaceVariant),
                        const SizedBox(width: 2),
                      ],
                      Text(
                        switch (status) {
                          BriefStatus.saving => '保存中…',
                          BriefStatus.failed => '未保存',
                          BriefStatus.saved => '已自动保存',
                        },
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: status == BriefStatus.failed
                              ? cs.error
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          )
        else
          tools,
        const SizedBox(height: 8),
        Focus(
          canRequestFocus: false,
          onFocusChange: (focused) {
            if (!focused) widget.onBriefBlur();
          },
          child: TextField(
            key: ValueKey('brief-$id'),
            controller: widget.editor,
            onChanged: (value) => widget.onBriefChanged(id, value),
            readOnly: widget.locked,
            minLines: 4,
            maxLines: dock ? 6 : 7,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
            decoration: InputDecoration(
              filled: true,
              fillColor: cs.primary.withValues(alpha: .04),
              isDense: true,
              contentPadding: EdgeInsets.all(dock ? 9 : 12),
              hintText: '输入你希望看到的画面',
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: BorderSide(color: cs.outlineVariant),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _block(List<Widget> children, {bool accent = false}) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: cs.primary.withValues(alpha: accent ? .07 : .04),
      borderRadius: BorderRadius.circular(11),
      border: Border.all(
        color: accent
            ? cs.primary.withValues(alpha: .32)
            : cs.outlineVariant.withValues(alpha: .55),
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _notes() {
    final written = card['written'] as IdeaRow?;
    final audit = card['audit'] != null;
    Widget prompt(String label, String value) => Container(
      margin: const EdgeInsets.only(top: 7),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: settingSurface(theme),
        borderRadius: BorderRadius.circular(8),
      ),
      child: SelectableText(
        '$label　$value',
        style: theme.textTheme.bodyMedium?.copyWith(
          fontFamily: 'Consolas',
          fontFamilyFallback: const ['Microsoft YaHei', 'Segoe UI'],
          height: 1.45,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _block([
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              Text(
                audit ? '采用素材' : '旧牌保存的素材',
                style: theme.textTheme.titleSmall,
              ),
              for (final m in starMaterials(card))
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: settingSurface(theme),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  child: Text(m, style: theme.textTheme.labelLarge),
                ),
            ],
          ),
          if (audit && card['reason'] != null) ...[
            const SizedBox(height: 8),
            ValueListenableBuilder(
              valueListenable: widget.editor,
              builder: (context, value, _) => SelectableText(
                "${value.text == card['sourceBrief'] ? '选择依据' : '原方案的选择依据'}　${card['reason']}",
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ]),
        if (written != null)
          _block([
            ValueListenableBuilder(
              valueListenable: widget.editor,
              builder: (context, value, _) => Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    value.text.trim() == written['brief']
                        ? '提示词已缓存'
                        : '要求已修改，下次将重新写词',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: cs.primary,
                    ),
                  ),
                  if (written['width'] != null)
                    Text(
                      "${written['width']} × ${written['height']}",
                      style: theme.textTheme.labelMedium,
                    ),
                ],
              ),
            ),
            prompt('主提示词', written['prompt']),
            if ((written['negative'] ?? '').isNotEmpty)
              prompt('负面提示词', written['negative']),
            for (final (index, r) in ideaRows(
              written['characters'] ?? [],
            ).indexed) ...[
              prompt('角色栏 ${index + 1}', r['positive']),
              if ((r['negative'] ?? '').isNotEmpty)
                prompt('角色负词 ${index + 1}', r['negative']),
            ],
          ], accent: true),
        if (card['review'] != null) SelectableText(card['review'].toString()),
      ],
    );
  }

  Widget _picture(
    IdeaRow c, {
    bool thumbnail = false,
    bool draggable = false,
  }) => FutureBuilder<Uint8List>(
    key: ValueKey("${c['id']}-${c['imageRevision']}"),
    future: widget.image(c),
    builder: (context, snapshot) {
      Widget unavailable() => thumbnail
          ? const Icon(Icons.broken_image_outlined, size: 18)
          : const Center(child: Text('原图无法读取，请到图库核对。'));
      if (snapshot.hasError) return unavailable();
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final bytes = snapshot.requireData;
      final picture = Image.memory(
        bytes,
        fit: thumbnail ? BoxFit.cover : BoxFit.contain,
        cacheWidth: thumbnail ? 100 : null,
        errorBuilder: (_, e, stack) => unavailable(),
      );
      if (!draggable) return picture;
      // Keep the displayed revision throughout the drag, even if another
      // card is selected or this one is redrawn before Windows takes over.
      Future<Uint8List> load() async => bytes;
      return ExternalImageDrag(
        data: ImageDropPayload.image(
          source: 'preview',
          name: 'plana_star.png',
          load: load,
        ),
        prepare: () => prepareImageTransfer(
          name: 'plana_star',
          load: load,
          settings: ref.read(saveSettingsProvider.future),
        ),
        feedback: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Image.memory(
            bytes,
            width: 96,
            height: 112,
            cacheWidth: 192,
            fit: BoxFit.cover,
          ),
        ),
        child: picture,
      );
    },
  );

  Widget _artworkPreview(IdeaRow preview) {
    final picture = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashColor: Colors.transparent,
          onTap: () => showDialog<void>(
            context: context,
            builder: (ctx) => Dialog(
              insetPadding: const EdgeInsets.all(22),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  InteractiveViewer(maxScale: 6, child: _picture(preview)),
                  Positioned(
                    right: 10,
                    top: 10,
                    child: IconButton.filledTonal(
                      tooltip: '关闭大图',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ],
              ),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _picture(preview, draggable: true),
              Positioned(
                right: 8,
                bottom: 8,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.zoom_in, size: 16, color: Colors.white),
                        SizedBox(width: 4),
                        Text(
                          '放大查看',
                          style: TextStyle(color: Colors.white, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final width = preview['imageWidth'] as num?;
    final height = preview['imageHeight'] as num?;
    if (width == null || height == null || width <= 0 || height <= 0) {
      return picture;
    }
    return Center(
      child: AspectRatio(aspectRatio: width / height, child: picture),
    );
  }

  Widget _artwork(bool live) {
    if (live) return _LiveArtwork(key: ValueKey(id), cardId: id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _artworkPreview(card)),
        const SizedBox(height: 9),
        Row(
          children: [
            Expanded(
              child: Text(
                "已存图库 · ${card['drawnStyleName'] ?? card['styleName'] ?? '无画风'}",
                style: theme.textTheme.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (card['imageWidth'] != null)
              Text(
                "${card['imageWidth']} × ${card['imageHeight']}",
                style: theme.textTheme.labelMedium,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: widget.locked ? null : widget.openCanvas,
                icon: const Icon(Icons.tune, size: 15),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                ),
                label: const Text('去创作页微调'),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: FutureBuilder<List<IdeaRow>>(
                future: styles,
                builder: (context, snap) => WorkshopSelect<String>(
                  id: 'star-restyle',
                  compact: true,
                  preferAbove: true,
                  summary: '换画风',
                  leading: const Icon(Icons.palette_outlined, size: 15),
                  value: card['style'] ?? '',
                  choices: widget.locked || !snap.hasData
                      ? {}
                      : {
                          '': '沿用创作页画风',
                          for (final s in snap.requireData)
                            s['id'] as String: s['name'] as String,
                        },
                  onChanged: (v) => widget.action('set-style', {
                    'id': id,
                    'style': v,
                    'styleName': v.isEmpty
                        ? ''
                        : snap.requireData.firstWhere(
                            (s) => s['id'] == v,
                          )['name'],
                  }),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _actions(TagEntry? style, double width) {
    final dock = widget.embedded;
    final dockButton = OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
      minimumSize: const Size(0, 32),
      side: BorderSide(color: cs.outlineVariant),
      foregroundColor: cs.onSurface,
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: theme.textTheme.labelLarge,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    );
    final mode = ref.watch(
      assistantSettingsProvider.select(
        (settings) => (settings.value ?? const AssistantSettings()).importTo,
      ),
    );
    final destination =
        '${widget.newCanvas ? "新建画布" : "沿用同一画布"} · ${sectionImportLabel(mode)}';
    final canvas = ref.watch(generateProvider);
    final current = canvas.params;
    final (w, h) = switch (card['ratio'] == 'auto' || card['ratio'] == null
        ? (card['written']?['framing'])
        : card['ratio']) {
      'square' => (1024, 1024),
      'landscape' => (1216, 832),
      'canvas' => (current.width, current.height),
      _ => (832, 1216),
    };
    final estimated = estimateCost(
      (widget.newCanvas ? GenerateState.initial() : canvas).copyWith(
        params: workshopParams(current, style, width: w, height: h),
        img2img: null,
        inpaint: null,
      ),
      isOpus: ref.watch(generationOpusProvider),
      v5Charged: ref.watch(v5ChargedProvider),
    );
    return Padding(
      padding: dock
          ? const EdgeInsets.fromLTRB(10, 0, 10, 10)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: ValueListenableBuilder(
        valueListenable: widget.editor,
        builder: (context, value, _) {
          final blocked = widget.locked || sending || value.text.trim().isEmpty;
          final scale = MediaQuery.textScalerOf(context);
          final small = width < scale.scale(650);
          final tight = width < scale.scale(470);
          final send = OutlinedButton.icon(
            onPressed: blocked ? null : _send,
            style: dock
                ? dockButton
                : OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
            icon: Icon(
              dock ? Icons.send_outlined : Icons.chat_bubble_outline,
              size: 16,
            ),
            label: Text(dock || small ? '发给助手' : '发给 AI 助手'),
          );
          final writeAction = blocked ? null : () => _render('write');
          final write = Tooltip(
            message: '$destination\n仅写入提示词，不提交绘图。写词模型可能按用量计费。',
            child: dock
                ? OutlinedButton.icon(
                    key: const ValueKey('star-fill'),
                    style: dockButton,
                    onPressed: writeAction,
                    icon: const Icon(Icons.input, size: 16),
                    label: const Text('写词填画布'),
                  )
                : FilledButton.tonalIcon(
                    key: const ValueKey('star-fill'),
                    onPressed: writeAction,
                    icon: const Icon(Icons.input, size: 16),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    label: Text(small ? '写词填入画布' : '写词填入画布（0 Anlas）'),
                  ),
          );
          final label = done ? '再画一张' : '画这张';
          final draw = Tooltip(
            message: '预计 $estimated Anlas · $destination',
            child: FilledButton.icon(
              key: const ValueKey('star-draw'),
              onPressed: blocked ? null : () => _render('draw'),
              icon: const Icon(Icons.brush_outlined, size: 16),
              style: dock
                  ? FilledButton.styleFrom(
                      minimumSize: const Size(0, 35),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.standard,
                      textStyle: theme.textTheme.labelLarge,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 7,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    )
                  : FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 13),
                    ),
              label: dock
                  ? Text(
                      estimated > 0
                          ? '$label（当前画布 · 预计 $estimated Anlas）'
                          : '$label（直接出到当前画布）',
                      textAlign: TextAlign.center,
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(label),
                        if (!small || estimated > 0)
                          Text(
                            '（预计 $estimated Anlas）',
                            style: const TextStyle(fontSize: 12),
                          ),
                      ],
                    ),
            ),
          );
          if (dock) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    if (widget.send != null) ...[
                      Expanded(child: send),
                      const SizedBox(width: 6),
                    ],
                    Expanded(child: write),
                  ],
                ),
                const SizedBox(height: 6),
                draw,
              ],
            );
          }
          if (tight) {
            return Wrap(
              spacing: 6,
              runSpacing: 5,
              alignment: WrapAlignment.end,
              children: [if (widget.send != null) send, write, draw],
            );
          }
          return Row(
            children: [
              if (widget.send != null) send,
              const Spacer(),
              write,
              const SizedBox(width: 8),
              draw,
            ],
          );
        },
      ),
    );
  }
}

class _LiveArtwork extends ConsumerWidget {
  const _LiveArtwork({super.key, required this.cardId});

  final String cardId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = ref.watch(workshopPreviewProvider(cardId));
    if (job == null) return const SizedBox.shrink();
    final label = switch (job.stage) {
      GenJobStage.waiting || GenJobStage.queued => '正在排队',
      GenJobStage.preparing || GenJobStage.starting => '正在准备绘图',
      GenJobStage.running =>
        job.sampling ? '绘制中 · ${job.step} / ${job.total} 步' : '正在绘制',
      GenJobStage.saving => '正在保存原图',
    };
    final note = job.note;
    final preview = job.preview;
    final cs = Theme.of(context).colorScheme;
    return Column(
      key: const ValueKey('star-live-preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: preview == null
              ? Center(
                  child: Icon(
                    Icons.auto_awesome_outlined,
                    color: cs.primary,
                    size: 36,
                  ),
                )
              : ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    preview,
                    key: ValueKey(job.id),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const Icon(Icons.image_outlined),
                  ),
                ),
        ),
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value: job.stage == GenJobStage.saving ? 1 : job.progress,
        ),
        const SizedBox(height: 6),
        Text(
          note != null && note.isNotEmpty ? note : label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(color: cs.primary),
        ),
      ],
    );
  }
}
