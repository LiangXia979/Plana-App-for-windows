import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/net/remote_image.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_skin.dart';
import '../../../core/theme/editor_theme.dart';
import '../../../core/util/haptics.dart';
import '../../generate/widgets/common.dart' show hintSnack;
import '../data/suggestions.dart';
import '../data/tag_completion.dart';
import 'completion_bar.dart' show suggestionGlyph;
import '../../../l10n/l10n.dart';

/// 补全条目的副标题(译文 / 来源),展开列表与详情弹窗共用。
String? suggestionSubtitle(Suggestion s) {
  switch (s.kind) {
    case SuggestionKind.character:
      return [
        transOf(s),
        s.source,
      ].whereType<String>().where((e) => e.isNotEmpty).join(' · ');
    case SuggestionKind.work:
      return transOf(s);
    case SuggestionKind.oc:
      return s.source;
    case SuggestionKind.tag:
      return transOf(s);
    case SuggestionKind.artist:
      return s.trans;
  }
}

/// 弹出标签 / 角色 / 作品的居中详情弹窗(附图轮播 + Wiki 摘要/别名 + 外链 + 使用/重抽)。
/// [showUse] 为 false 时不展示「使用」按钮(如权重面板查看已有标签)。
/// 点「使用」时返回选中的条目,其余关闭路径返回 null。
Future<Suggestion?> showSuggestionWikiDialog(
  BuildContext context, {
  required Suggestion suggestion,
  required Map<String, WikiPreview> cache,
  Future<Suggestion?> Function(Suggestion current)? onReroll,
  bool showUse = true,
}) => showDialog<Suggestion>(
  context: context,
  builder: (ctx) => Theme(
    data: editorTheme(ctx),
    child: _WikiDialog(
      suggestion: suggestion,
      subtitleOf: suggestionSubtitle,
      cache: cache,
      onReroll: onReroll,
      showUse: showUse,
    ),
  ),
);

/// 居中词典弹窗:两段式加载 Wiki(先英文摘要/别名,再异步补中文),可直达外链、重抽(随机模式)或使用。
class _WikiDialog extends ConsumerStatefulWidget {
  const _WikiDialog({
    required this.suggestion,
    required this.subtitleOf,
    required this.cache,
    this.onReroll,
    this.showUse = true,
  });

  final Suggestion suggestion;
  final String? Function(Suggestion) subtitleOf;
  final Map<String, WikiPreview> cache;
  final Future<Suggestion?> Function(Suggestion current)? onReroll;
  final bool showUse;

  @override
  ConsumerState<_WikiDialog> createState() => _WikiDialogState();
}

class _WikiDialogState extends ConsumerState<_WikiDialog> {
  late Suggestion _current = widget.suggestion;
  WikiPreview? _wiki;
  bool _loading = false;
  bool _rerolling = false;
  int _loadGen = 0;

  final PageController _imgPager = PageController();
  List<String> _images = const [];
  bool _imagesLoading = false;
  bool _safebooruTried = false;
  int _imgPage = 0;

  @override
  void initState() {
    super.initState();
    final gen = _prepareWikiFor(_current);
    if (gen != null) unawaited(_fetchWiki(_current.text, gen));
  }

  @override
  void dispose() {
    _imgPager.dispose();
    super.dispose();
  }

  /// 同步重置当前词条的 Wiki 与附图展示态;需要发网络请求时返回本次加载序号。
  int? _prepareWikiFor(Suggestion target) {
    final gen = ++_loadGen;
    _wiki = widget.cache[metaKey(target.text)];
    final cachedImgs = _wiki?.images ?? const <String>[];
    _images = cachedImgs;
    _imgPage = 0;
    _safebooruTried = false;
    if (_imgPager.hasClients) _imgPager.jumpToPage(0);
    final needSummary = _wiki == null;
    final needZh = _wiki != null && !(_wiki!.summaryZh?.isNotEmpty ?? false);
    final needImgs = cachedImgs.isEmpty;
    _loading = needSummary;
    _imagesLoading = needImgs;
    return (needSummary || needZh || needImgs) ? gen : null;
  }

