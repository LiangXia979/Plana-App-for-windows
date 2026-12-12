import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/l10n.dart';
import '../generate/widgets/common.dart' show hintSnack;
import 'tag_library.dart';
import 'tag_models.dart';
import 'widgets/tag_card.dart' show TagCardPreview;

/// Choosing an example must not rewrite the original prompt, recipe or tags.
/// When updating a variant explicitly, [entry] already has the proposed edits.
Future<TagEntry?> saveStyleExample(
  BuildContext context,
  TagEntry entry,
  Uint8List image, {
  bool update = false,
}) async {
  final library = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(tagLibraryProvider.notifier);
  final previews = entry.previews;
  final full = previews.length >= 4;
  int? target = full ? null : previews.length;
  var cover = previews.isEmpty;
  var busy = false;

  return showDialog<TagEntry>(
    context: context,
    barrierDismissible: false,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) {
        final l = context.l10n;
        final scheme = context.scheme;
        Future<void> save() async {
          final index = target!;
          setDialogState(() => busy = true);
          try {
            final paths = [...previews];
            final file = await TagLibrary.savePreviewBytes(
              entry.id,
              index,
              image,
            );
            if (index < paths.length) {
              paths[index] = file;
            } else {
              paths.add(file);
            }
            if (cover && index > 0) paths.insert(0, paths.removeAt(index));
            final result = entry.copyWith(previews: paths);
            await library.upsert(result, requirePersistence: true);
            if (!context.mounted) return;
            Navigator.pop(context, result);
            hintSnack(
              context,
              update
                  ? l.savedToNamed(entry.name)
                  : l.styleCoverAdded(entry.name),
              icon: Icons.check_circle_outline,
            );
          } on Exception catch (error) {
            if (!context.mounted) return;
            setDialogState(() => busy = false);
            hintSnack(context, '$error', icon: Icons.error_outline);
          }
        }

        return PopScope(
          canPop: !busy,
          child: AlertDialog(
            key: const ValueKey('style-example-dialog'),
            scrollable: true,
            title: Text(update ? l.styleUpdateOriginal : l.styleAddExample),
            content: SizedBox(
              width: 416,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    update
                        ? l.styleUpdateDetails(entry.name)
                        : l.styleExisting(entry.name),
                  ),
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: ColoredBox(
                      color: scheme.surfaceContainerHigh,
                      child: Image.memory(
                        image,
                        height: 210,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  if (full) ...[
                    const SizedBox(height: 12),
                    Text(l.styleFull, style: context.texts.bodyMedium),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (var i = 0; i < previews.length; i++)
                          Expanded(
                            child: GestureDetector(
                              key: ValueKey('style-replace-$i'),
                              onTap: busy
                                  ? null
                                  : () => setDialogState(() => target = i),
                              child: Container(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: target == i
                                        ? scheme.primary
                                        : Colors.transparent,
                                    width: 3,
                                  ),
                                ),
                                child: AspectRatio(
                                  aspectRatio: 1.35,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: TagCardPreview(
                                      url: previews[i],
                                      name: entry.name,
                                      decodeWidth: 140,
                                      overlay: i == 0
                                          ? const Align(
                                              alignment: Alignment.topRight,
                                              child: Icon(
                                                Icons.star,
                                                color: Colors.amber,
                                                size: 18,
                                              ),
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (previews.isNotEmpty)
                    CheckboxListTile(
                      key: const ValueKey('style-set-cover'),
                      value: target == 0 || cover,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(l.setAsCover),
                      onChanged: busy || target == 0
                          ? null
                          : (v) => setDialogState(() => cover = v!),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: Text(l.cancel),
              ),
              FilledButton(
                key: const ValueKey('style-example-save'),
                onPressed: busy || target == null ? null : save,
                child: Text(
                  update
                      ? l.styleUpdateOriginal
                      : full
                      ? l.replace
                      : l.styleAddExample,
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
