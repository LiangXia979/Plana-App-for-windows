import '../../../l10n/l10n.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/desktop.dart';
import '../../../core/store/app_stores.dart';
import '../../../core/ui/external_image_drag.dart';
import '../../../core/ui/image_drop.dart';
import '../../gallery/result_clipboard.dart' show prepareImageTransfer;
import '../../gallery/save_settings.dart' show saveSettingsProvider;
import '../../generate/widgets/reference_image_preview.dart';
import '../llm/llm_image.dart' show imageMimeOf;

/// Pending and sent attachments share the canvas export policy. The current
/// attachment bytes include saved markup, even when the draft is still editable.
class AssistantAttachmentDrag extends ConsumerWidget {
  const AssistantAttachmentDrag({
    super.key,
    required this.isDraft,
    required this.bytes,
    required this.child,
  });

  static const draftSource = 'assistant-draft-attachment';
  final bool isDraft;
  final Uint8List bytes;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(desktopModeProvider)) return child;
    final snapshot = bytes;
    Future<Uint8List> load() async => snapshot;
    return ExternalImageDrag(
      data: ImageDropPayload.image(
        source: isDraft ? draftSource : 'assistant-message-attachment',
        name: 'plana_assistant.${imageMimeOf(snapshot).split('/').last}',
        load: load,
      ),
      prepare: () => prepareImageTransfer(
        load: load,
        settings: ref.read(saveSettingsProvider.future),
        name: 'plana_assistant_${DateTime.now().millisecondsSinceEpoch}',
      ),
      feedback: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(
          snapshot,
          width: 96,
          height: 96,
          cacheWidth: 192,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        ),
      ),
      child: child,
    );
  }
}

/// An attachment stored with a sent message; preview its bytes, not its thumbnail.
class AssistantMessageImage extends ConsumerStatefulWidget {
  const AssistantMessageImage({
    super.key,
    required this.imageHash,
    required this.title,
    this.onAnnotate,
  });

  final String imageHash;
  final String title;
  final Future<bool> Function(Uint8List)? onAnnotate;

  @override
  ConsumerState<AssistantMessageImage> createState() =>
      _AssistantMessageImageState();
}

class _AssistantMessageImageState extends ConsumerState<AssistantMessageImage> {
  late Future<Uint8List?> _image;
  bool _previewOpen = false;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  @override
  void didUpdateWidget(covariant AssistantMessageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageHash != widget.imageHash) _loadImage();
  }

  void _loadImage() {
    _image = ref.read(appStoresProvider).assistant.image(widget.imageHash);
  }

  Future<void> _openImage(Uint8List bytes) async {
    if (_previewOpen) return;
    _previewOpen = true;
    try {
      final annotate = widget.onAnnotate;
      await showReferenceImagePreview(
        context,
        image: bytes,
        title: widget.title,
        dismissOnMarginTap: ref.read(desktopModeProvider),
        onAnnotate: annotate == null ? null : () => annotate(bytes),
      );
    } finally {
      _previewOpen = false;
    }
  }

  Widget _unavailable() => Tooltip(
    message: l10nNow.desktopImageTemporarilyUnavailable,
    child: SizedBox(
      width: 96,
      height: 96,
      child: Icon(Icons.broken_image_outlined),
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    key: ValueKey(widget.imageHash),
    future: _image,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const SizedBox(width: 96, height: 96);
      }
      final bytes = snapshot.data;
      if (bytes == null || bytes.isEmpty) return _unavailable();
      return AssistantAttachmentDrag(
        isDraft: false,
        bytes: bytes,
        child: Tooltip(
          message: l10nNow.desktopViewOriginal,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => unawaited(_openImage(bytes)),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(
                bytes,
                width: 96,
                height: 96,
                cacheWidth: 192,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _unavailable(),
              ),
            ),
          ),
        ),
      );
    },
  );
}