  Future<void> _fetchWiki(String tag, int gen) async {
    final tc = ref.read(tagCompletionProvider);
    final key = metaKey(tag);
    var w = _wiki;
    if (w == null) {
      w = await tc.fetchWiki(tag);
      if (!mounted || gen != _loadGen) return;
      final imgs = w?.images ?? const <String>[];
      setState(() {
        _loading = false;
        if (w != null) {
          _wiki = w;
          widget.cache[key] = w;
        }
        if (imgs.isNotEmpty) {
          _images = imgs;
          _imagesLoading = false;
        }
      });
    }
    if (_images.isEmpty) {
      unawaited(_fallbackToSafebooru(tag, gen));
    }
    if (w == null || (w.summaryZh?.isNotEmpty ?? false)) return;
    final zh = await tc.fetchWikiZh(tag);
    if (!mounted || gen != _loadGen || zh == null || zh.isEmpty) return;
    final base = _wiki ?? w;
    final merged = base.copyWith(summaryZh: zh);
    widget.cache[key] = merged;
    setState(() => _wiki = merged);
  }

  /// Danbooru 无例图或图片直连失败(如 403)时自动回落 Safebooru 高分安全图。
  Future<void> _fallbackToSafebooru(String tag, int gen) async {
    if (_safebooruTried) return;
    _safebooruTried = true;
    if (mounted && gen == _loadGen && !_imagesLoading) {
      setState(() => _imagesLoading = true);
    }
    final urls = await ref
        .read(tagCompletionProvider)
        .fetchSafebooruImages(tag, limit: 3);
    if (!mounted || gen != _loadGen) return;
    setState(() {
      _images = urls;
      _imgPage = 0;
      _imagesLoading = false;
      if (urls.isNotEmpty) {
        final cur = _wiki ?? WikiPreview(title: tag);
        final updated = cur.copyWith(images: urls);
        _wiki = updated;
        widget.cache[metaKey(tag)] = updated;
      }
    });
    if (_imgPager.hasClients) _imgPager.jumpToPage(0);
  }

