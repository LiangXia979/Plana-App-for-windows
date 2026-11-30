import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/l10n.dart';
import '../generate/display_names.dart';
import '../generate/generate_state.dart';
import '../generate/widgets/common.dart' show ParamSlider, hintSnack;
import 'naiv4vibe_codec.dart' show kEncodingKeyLabel;
import 'vibe_detail_dialog.dart';
import 'vibe_library.dart';

const _encOkColor = FixedSemantic.ok;

class VibeDetailSheet extends ConsumerStatefulWidget {
  const VibeDetailSheet({
    super.key,
    required this.entryId,
    required this.desktop,
    required this.onExport,
    required this.onDelete,
    required this.onToggle,
  });

  final String entryId;
  final bool desktop;
  final Future<void> Function(VibeEntry) onExport, onDelete, onToggle;

  @override
  ConsumerState<VibeDetailSheet> createState() => _VibeDetailSheetState();
}

class _VibeDetailSheetState extends ConsumerState<VibeDetailSheet> {
  late final _library = ref.read(vibeLibraryProvider.notifier);
  final _name = TextEditingController();
  bool _renaming = false;
  bool _showFull = false;
  bool _acting = false;
  bool _dirty = false;
  double? _strength, _ie;
  Future<void> _saved = Future.value();
  Future<Uint8List?>? _imageFuture;
  Future<List<({String modelKey, double? ie})>>? _encFuture;

  Future<void> _trackSave(Future<void> write) {
    return _saved = write.catchError((Object error) {
      if (mounted) {
        hintSnack(
          context,
          context.l10n.saveFailedWith('$error'),
          icon: Icons.error_outline,
        );
      }
    });
  }

  Future<void> _saveDefaults() {
    if (!_dirty) return _saved;
    _dirty = false;
    return _trackSave(
      _library.updateMeta(
        widget.entryId,
        defaultStrength: _strength,
        defaultInfoExtracted: _ie,
      ),
    );
  }

  @override
  void dispose() {
    // Closing the route while a slider still owns the pointer commits its last value.
    _saveDefaults();
    _name.dispose();
    super.dispose();
  }

  VibeEntry? get _currentEntry => ref
      .read(vibeLibraryProvider)
      .value
      ?.where((e) => e.id == widget.entryId)
      .firstOrNull;

  bool _inGenerate(VibeEntry e) => ref
      .read(generateProvider)
      .vibes
      .any(
        (v) =>
            v.sourceId == e.id ||
            (e.imageHash != null && e.imageHash == v.imageHash),
      );

  void _startRename(VibeEntry entry) {
    final shown = vibeDisplayName(context.l10n, entry.name);
    _name.value = TextEditingValue(
      text: shown,
      selection: TextSelection(baseOffset: 0, extentOffset: shown.length),
    );
    setState(() => _renaming = true);
  }

  void _commitName(VibeEntry entry) {
    final name = _name.text.trim();
    setState(() => _renaming = false);
    if (name.isNotEmpty && name != vibeDisplayName(context.l10n, entry.name)) {
      _trackSave(_library.updateMeta(entry.id, name: name));
    }
  }

