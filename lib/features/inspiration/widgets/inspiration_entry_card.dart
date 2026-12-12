import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, TileMode;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/net/remote_image.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/desktop_popover.dart';
import '../../../l10n/l10n.dart';
import '../../desktop/library_controls.dart';
import '../../generate/widgets/reference_image_preview.dart';
import '../artist_models.dart';
import '../tag_models.dart';
import 'prompt_chips.dart';
import 'tag_card.dart';

enum InspirationEntryAction { edit, copy, view }

class InspirationPromptDialog extends StatefulWidget {
  const InspirationPromptDialog({
    super.key,
    required this.entries,
    required this.initialEntry,
    required this.scope,
    required this.categoryLabel,
    required this.selected,
    required this.previewOf,
    required this.isMasked,
    required this.reveal,
    this.browseImages = false,
  });

  final List<TagEntry> entries;
  final TagEntry initialEntry;
  final String scope, categoryLabel;
  final bool browseImages;
  final Set<String> selected;
  final String? Function(TagEntry) previewOf;
  final bool Function(TagEntry) isMasked;
  final ValueChanged<TagEntry> reveal;

  @override
  State<InspirationPromptDialog> createState() =>
      _InspirationPromptDialogState();
}

class _InspirationPromptDialogState extends State<InspirationPromptDialog> {
  late int index = widget.entries.indexWhere(
    (e) => e.id == widget.initialEntry.id,
  );

  int imageIndex = 0;

  void _move(int step) {
    final next = index + step;
    if (next >= 0 && next < widget.entries.length) {
      setState(() {
        index = next;
        imageIndex = 0;
      });
    }
  }

