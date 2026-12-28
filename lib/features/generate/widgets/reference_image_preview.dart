import '../../../l10n/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../../../core/theme/app_theme.dart';
import '../../gallery/image_transfer_button.dart';

/// Views the original reference bytes without changing generation parameters.
Future<void> showReferenceImagePreview(
  BuildContext context, {
  required Uint8List image,
  required String title,
  bool dismissOnMarginTap = false,
  Future<bool> Function()? onAnnotate,
}) => showImageProviderPreview(
  context,
  image: MemoryImage(image),
  title: title,
  errorMessage: context.l10n.createRefReadError,
  dismissOnMarginTap: dismissOnMarginTap,
  onAnnotate: onAnnotate,
);

/// Uses the original image provider, independently of any thumbnail decode size.
Future<void> showImageProviderPreview(
  BuildContext context, {
  required ImageProvider image,
  required String title,
  String? errorMessage,
  bool dismissOnMarginTap = false,
  Future<bool> Function()? onAnnotate,
}) => showDialog<void>(
  context: context,
  requestFocus: true,
  builder: (_) => _ReferenceImagePreview(
    image: image,
    title: title,
    dismissOnMarginTap: dismissOnMarginTap,
    onAnnotate: onAnnotate,
    errorMessage:
        errorMessage ?? context.l10n.desktopThisImageIsTemporarilyUnavailable,
  ),
);

class _ReferenceImagePreview extends StatefulWidget {
  const _ReferenceImagePreview({
    required this.image,
    required this.title,
    required this.errorMessage,
    required this.dismissOnMarginTap,
    this.onAnnotate,
  });

  final ImageProvider image;
  final String title;
  final String errorMessage;
  final bool dismissOnMarginTap;
  final Future<bool> Function()? onAnnotate;

  @override
  State<_ReferenceImagePreview> createState() => _ReferenceImagePreviewState();
}

class _ReferenceImagePreviewState extends State<_ReferenceImagePreview> {
  final _transform = TransformationController();
  Offset _doubleTapPosition = Offset.zero;

  void _reset() => _transform.value = Matrix4.identity();

  void _doubleTap() {
    if (_transform.value.getMaxScaleOnAxis() > 1.01) {
      _reset();
      return;
    }
    const scale = 2.5;
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        _doubleTapPosition.dx * (1 - scale),
        _doubleTapPosition.dy * (1 - scale),
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  Widget _zoomOnDoubleTap(Widget child) => GestureDetector(
    onDoubleTapDown: (details) => _doubleTapPosition = details.localPosition,
    onDoubleTap: _doubleTap,
    child: child,
  );

  Widget _withDismissibleMargin(Widget child) {
    if (!widget.dismissOnMarginTap) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () {
            if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context);
          },
        ),
        child,
      ],
    );
  }

  Widget _viewer() {
    final viewer = InteractiveViewer(
      transformationController: _transform,
      maxScale: 8,
      child: SizedBox.expand(
        child: Image(
          image: widget.image,
          key: const ValueKey('reference-preview-image'),
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          frameBuilder: (_, child, frame, synchronous) {
            if (!synchronous && frame == null) {
              return Center(child: Text(l10nNow.desktopLoadingImage));
            }
            if (!widget.dismissOnMarginTap) return child;
            // Fit the decoded frame itself so only the painted image intercepts
            // taps. Both the image and its margins pan and zoom together.
            return _withDismissibleMargin(
              _zoomOnDoubleTap(FittedBox(fit: BoxFit.contain, child: child)),
            );
          },
          errorBuilder: (_, _, _) => Center(child: Text(widget.errorMessage)),
        ),
      ),
    );
    return widget.dismissOnMarginTap ? viewer : _zoomOnDoubleTap(viewer);
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    key: const ValueKey('reference-image-preview'),
    constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 800),
    insetPadding: const EdgeInsets.all(20),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: 1100,
      height: 800,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.texts.titleMedium,
                  ),
                ),
                if (widget.onAnnotate case final annotate?)
                  IconButton(
                    key: const ValueKey('assistant-annotate-copy'),
                    tooltip: context.l10n.assistantMarkupCopy,
                    onPressed: () async {
                      if (await annotate() &&
                          context.mounted &&
                          ModalRoute.isCurrentOf(context) == true) {
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(Icons.draw_outlined),
                  ),
                IconButton(
                  tooltip: l10nNow.desktopFitToWindow,
                  onPressed: _reset,
                  icon: const Icon(Icons.fit_screen),
                ),
                if (defaultTargetPlatform == TargetPlatform.windows)
                  if (widget.image case final MemoryImage image)
                    ImageTransferButton(load: () async => image.bytes)
                  else if (widget.image case final FileImage image)
                    ImageTransferButton(load: () => image.file.readAsBytes()),
                IconButton(
                  tooltip: l10nNow.desktopClosePreview,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Expanded(
            child: _withDismissibleMargin(
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ColoredBox(
                    color: context.scheme.surfaceContainerLowest,
                    child: _viewer(),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              l10nNow.desktopScrollToZoomDragToPanDoubleClick,
              textAlign: TextAlign.center,
              style: context.texts.bodySmall!.copyWith(
                color: context.scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
