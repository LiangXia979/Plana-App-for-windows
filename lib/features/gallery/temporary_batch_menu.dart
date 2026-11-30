import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/store/app_stores.dart';
import '../../core/ui/desktop_popover.dart';
import '../../l10n/l10n.dart';
import 'temporary_gallery_state.dart';

enum TemporaryBatchAction { fileAll, pick }

class TemporaryBatchMenu extends StatelessWidget {
  const TemporaryBatchMenu({
    super.key,
    required this.canvas,
    required this.targetLabel,
    required this.onSelected,
  });

  final String canvas, targetLabel;
  final ValueChanged<TemporaryBatchAction>? onSelected;

  Future<void> _open(BuildContext anchor) async {
    final container = ProviderScope.containerOf(anchor, listen: false);
    final action = await showDesktopPopover<TemporaryBatchAction>(
      anchor,
      width: 318,
      preferAbove: true,
      alignStart: true,
      builder: (_) => UncontrolledProviderScope(
        container: container,
        child: _TemporaryBatchChoices(canvas: canvas, targetLabel: targetLabel),
      ),
    );
    if (action != null) onSelected?.call(action);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme, l = context.l10n;
    return OutlinedButton(
      key: const ValueKey('temporary-batch-menu'),
      onPressed: onSelected == null ? null : () => _open(context),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(32, 32),
        foregroundColor: c.onPrimaryContainer,
        backgroundColor: Color.alphaBlend(
          c.primary.withValues(alpha: .10),
          c.surfaceContainerLowest,
        ),
        side: BorderSide(color: c.primary.withValues(alpha: .72)),
        shape: const StadiumBorder(),
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.checklist_rtl_outlined, size: 16),
          const SizedBox(width: 4),
          Text(
            l.desktopBatchProcessing,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: c.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 2),
          const Icon(Icons.expand_more, size: 14),
        ],
      ),
    );
  }
}

class _TemporaryBatchChoices extends ConsumerWidget {
  const _TemporaryBatchChoices({
    required this.canvas,
    required this.targetLabel,
  });
  final String canvas, targetLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n, theme = Theme.of(context);
    final active = ref.watch(temporaryCanvasProvider) == canvas;
    final images = ref.watch(creationGalleryFor(canvas)).results;
    final store = ref.read(appStoresProvider).temporaryGallery;
    final fresh = images.where((r) => !store.isPromoted(r.id)).length;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 5, 10, 5),
            child: Text(
              l.temporaryBatchCanvas(images.length),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          _BatchChoice(
            icon: Icons.drive_file_move_outline,
            label: l.temporaryBatchMoveTo(targetLabel),
            detail: l.temporaryBatchMoveHint,
            badge: l.temporaryUnfiledCount(fresh),
            onTap: active && fresh > 0
                ? () => Navigator.pop(context, TemporaryBatchAction.fileAll)
                : null,
          ),
          _BatchChoice(
            icon: Icons.check_box_outlined,
            label: l.temporaryBatchPick,
            detail: l.temporaryBatchPickHint,
            onTap: active && images.isNotEmpty
                ? () => Navigator.pop(context, TemporaryBatchAction.pick)
                : null,
          ),
        ],
      ),
    );
  }
}

class _BatchChoice extends StatelessWidget {
  const _BatchChoice({
    required this.icon,
    required this.label,
    required this.detail,
    this.badge,
    required this.onTap,
  });
  final IconData icon;
  final String label, detail;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Opacity(
        opacity: onTap == null ? .5 : 1,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          hoverColor: c.primary.withValues(alpha: .08),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: c.primary.withValues(alpha: .06),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: c.outlineVariant.withValues(alpha: .65),
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: 18,
                    color: badge == null ? c.onSurfaceVariant : c.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (badge != null) ...[
                            const SizedBox(width: 4),
                            _CountBadge(text: badge!),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.onSurfaceVariant,
                        ),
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

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: c.primaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        child: Text(
          text,
          style: theme.textTheme.labelSmall?.copyWith(
            color: c.onPrimaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