  Widget _art(TagEntry entry) {
    final masked = widget.isMasked(entry);
    final images = widget.browseImages ? entry.previews : const <String>[];
    final url = images.isEmpty ? widget.previewOf(entry) : images[imageIndex];
    final preview = TagCardPreview(
      localRevision: entry.createdAt,
      url: url,
      name: entry.name,
      mosaic: masked,
      fit: BoxFit.contain,
    );
    final art = ColoredBox(
      color: context.scheme.surfaceContainerLow,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!masked && url != null && url.isNotEmpty)
            Tooltip(
              message: context.l10n.desktopOpenFullImage,
              child: InkWell(
                key: const ValueKey('inspiration-enlarge-image'),
                mouseCursor: SystemMouseCursors.zoomIn,
                onTap: () => showImageProviderPreview(
                  context,
                  title: entry.name,
                  image: url.startsWith('http')
                      ? RemoteImageProvider(
                          url,
                          version: RemoteImageStore.versionOf(url),
                        )
                      : RevisedFileImage(File(url), entry.createdAt),
                ),
                child: preview,
              ),
            )
          else
            preview,
          if (masked)
            Center(
              child: FilledButton.tonalIcon(
                onPressed: () {
                  widget.reveal(entry);
                  setState(() {});
                },
                icon: const Icon(Icons.visibility_outlined),
                label: Text(context.l10n.desktopClickToShowOriginal),
              ),
            ),
        ],
      ),
    );
    if (images.length <= 1) return art;
    return Column(
      children: [
        Expanded(child: SizedBox.expand(child: art)),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              key: const ValueKey('oc-prev-image'),
              tooltip: MaterialLocalizations.of(context).previousPageTooltip,
              onPressed: imageIndex == 0
                  ? null
                  : () => setState(() => imageIndex--),
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${imageIndex + 1} / ${images.length}'),
            IconButton(
              key: const ValueKey('oc-next-image'),
              tooltip: MaterialLocalizations.of(context).nextPageTooltip,
              onPressed: imageIndex + 1 == images.length
                  ? null
                  : () => setState(() => imageIndex++),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }

  Widget _description(TagEntry entry) => Padding(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (entry.tags.isNotEmpty) ...[
          Text(
            context.l10n.tagLabel,
            style: context.texts.labelMedium?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(entry.tags.join(' · '), style: context.texts.bodyMedium),
          const SizedBox(height: 16),
        ],
        Text(context.l10n.positivePrompt, style: context.texts.titleSmall),
        const SizedBox(height: 6),
        PromptChips.single(
          entry.positive,
          key: ValueKey('positive-${entry.id}'),
        ),
        if (entry.negative.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(context.l10n.negativePrompt, style: context.texts.titleSmall),
          const SizedBox(height: 6),
          PromptChips.single(
            entry.negative,
            key: ValueKey('negative-${entry.id}'),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final entry = widget.entries[index];
    final hasArt = tagCategoryDef(entry.category).hasPreview;
    final selected = widget.selected.contains(entry.id);
    final apply = Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
      child: FilledButton.icon(
        key: const ValueKey('inspiration-detail-select'),
        onPressed: () => Navigator.pop(context, entry),
        icon: Icon(
          selected ? Icons.remove_circle_outline : Icons.check,
          size: 18,
        ),
        label: Text(
          selected
              ? context.l10n.sidebarDeselectAndReturn
              : context.l10n.sidebarSelectAndReturn,
        ),
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
          key: const ValueKey('inspiration-prompt-detail'),
          backgroundColor: context.scheme.surfaceContainerLowest,
          insetPadding: const EdgeInsets.all(20),
          clipBehavior: Clip.antiAlias,
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 560),
          child: SizedBox(
            width: 720,
            height: 520,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${widget.scope} / ${widget.categoryLabel}',
                              style: context.texts.labelSmall?.copyWith(
                                color: context.scheme.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              entry.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.texts.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const CloseButton(),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      final wide = hasArt && bounds.maxWidth >= 500;
                      final details = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              key: ValueKey(entry.id),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (hasArt && !wide)
                                    SizedBox(
                                      height: math.min(
                                        205,
                                        bounds.maxHeight * .42,
                                      ),
                                      child: _art(entry),
                                    ),
                                  _description(entry),
                                ],
                              ),
                            ),
                          ),
                          apply,
                        ],
                      );
                      if (!wide) return details;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(flex: 5, child: _art(entry)),
                          const VerticalDivider(width: 1),
                          Expanded(flex: 4, child: details),
                        ],
                      );
                    },
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: context.l10n.sidebarPreviousEntry,
                        onPressed: index == 0 ? null : () => _move(-1),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Text(
                        '${index + 1} / ${widget.entries.length}',
                        style: context.texts.labelMedium,
                      ),
                      IconButton(
                        tooltip: context.l10n.sidebarNextEntry,
                        onPressed: index == widget.entries.length - 1
                            ? null
                            : () => _move(1),
                        icon: const Icon(Icons.chevron_right),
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

Future<void> showInspirationCardMenu(
  BuildContext context,
  Offset position, {
  ValueChanged<InspirationEntryAction>? onMenu,
  VoidCallback? onBlockCharacter,
  VoidCallback? onBlockAuthor,
  String? blockEntryLabel,
}) async {
  final l = context.l10n;
  PopupMenuItem<InspirationEntryAction> item(
    IconData icon,
    String label, {
    InspirationEntryAction? action,
    VoidCallback? onTap,
  }) => PopupMenuItem(
    value: action,
    onTap: onTap == null
        ? null
        : () {
            if (context.mounted) onTap();
          },
    height: 40,
    child: Row(
      children: [
        Icon(icon, size: 18, color: context.scheme.onSurfaceVariant),
        const SizedBox(width: 10),
        Flexible(child: Text(label)),
      ],
    ),
  );
  final chosen = await showDesktopPointerMenu<InspirationEntryAction>(
    context,
    position,
    items: [
      if (onMenu != null) ...[
        item(Icons.edit_outlined, l.edit, action: InspirationEntryAction.edit),
        item(
          Icons.copy_outlined,
          l.copyPrompt,
          action: InspirationEntryAction.copy,
        ),
        item(
          Icons.visibility_outlined,
          l.viewPrompt,
          action: InspirationEntryAction.view,
        ),
      ],
      if (onMenu != null && onBlockCharacter != null) const PopupMenuDivider(),
      if (onBlockCharacter != null)
        item(
          Icons.person_off_outlined,
          blockEntryLabel ?? l.blockOcCharacter,
          onTap: onBlockCharacter,
        ),
      if (onBlockAuthor != null)
        item(Icons.block_outlined, l.blockOcAuthor, onTap: onBlockAuthor),
    ],
  );
  if (context.mounted && chosen != null) onMenu?.call(chosen);
}

class InspirationEntryCard extends StatelessWidget {
  const InspirationEntryCard({
    super.key,
    required this.entry,
    required this.preview,
    required this.width,
    required this.selected,
    required this.masked,
    required this.onSelect,
    this.onFavorite,
    this.selectionNumber,
    this.showFavoriteBadge = false,
    this.compactStyle = false,
    this.blocklist = false,
    this.onReveal,
    this.providerDecorator,
    this.onMenu,
    this.onBlockCharacter,
    this.onBlockAuthor,
  });
  final TagEntry entry;
  final String? preview;
  final double width;
  final bool selected, masked;
  final VoidCallback onSelect;
  final VoidCallback? onFavorite, onReveal;
  final VoidCallback? onBlockCharacter, onBlockAuthor;
  final int? selectionNumber;
  final bool showFavoriteBadge, compactStyle;
  final bool blocklist;
  final RemoteImageProviderDecorator? providerDecorator;
  final ValueChanged<InspirationEntryAction>? onMenu;

  static int styleColumns(double availableWidth, TextScaler scale, double gap) {
    final minWidth = scale.scale(150).clamp(150.0, 180.0);
    return ((availableWidth + gap) / (minWidth + gap)).floor().clamp(1, 12);
  }

  static double extent(
    TagCategoryDef category,
    double width,
    TextScaler scale, {
    bool blocklist = false,
    bool compactStyle = false,
  }) {
    if (compactStyle) {
      return width / category.previewAspect + 12 + scale.scale(18);
    }
    final aspect = category.hasPreview
        ? math.max(kInspirationPortraitCardAspect, category.previewAspect)
        : 1.5;
    return math.max(category.hasPreview ? 56.0 : 98.0, width / aspect) +
        (blocklist ? 16 + scale.scale(20) : 25 + scale.scale(32));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final blocked = blocklist && selected;
    final art = tagCategoryDef(entry.category).hasPreview
        ? TagCardPreview(
            name: entry.name,
            url: preview,
            mosaic: masked,
            alignment: entry.category == TagCategory.character
                ? Alignment.topCenter
                : Alignment.center,
            decodeWidth: width,
            providerDecorator: providerDecorator,
          )
        : TagTextPreview(
            text: entry.positive,
            padding: const EdgeInsets.fromLTRB(10, 37, 10, 6),
          );
    return LibraryCardSurface(
      key: ValueKey('inspiration-card-${entry.id}'),
      selected: selected,
      child: InkWell(
        onTap: onSelect,
        onSecondaryTapDown: onMenu == null
            ? null
            : (details) => showInspirationCardMenu(
                context,
                details.globalPosition,
                onMenu: onMenu,
                onBlockCharacter: onBlockCharacter,
                onBlockAuthor: onBlockAuthor,
                blockEntryLabel: entry.category == TagCategory.artist
                    ? context.l10n.blockPublicStyle
                    : null,
              ),
        onLongPress: onMenu == null
            ? null
            : () => onMenu!(InspirationEntryAction.view),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (blocked) ...[
                    ClipRect(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(
                          sigmaX: 7,
                          sigmaY: 7,
                          tileMode: TileMode.clamp,
                        ),
                        child: art,
                      ),
                    ),
                    ColoredBox(color: scheme.surface.withValues(alpha: .55)),
                    Center(
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: scheme.surfaceContainerLowest,
                          shape: const StadiumBorder(),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          child: Text(
                            context.l10n.blocklistBlocked,
                            style: context.texts.labelMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ] else
                    art,
                  if (masked && !blocked)
                    Center(
                      child: Tooltip(
                        message: context.l10n.desktopClickToShowOriginal,
                        child: ActionChip(
                          key: ValueKey('inspiration-reveal-${entry.id}'),
                          onPressed: onReveal ?? onSelect,
                          label: const Icon(
                            Icons.visibility_off_outlined,
                            size: 18,
                          ),
                          visualDensity: VisualDensity.compact,
                          backgroundColor: scheme.surface,
                        ),
                      ),
                    ),
                  Positioned(
                    top: 4,
                    left: 4,
                    child: Semantics(
                      checked: selected,
                      child: IconButton(
                        key: ValueKey('inspiration-select-${entry.id}'),
                        tooltip: blocklist
                            ? entry.name
                            : selected
                            ? context.l10n.clearSelection
                            : context.l10n.sidebarPickEntry,
                        onPressed: onSelect,
                        style: IconButton.styleFrom(
                          fixedSize: const Size.square(30),
                          minimumSize: Size.zero,
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: LibrarySelectionMark(
                          selected: selected,
                          number: selectionNumber,
                        ),
                      ),
                    ),
                  ),
                  if (onFavorite != null)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: IconButton(
                        key: ValueKey('inspiration-star-${entry.id}'),
                        tooltip: entry.isFavorite
                            ? context.l10n.unfavorite
                            : context.l10n.favorites,
                        onPressed: onFavorite,
                        style: IconButton.styleFrom(
                          backgroundColor: scheme.surfaceContainerLowest
                              .withValues(alpha: .94),
                          foregroundColor: entry.isFavorite
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                          fixedSize: const Size.square(27),
                          minimumSize: Size.zero,
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: Icon(
                          entry.isFavorite
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          size: 18,
                        ),
                      ),
                    )
                  else if (showFavoriteBadge && entry.isFavorite)
                    Positioned(
                      top: 7,
                      right: 7,
                      child: Tooltip(
                        message: context.l10n.favorites,
                        child: CircleAvatar(
                          radius: 12,
                          backgroundColor: scheme.surfaceContainerLowest,
                          child: Icon(
                            Icons.star_rounded,
                            size: 16,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ColoredBox(
              color: selectionNumber != null || blocked
                  ? scheme.primary.withValues(alpha: .07)
                  : Colors.transparent,
              child: blocklist
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  : InspirationCardCaption(
                      name: entry.name,
                      tags: entry.tags,
                      entryId: entry.id,
                      compactStyle: compactStyle,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Every cover ends at the same height, including entries without tags.
class InspirationCardCaption extends StatelessWidget {
  const InspirationCardCaption({
    super.key,
    required this.name,
    this.tags = const [],
    this.entryId,
    this.compactStyle = false,
  });
  final String name;
  final List<String> tags;
  final String? entryId;
  final bool compactStyle;

  @override
  Widget build(BuildContext context) {
    final titleStyle = context.texts.titleSmall!.copyWith(
      fontWeight: FontWeight.w700,
    );
    if (compactStyle) {
      final details = tags.where((tag) => !isStyleGroupTag(tag));
      return Tooltip(
        message: [name, if (details.isNotEmpty) details.join(' · ')].join('\n'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: titleStyle.copyWith(fontSize: 13, height: 1.25),
          ),
        ),
      );
    }
    final tagStyle = context.texts.labelSmall!.copyWith(
      color: context.scheme.onSurfaceVariant,
    );
    final label = tags.join(' · ');
    const padding = EdgeInsets.fromLTRB(9, 6, 7, 4);
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
            strutStyle: StrutStyle.fromTextStyle(
              titleStyle,
              forceStrutHeight: true,
            ),
          ),
          Tooltip(
            message: label,
            child: Text(
              label.isEmpty ? ' ' : label,
              key: entryId == null
                  ? null
                  : ValueKey('inspiration-tags-$entryId'),
              semanticsLabel: label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tagStyle,
              strutStyle: StrutStyle.fromTextStyle(
                tagStyle,
                forceStrutHeight: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