  void _onImageError(String url, int gen) {
    if (!mounted || gen != _loadGen) return;
    if (!_safebooruTried) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && gen == _loadGen) {
          unawaited(_fallbackToSafebooru(_current.text, gen));
        }
      });
      return;
    }
    // 兜底图也加载失败时从列表移除,全部失败后自动收起图片区不留破图。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _loadGen) return;
      if (!_images.contains(url)) return;
      final rest = [
        for (final u in _images)
          if (u != url) u,
      ];
      setState(() {
        _images = rest;
        if (_imgPage >= rest.length) {
          _imgPage = rest.isEmpty ? 0 : rest.length - 1;
        }
      });
    });
  }

  void _openFullImage(int initialIndex) {
    if (_images.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .88),
      builder: (ctx) => _FullImageDialog(
        images: _images,
        initialIndex: initialIndex.clamp(0, _images.length - 1),
      ),
    );
  }

  Future<void> _reroll() async {
    final cb = widget.onReroll;
    if (cb == null || _rerolling) return;
    Haptics.selection();
    setState(() => _rerolling = true);
    final next = await cb(_current);
    if (!mounted) return;
    int? gen;
    setState(() {
      _rerolling = false;
      if (next != null) {
        _current = next;
        gen = _prepareWikiFor(next);
      }
    });
    if (next != null && gen != null) {
      unawaited(_fetchWiki(next.text, gen!));
    }
  }

  Future<void> _openWiki() async {
    final tag = _current.text.trim().replaceAll(' ', '_');
    final uri = Uri.https('danbooru.donmai.us', '/wiki_pages/$tag');
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) {
      hintSnack(
        context,
        context.l10n.cantOpenBrowser,
        icon: Icons.error_outline,
      );
    }
  }

  void _copyWiki() {
    final url = danbooruWikiUrl(_current.text);
    Clipboard.setData(ClipboardData(text: url));
    Haptics.selection();
    hintSnack(context, context.l10n.wikiLinkCopied(url), icon: Icons.check);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final s = _current;
    final subtitle = widget.subtitleOf(s);
    final (icon, iconColor) = suggestionGlyph(context, s.kind);
    final count = formatCount(s.count);
    final wiki = _wiki;

    String body;
    if (wiki != null && wiki.hasText) {
      body = (wiki.summaryZh != null && wiki.summaryZh!.isNotEmpty)
          ? wiki.summaryZh!
          : (wiki.summary ?? '');
    } else if (_loading) {
      body = '';
    } else {
      body = subtitle ?? '';
      if (body.isEmpty) body = context.l10n.wikiMissing;
    }
    final other = wiki?.otherNames ?? const <String>[];
    final subParts = [
      if (subtitle != null && subtitle.isNotEmpty) subtitle,
      ?count,
    ];

    return Dialog(
      backgroundColor: context.raisedFill(scheme.surfaceContainerLow),
      elevation: context.skin.float ? 0 : 6,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: context.skin.edge != null
            ? BorderSide(color: context.skin.edge!)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 380,
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Icon(icon, size: 17, color: iconColor),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          s.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.texts.titleMedium!.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurface,
                          ),
                        ),
                        if (subParts.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subParts.join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.bodySmall!.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.close,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: scheme.outlineVariant.withValues(alpha: .35),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedSize(
                      duration: Motion.fast,
                      curve: Motion.emphasized,
                      alignment: Alignment.topCenter,
                      child: (_imagesLoading || _images.isNotEmpty)
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: _imageGallery(context),
                            )
                          : const SizedBox(width: double.infinity),
                    ),
                    if (_loading)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.primary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              context.l10n.loadingWiki,
                              style: context.texts.bodySmall!.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      if (body.isNotEmpty)
                        Text(
                          body,
                          style: context.texts.bodyMedium!.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                      if (other.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final alias in other.take(8))
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  alias,
                                  style: context.texts.labelSmall!.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: scheme.outlineVariant.withValues(alpha: .35),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: InkWell(
                        onTap: _openWiki,
                        onLongPress: _copyWiki,
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  'Danbooru Wiki',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.texts.labelLarge!.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                Icons.open_in_new_rounded,
                                size: 14,
                                color: scheme.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.onReroll != null) ...[
                    const SizedBox(width: 8),
                    Material(
                      color: scheme.surfaceContainerHighest,
                      shape: const StadiumBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _rerolling ? null : _reroll,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 7,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_rerolling)
                                SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.casino_outlined,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
                                ),
                              const SizedBox(width: 4),
                              Text(
                                context.l10n.shuffleAnother,
                                style: context.texts.labelLarge!.copyWith(
                                  color: scheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (widget.showUse) ...[
                    const SizedBox(width: 8),
                    Material(
                      color: context.selectedFill,
                      shape: const StadiumBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _rerolling
                            ? null
                            : () => Navigator.of(context).pop(_current),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          child: Text(
                            context.l10n.use,
                            style: context.texts.labelLarge!.copyWith(
                              color: context.onSelectedFill,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 附图轮播:定高完整展示(BoxFit.contain),左右滑动切图,点按全屏缩放查看。
  Widget _imageGallery(BuildContext context) {
    final scheme = context.scheme;
    final gen = _loadGen;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 196,
        width: double.infinity,
        decoration: BoxDecoration(
          color: context.skin.float ? scheme.surface : scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: context.edgeBorder,
        ),
        child: _images.isEmpty
            ? Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: scheme.primary,
                  ),
                ),
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  PageView.builder(
                    controller: _imgPager,
                    itemCount: _images.length,
                    onPageChanged: (i) => setState(() => _imgPage = i),
                    itemBuilder: (_, i) {
                      final url = _images[i];
                      return GestureDetector(
                        onTap: () => _openFullImage(i),
                        child: RemoteImage(
                          url,
                          headers: kBooruImageHeaders,
                          fit: BoxFit.contain,
                          decodeWidth: 420,
                          loadingBuilder: (context, child, progress) {
                            if (progress == null) return child;
                            return Center(
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: scheme.primary,
                                ),
                              ),
                            );
                          },
                          errorBuilder: (_, _, _) {
                            _onImageError(url, gen);
                            return const SizedBox.shrink();
                          },
                        ),
                      );
                    },
                  ),
                  if (_images.length > 1)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 8,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .36),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < _images.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 4),
                                  AnimatedContainer(
                                    duration: Motion.fast,
                                    width: i == _imgPage ? 14 : 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: i == _imgPage
                                          ? Colors.white
                                          : Colors.white.withValues(alpha: .45),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// 附图全屏查看器:支持左右滑切图与双指缩放。
class _FullImageDialog extends StatefulWidget {
  const _FullImageDialog({required this.images, required this.initialIndex});

  final List<String> images;
  final int initialIndex;

  @override
  State<_FullImageDialog> createState() => _FullImageDialogState();
}

class _FullImageDialogState extends State<_FullImageDialog> {
  late final PageController _ctrl = PageController(
    initialPage: widget.initialIndex,
  );
  late int _page = widget.initialIndex;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      child: Material(
        color: Colors.transparent,
        child: SafeArea(
          child: Stack(
            children: [
              PageView.builder(
                controller: _ctrl,
                itemCount: widget.images.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (_, i) => InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: RemoteImage(
                      widget.images[i],
                      headers: kBooruImageHeaders,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton.filledTonal(
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black.withValues(alpha: .45),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              if (widget.images.length > 1)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 16,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: .45),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${_page + 1} / ${widget.images.length}',
                          style: mono(context, size: 12, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
