import '../../../l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../editor/editor_page.dart';
import '../../editor/editor_state.dart';
import '../../editor/widgets/prompt_fullscreen_dialog.dart';

/// A persistent, independent editor session for each sidebar prompt.
class DesktopPromptCard extends StatefulWidget {
  const DesktopPromptCard({
    super.key,
    this.charId,
    this.sectionId,
    this.framed = true,
    this.scrollAnchor,
  });
  final bool framed;
  final String? charId;
  final String? sectionId;
  final GlobalKey? scrollAnchor;

  @override
  State<DesktopPromptCard> createState() => _DesktopPromptCardState();
}

class _DesktopPromptCardState extends State<DesktopPromptCard>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final editor = ProviderScope(
      overrides: [
        editorProvider.overrideWith(
          () => EditorNotifier(immediateWriteBack: true),
        ),
      ],
      child: EditorPage(
        positive: true,
        charId: widget.charId,
        sectionId: widget.sectionId,
        embedded: true,
        scrollAnchor: widget.scrollAnchor,
      ),
    );
    if (!widget.framed || widget.charId != null || widget.sectionId != null) {
      return editor;
    }
    return Material(
      color: context.scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: context.scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: const EdgeInsets.all(12), child: editor),
    );
  }
}

Future<void> showDesktopPromptEditor(
  BuildContext context,
  WidgetRef ref, {
  String? charId,
  String? sectionId,
}) => openPromptStudio(context, charId: charId, sectionId: sectionId);

/// Secondary commands shared by the prompt and character headers.
class PromptMoreButton extends StatelessWidget {
  const PromptMoreButton({
    super.key,
    required this.items,
    required this.clearLabel,
    this.onClear,
    this.focusClear = false,
  });

  final List<Widget> items;
  final String clearLabel;
  final VoidCallback? onClear;
  final bool focusClear;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    consumeOutsideTap: true,
    menuChildren: [
      ...items,
      if (onClear != null) ...[
        if (items.isNotEmpty) const Divider(height: 8),
        MenuItemButton(
          autofocus: focusClear,
          leadingIcon: const Icon(Icons.delete_sweep_outlined, size: 18),
          style: MenuItemButton.styleFrom(
            foregroundColor: context.scheme.error,
          ),
          onPressed: onClear,
          child: Text(clearLabel),
        ),
      ],
    ],
    builder: (context, menu, _) => IconButton(
      tooltip: context.l10n.more,
      icon: const Icon(Icons.more_horiz, size: 19),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      constraints: const BoxConstraints.tightFor(width: 28, height: 32),
      padding: EdgeInsets.zero,
      onPressed: menu.isOpen ? menu.close : menu.open,
    ),
  );
}

/// Opens the selected prompt in the full-window studio.
class PromptFullscreenButton extends ConsumerWidget {
  const PromptFullscreenButton({super.key, this.charId, this.sectionId});

  final String? charId;
  final String? sectionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IconButton(
      tooltip: context.l10n.desktopOpenFullScreenPromptEditor,
      icon: const Icon(Icons.open_in_full, size: 16),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      constraints: const BoxConstraints.tightFor(width: 26, height: 32),
      padding: EdgeInsets.zero,
      onPressed: () => showDesktopPromptEditor(
        context,
        ref,
        charId: charId,
        sectionId: sectionId,
      ),
    );
  }
}