  Future<void> _act(Future<void> Function(VibeEntry) action) async {
    if (_acting) return;
    setState(() => _acting = true);
    try {
      await _saveDefaults();
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final entry = _currentEntry;
      if (entry != null) await action(entry);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _delete(VibeEntry entry) async {
    await widget.onDelete(entry);
    if (mounted &&
        _currentEntry == null &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  Future<void> _toggle(VibeEntry entry) async {
    if (!widget.desktop && _inGenerate(entry)) {
      hintSnack(
        context,
        context.l10n.alreadyInGenerate,
        icon: Icons.info_outline,
      );
      return;
    }
    await widget.onToggle(entry);
    if (mounted &&
        !widget.desktop &&
        _inGenerate(entry) &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = ref
        .watch(vibeLibraryProvider)
        .value
        ?.where((e) => e.id == widget.entryId)
        .firstOrNull;
    if (e == null) return const SizedBox.shrink();
    final inGenerate = ref.watch(
      generateProvider.select(
        (state) => state.vibes.any(
          (v) =>
              v.sourceId == e.id ||
              (e.imageHash != null && e.imageHash == v.imageHash),
        ),
      ),
    );
    if (e.hasImage) _imageFuture ??= _library.loadImageBytes(e);
    _encFuture ??= _library.encodingList(e);
    final size = e.sizeBytes > 0
        ? '${(e.sizeBytes / 1024 / 1024).toStringAsFixed(2)} MB'
        : '';
    final header = _header(e, size);
    final parameters = _parameters(e);
    final actions = _actions(inGenerate);
    if (widget.desktop) {
      return VibeDetailDialog(
        preview: _desktopPreview(e, size),
        header: header,
        parameters: parameters,
        actions: actions,
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: ColoredBox(
                color: context.scheme.surfaceContainerHigh,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: _image(e),
                ),
              ),
            ),
            const SizedBox(height: 12),
            header,
            const SizedBox(height: 14),
            parameters,
            const SizedBox(height: 16),
            actions,
          ],
        ),
      ),
    );
  }

  Widget _header(VibeEntry e, String size) {
    final label = vibeDisplayName(context.l10n, e.name);
    final info = [
      if (e.createdAt > 0) _fmtTime(e.createdAt),
      if (size.isNotEmpty) size,
      if (!e.hasImage) context.l10n.encodingOnlyNoImage,
    ].join(' · ');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (_renaming) ...[
                    Expanded(
                      child: CallbackShortcuts(
                        bindings: {
                          const SingleActivator(
                            LogicalKeyboardKey.escape,
                          ): () =>
                              setState(() => _renaming = false),
                        },
                        child: TextField(
                          autofocus: true,
                          controller: _name,
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: context.l10n.rename,
                            border: const OutlineInputBorder(),
                          ),
                          onSubmitted: (_) => _commitName(e),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.save,
                      onPressed: () => _commitName(e),
                      icon: const Icon(Icons.check, size: 18),
                    ),
                  ] else ...[
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.titleMedium!.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: context.l10n.rename,
                      onPressed: () => _startRename(e),
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.edit_outlined, size: 17),
                    ),
                  ],
                ],
              ),
              if (info.isNotEmpty)
                Text(
                  info,
                  style: context.texts.bodySmall!.copyWith(
                    color: context.scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        if (widget.desktop)
          IconButton(
            tooltip: context.l10n.close,
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close, size: 19),
          ),
      ],
    );
  }

  Widget _image(VibeEntry entry) {
    final scheme = context.scheme;
    return FutureBuilder<Uint8List?>(
      future: _imageFuture,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return SizedBox(
            height: 130,
            child: Center(
              child: snapshot.connectionState == ConnectionState.waiting
                  ? const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      entry.hasImage
                          ? Icons.broken_image_outlined
                          : Icons.data_object,
                      size: 36,
                      color: scheme.outline,
                    ),
            ),
          );
        }
        final image = Image.memory(
          bytes,
          fit: !widget.desktop || _showFull ? BoxFit.contain : BoxFit.cover,
          alignment: widget.desktop && !_showFull
              ? const Alignment(0, -.6)
              : Alignment.center,
          errorBuilder: (_, _, _) => Center(
            child: Icon(Icons.broken_image_outlined, color: scheme.outline),
          ),
        );
        if (!widget.desktop) return image;
        final label = _showFull
            ? context.l10n.vibePreviewFill
            : context.l10n.vibePreviewFull;
        return InkWell(
          onTap: () => setState(() => _showFull = !_showFull),
          child: Stack(
            fit: StackFit.expand,
            children: [
              image,
              Positioned(
                right: 8,
                bottom: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .64),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    child: Text(
                      label,
                      style: context.texts.labelSmall!.copyWith(
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _desktopPreview(VibeEntry e, String size) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: Material(
          color: context.scheme.surfaceContainerLowest,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: context.scheme.outlineVariant),
          ),
          child: _image(e),
        ),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: Text(
              e.hasImage
                  ? context.l10n.vibeOriginalPreview
                  : context.l10n.encodingOnlyNoImage,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodySmall,
            ),
          ),
          if (size.isNotEmpty) Text(size, style: context.texts.bodySmall),
        ],
      ),
    ],
  );

  Widget _parameters(VibeEntry e) {
    final tags = {kVibeFavoriteTag, ...e.tags, ..._library.knownTags};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _slider(e, strength: true),
        const SizedBox(height: 4),
        if (e.hasImage)
          _slider(e, strength: false)
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              context.l10n.ieFixedNoImage,
              style: context.texts.bodySmall,
            ),
          ),
        const SizedBox(height: 10),
        _encodings(e, context.scheme),
        if (widget.desktop) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(context.l10n.tagLabel, style: context.texts.labelLarge),
              for (final tag in tags)
                FilterChip(
                  label: Text(
                    tag == kVibeFavoriteTag ? context.l10n.favorites : tag,
                  ),
                  avatar: tag == kVibeFavoriteTag
                      ? const Icon(Icons.star_rounded, size: 15)
                      : null,
                  showCheckmark: false,
                  selected: e.tags.contains(tag),
                  selectedColor: context.scheme.primary,
                  labelStyle: TextStyle(
                    color: e.tags.contains(tag)
                        ? context.scheme.onPrimary
                        : context.scheme.onSurface,
                  ),
                  iconTheme: IconThemeData(
                    color: e.tags.contains(tag)
                        ? context.scheme.onPrimary
                        : context.scheme.onSurfaceVariant,
                  ),
                  shape: const StadiumBorder(),
                  onSelected: (_) => _trackSave(_library.toggleTag(e.id, tag)),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _slider(VibeEntry entry, {required bool strength}) {
    final value = strength
        ? (_strength ?? entry.defaultStrength ?? .6)
        : (_ie ?? entry.defaultInfoExtracted ?? 1.0);
    final initial = strength ? .6 : 1.0;
    final label = strength
        ? context.l10n.vibeDetailStrength
        : context.l10n.vibeDetailExtracted;
    void change(double v) {
      setState(() {
        if (strength) {
          _strength = v;
        } else {
          _ie = v;
        }
        _dirty = true;
      });
    }

    return ParamSlider(
      label: widget.desktop
          ? label
          : (strength
                ? context.l10n.defaultStrength
                : context.l10n.defaultInfoExtracted),
      labelSuffix: widget.desktop && !context.l10n.localeName.startsWith('en')
          ? (strength ? 'Strength' : 'Info Extracted')
          : null,
      value: value,
      divisions: 100,
      onChanged: change,
      onChangeEnd: (_) => _saveDefaults(),
      trailing: widget.desktop && (value - initial).abs() >= .005
          ? IconButton(
              tooltip: '${context.l10n.reset} ${initial.toStringAsFixed(2)}',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.restart_alt, size: 17),
              onPressed: () {
                change(initial);
                _saveDefaults();
              },
            )
          : null,
    );
  }

  Widget _actions(bool inGenerate) {
    final add = FilledButton.icon(
      onPressed: _acting ? null : () => _act(_toggle),
      icon: Icon(
        widget.desktop && inGenerate
            ? Icons.check
            : Icons.add_photo_alternate_outlined,
        size: 18,
      ),
      label: Text(
        widget.desktop && inGenerate
            ? context.l10n.alreadyInGenerate
            : context.l10n.addToGenerate,
      ),
    );
    final export = OutlinedButton.icon(
      onPressed: _acting ? null : () => _act(widget.onExport),
      icon: const Icon(Icons.ios_share, size: 16),
      label: Text(context.l10n.export),
    );
    final remove = OutlinedButton.icon(
      onPressed: _acting ? null : () => _act(_delete),
      icon: const Icon(Icons.delete_outline, size: 16),
      style: OutlinedButton.styleFrom(
        foregroundColor: context.scheme.error,
        side: BorderSide(color: context.scheme.error.withValues(alpha: .55)),
      ),
      label: Text(context.l10n.delete),
    );
    if (!widget.desktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          add,
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: export),
              const SizedBox(width: 8),
              Expanded(child: remove),
            ],
          ),
        ],
      );
    }
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Wrap(spacing: 6, children: [export, remove]),
        if (inGenerate)
          Tooltip(message: context.l10n.vibeRemoveFromPanel, child: add)
        else
          add,
      ],
    );
  }

  /// 编码状态:有无 + 已编码则逐条列出「模型 · 信息提取值」。
  /// 清单 = 文件自带 ∪ 内容寻址缓存(见 `encodingList`),所以用过之后新编出
  /// 来的也算数 —— 库列表那边走同一口径合并,两处不会再对不上。
  Widget _encodings(VibeEntry e, ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: FutureBuilder(
        future: _encFuture,
        builder: (context, snap) {
          final waiting = snap.connectionState == ConnectionState.waiting;
          final list = snap.data ?? const <({String modelKey, double? ie})>[];
          final has = list.isNotEmpty;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.memory,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        context.l10n.encodings,
                        style: context.texts.labelLarge,
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!waiting) ...[
                        Icon(
                          has
                              ? Icons.check_circle
                              : Icons.remove_circle_outline,
                          size: 15,
                          color: has ? _encOkColor : scheme.outline,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          waiting
                              ? context.l10n.checking
                              : has
                              ? context.l10n.encodedN(list.length)
                              : widget.desktop && e.hasImage
                              ? context.l10n.vibeEncodeOnGenerate
                              : context.l10n.notEncoded,
                          style: context.texts.labelMedium!.copyWith(
                            color: has ? _encOkColor : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              // 每条编码一行:左边模型,右边它当时的信息提取值
              for (final it in list) _encRow(it, scheme),
            ],
          );
        },
      ),
    );
  }

  Widget _encRow(({String modelKey, double? ie}) it, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(
        children: [
          const SizedBox(width: 26),
          Text(
            kEncodingKeyLabel[it.modelKey] ?? it.modelKey,
            style: context.texts.labelMedium!.copyWith(color: scheme.onSurface),
          ),
          const Spacer(),
          Text(
            // 文件里的老编码可能没记 params,IE 就是未知
            it.ie == null ? 'IE —' : 'IE ${it.ie!.toStringAsFixed(2)}',
            style: mono(context, size: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  static String _fmtTime(int ms) {
    if (ms <= 0) return '—';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}
