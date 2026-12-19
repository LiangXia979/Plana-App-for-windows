import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/bot_session_store.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/platform/desktop.dart';
import '../../../core/store/ui_prefs.dart';
import '../../../core/ui/selection_bar.dart';
import '../../../core/ui/horizontal_scroll_strip.dart';
import '../../desktop/library_controls.dart' show LibrarySelectionMark;
import '../../gallery/widgets/gallery_drag_selection.dart';
import '../../generate/widgets/common.dart' show hintSnack;
import '../codex/codex_card.dart';
import '../codex/codex_favorites.dart';
import '../codex/codex_models.dart';
import '../codex/codex_providers.dart';
import '../codex/codex_sheets.dart' show showCodexDetailSheet;
import '../public_tags.dart';
import '../character_library_cover.dart';
import '../external/oc_sources.dart' show ocFavoritesProvider;
import '../tag_library.dart';
import '../tag_models.dart';
import 'inspiration_entry_card.dart';
import 'tag_filter_chips.dart';
import 'tag_sheets.dart';
import '../../../l10n/l10n.dart';

part 'desktop_quick_picker_controls.dart';

/// 选中的一个条目:条目 + 它该显示的预览(按 publicId 补过,见 [tagPreviewOf])。
typedef PickedChar = ({TagEntry entry, String? preview});

/// 灵感库面板勾的一项:标签库条目或法典收藏,两者恰有一个。
typedef LibraryPick = ({PickedChar? tag, CodexFavorite? codex});

/// 灵感库面板选中的全部,按勾选的先后(跨分类、跨标签库与法典)。
typedef LibraryPicks = List<LibraryPick>;

/// 创作页灵感库面板给哪几类标签库(法典另算):角色、画风、场景,再接没藏起来的
/// 自定义类别(按灵感页页签的顺序);「其他」不放。「存到灵感库」也只给这几类,
/// 存进「其他」在面板里就选不到了。
List<TagCategory> panelTagCats(TagLibraryState lib) => [
  for (final k in lib.visibleTabKeys)
    if (k != kCodexTabKey && k != 'other') ?tagCategoryByWebId(k),
];

/// Selection IDs from imported rules may differ from current library IDs.
typedef CastRole = ({
  String selection,
  String identity,
  String sourceId,
  TagEntry? entry,
});

abstract class CastLibrary extends ChangeNotifier {
  Map<String, CastRole> roles = {};
  Map<String, String> sources = {};
  Map<String, int> counts = {};
  Set<String> pending = {};
  bool loading = false;
  String warning = '';
  void retry();
}

typedef CastSelection = ({List<String> selected, CastLibrary library, int min});

/// 从灵感角色库选角色 —— 角色卡的头像、角色卡头的「角色库」共用。
/// 形态照相册「移动到」那张面板:标题 + 封面卡网格,卡片就是灵感页那种竖版封面卡。
///
/// 默认展示「我的」角色。工坊传入 [cast] 时按启用的角色库分批展示，
/// 支持跨库选择，单人模式也要确认后再关闭。
/// [max] 为 1:点一张即选定并关闭,卡上不画选择圈(给单张角色卡换人)。
/// 大于 1:点卡勾选,底栏「加入角色」确认,最多 [max] 个。取消返回 null。
Future<List<PickedChar>?> showCharPickSheet(
  BuildContext context, {
  int max = 1,
  CastSelection? cast,
}) async {
  final picks = await _showPickSheet(
    context,
    library: false,
    max: max,
    cast: cast,
  );
  return picks == null ? null : [for (final p in picks) ?p.tag];
}

/// 从灵感库挑 —— 提示词卡头的「灵感库」。角色、画风、场景只列「我的」,法典只列
/// 收藏;顶上一排分段切换分类,勾选跨分类保留,底栏「加入」一次带走。
Future<LibraryPicks?> showLibraryPickSheet(BuildContext context) =>
    _showPickSheet(context, library: true, max: 99);

Future<LibraryPicks?> _showPickSheet(
  BuildContext context, {
  required bool library,
  required int max,
  CastSelection? cast,
}) {
  final desktop = ProviderScope.containerOf(context).read(desktopModeProvider);
  if (desktop) {
    return showDialog<LibraryPicks>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: EdgeInsets.all(
          MediaQuery.sizeOf(context).width < 600 ? 10 : 24,
        ),
        backgroundColor: context.scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: context.scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 980,
          height: MediaQuery.sizeOf(context).height * .9,
          child: _PickSheet(library: library, max: max, cast: cast),
        ),
      ),
    );
  }
  return showModalBottomSheet<LibraryPicks>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PickSheet(library: library, max: max, cast: cast),
  );
}

class _PickSheet extends ConsumerStatefulWidget {
  const _PickSheet({required this.library, required this.max, this.cast});
  final CastSelection? cast;

  /// true = 整个灵感库(可切分类 + 法典收藏);false = 只选角色。
  final bool library;
  final int max;

  @override
  ConsumerState<_PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends ConsumerState<_PickSheet> {
  static const _pad = 12.0, _gap = 8.0;

  String get _prefKey => widget.library ? 'libraryPick' : 'charPick';
  late TagCategory? _cat = _initialCategory();

  TagCategory? _initialCategory() {
    if (!widget.library) return TagCategory.character;
    final key = ref.read(uiPrefsProvider).lastPages[_prefKey];
    if (key == kCodexTabKey && widget.library) return null;
    return (key == null ? null : tagCategoryByWebId(key)) ??
        (widget.library ? TagCategory.artist : TagCategory.character);
  }

  final _searchCtrl = TextEditingController();
  final _gridScroll = ScrollController(keepScrollOffset: false);
  final _trayScroll = ScrollController(keepScrollOffset: false);
  String _search = '';
  var _filter = const InspirationTagFilter();

  /// 已勾选的,插入序即勾选顺序(也就是加进去的顺序)。标签库条目的键带分类
  /// (各类 id 各自发号),法典收藏的键同收藏夹([CodexFavorite.key])。
  final _picks = <String, LibraryPick>{};

  static String _tagKey(TagEntry e) => 'tag:${e.category.name}/${e.id}';
  static String _codexKey(CodexFavorite f) => 'codex:${f.key}';

  bool get _multi => widget.max > 1 || widget.cast != null;

  final _sourceScroll = ScrollController();
  Record? _lastCastFilter;
  Map<String, LibraryPick> _castCards = {};
  String? _source;
  final _unresolved = <String>{};
  final _initialKeys = <String, String>{};

  @override
  void initState() {
    super.initState();
    final cast = widget.cast;
    if (cast == null) return;
    _unresolved.addAll(cast.selected);
    cast.library.addListener(_refreshCast);
    _restoreCast(cast);
  }

  void _refreshCast() {
    if (!mounted) return;
    final cast = widget.cast!;
    setState(() {
      if (!cast.library.loading && !cast.library.sources.containsKey(_source)) {
        _source = null;
      }
      _restoreCast(cast);
    });
  }

  // A saved selection can arrive in several batches and in another order.
  // Resolve each ID once, never resurrect a card the user has just removed.
  void _restoreCast(CastSelection cast) {
    if (_unresolved.isEmpty) return;
    final library = cast.library;
    for (final item in library.roles.entries) {
      final role = item.value;
      if (!_unresolved.contains(role.selection)) continue;
      final entry =
          role.entry ??
          ref
              .read(tagLibraryProvider)
              .value
              ?.of(TagCategory.character)
              .where((e) => e.id == item.key)
              .firstOrNull;
      if (entry == null) continue;
      _unresolved.remove(role.selection);
      final key = _tagKey(entry);
      _initialKeys[role.selection] = key;
      _picks[key] = (
        tag: (entry: entry, preview: entry.previewUrl),
        codex: null,
      );
      if (_unresolved.isEmpty) break;
    }
    final ordered = {
      for (final id in cast.selected)
        if (_initialKeys[id] case final String key)
          if (_picks[key] case final LibraryPick pick) key: pick,
      ..._picks,
    };
    _picks
      ..clear()
      ..addAll(ordered);
    if (!library.loading && library.warning.isEmpty) _unresolved.clear();
  }

  void _clear() => setState(() {
    _unresolved.clear();
    _picks.clear();
  });

  int get _count => _picks.length;

  @override
  void dispose() {
    widget.cast?.library.removeListener(_refreshCast);
    _sourceScroll.dispose();
    _searchCtrl.dispose();
    _gridScroll.dispose();
    _trayScroll.dispose();
    super.dispose();
  }

  void _switch(TagCategory? cat) {
    if (cat == _cat) return;
    _scrollToTop();
    setState(() {
      _cat = cat;
      ref
          .read(uiPrefsProvider.notifier)
          .setLastPage(
            _prefKey,
            cat == null ? kCodexTabKey : tagCategoryDef(cat).webId,
          );
      _searchCtrl.clear();
      _search = '';
      _filter = const InspirationTagFilter();
    });
  }

  void _scrollToTop() {
    if (_gridScroll.hasClients) _gridScroll.jumpTo(0);
  }

  void _dialogWheel(PointerSignalEvent event) {
    if (HardwareKeyboard.instance.isShiftPressed) {
      scrollHorizontallyWithWheel(event, _trayScroll);
    } else if (event is PointerScrollEvent &&
        event.scrollDelta.dy != 0 &&
        _gridScroll.hasClients) {
      // Over the fixed header or footer, a normal wheel still browses the cards.
      final position = _gridScroll.position;
      final delta = event.scrollDelta.dy;
      if (delta > 0 ? position.extentAfter > 0 : position.extentBefore > 0) {
        GestureBinding.instance.pointerSignalResolver.register(
          event,
          (_) => position.pointerScroll(delta),
        );
      }
    }
  }

  bool _roomFull() {
    if (_count < widget.max) return false;
    hintSnack(
      context,
      context.l10n.maxSelectN(widget.max),
      icon: Icons.block_outlined,
    );
    return true;
  }

  void _toggle(TagEntry e, String? preview) {
    final LibraryPick pick = (tag: (entry: e, preview: preview), codex: null);
    if (!_multi) return _done([pick]);
    _flip(_tagKey(e), pick);
  }

  void _toggleCodex(CodexFavorite f) =>
      _flip(_codexKey(f), (tag: null, codex: f));

  void _flip(String key, LibraryPick pick) {
    if (_picks.containsKey(key)) {
      setState(() => _picks.remove(key));
    } else if (widget.cast != null && widget.max == 1) {
      _unresolved.clear();
      setState(
        () => _picks
          ..clear()
          ..[key] = pick,
      );
    } else if (!_roomFull()) {
      setState(() => _picks[key] = pick);
    }
  }

  void _done(LibraryPicks picks) {
    // 「最近使用」与灵感页确认时同一口径,按分类各记各的
    final byCat = <TagCategory, List<String>>{};
    final local = widget.cast == null
        ? null
        : ref.read(tagLibraryProvider).value?.entries ?? const <TagEntry>[];
    for (final p in picks) {
      final t = p.tag;
      if (local != null && !local.any((entry) => entry.id == t?.entry.id)) {
        continue;
      }
      if (t != null) (byCat[t.entry.category] ??= []).add(t.entry.id);
    }
    final lib = ref.read(tagLibraryProvider.notifier);
    for (final MapEntry(key: cat, value: ids) in byCat.entries) {
      unawaited(lib.markUsed(cat, ids));
    }
    Navigator.pop(context, picks);
  }

  bool _matches(TagEntry e, String q) {
    if (q.isEmpty) return true;
    bool has(String s) => s.toLowerCase().contains(q);
    return has(e.name) ||
        e.aliases.any(has) ||
        has(e.positive) ||
        e.tags.any(has);
  }

  InspirationTagFilter _validFilter(TagCategory cat, TagLibraryState lib) =>
      _filter.validFor(lib.knownTags(cat));

  /// 我的:自建 / 我发布的在前,收藏来的在后。组内画风按编号自然序
  /// (A1 < A2 < A10),其余最新在前,各自同灵感页的默认排法。
  List<TagEntry> _mineList(
    TagCategory cat,
    TagLibraryState lib,
    List<TagEntry>? pub,
  ) {
    final q = _search.trim().toLowerCase();
    final filter = _validFilter(cat, lib);
    final copyOf = lib.publicCopyLookup(cat);
    final list = [
      for (final e in mergeMineTags(
        lib.of(cat),
        ref.watch(botSessionProvider).value?.botUserId,
        pub,
        personalize: (entry) => lib.publicCard(entry, copyOf(entry)),
      ))
        if (_matches(e, q) && filter.matches(e)) e,
    ];
    int fav(TagEntry e) => e.origin == TagOrigin.favorited ? 1 : 0;
    list.sort((a, b) {
      final c = fav(a) - fav(b);
      if (c != 0) return c;
      return cat == TagCategory.artist
          ? naturalCompare(a.name, b.name)
          : b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final desktop = ref.watch(desktopModeProvider);
    final lib = ref.watch(tagLibraryProvider).value ?? const TagLibraryState();
    final visible = panelTagCats(lib);
    if (widget.library && _cat != null && !visible.contains(_cat)) {
      _cat = visible.firstOrNull;
    }
    final cat = _cat;
    final tabs = widget.library ? _catTabs(lib, desktop) : null;
    final search = _searchField(cat, desktop);
    final filters = cat == null
        ? null
        : TagFilterChips(
            tags: lib.knownTags(cat),
            filter: _validFilter(cat, lib),
            onChanged: (filter) {
              _scrollToTop();
              setState(() => _filter = filter);
            },
            onManageTags: () => showTagPoolSheet(context, ref, cat),
            edge: _pad,
            compact: desktop,
          );
    final grid = cat == null
        ? _codexGrid(desktop)
        : _tagGrid(cat, lib, desktop);
    final cast = widget.cast;
    final duplicate =
        cast != null &&
        _picks.values
                .map((p) => cast.library.roles[p.tag!.entry.id]?.identity)
                .toSet()
                .length <
            _count;
    final missing =
        cast != null &&
        _picks.values.any(
          (p) => !cast.library.roles.containsKey(p.tag!.entry.id),
        );
    final warning = missing
        ? '已选角色不在当前范围内，请移除后重新选择。'
        : _unresolved.isNotEmpty && cast?.library.loading == true
        ? '正在读取之前选择的角色…'
        : _count > widget.max
        ? '当前规则需要 ${widget.max} 位角色，请取消多选的角色。'
        : duplicate
        ? '同一角色只能选择一种形态，请取消重复的形态。'
        : null;
    final confirm = FilledButton.icon(
      key: const ValueKey('quick-picker-confirm'),
      onPressed:
          warning == null &&
              _count >= (cast?.min ?? 1) &&
              (cast == null ||
                  _count > 0 ||
                  cast.library.roles.isNotEmpty ||
                  cast.selected.isNotEmpty)
          ? () => _done(_picks.values.toList())
          : null,
      icon: Icon(
        widget.cast != null
            ? Icons.check
            : widget.library
            ? Icons.add
            : Icons.person_add_alt,
        size: 18,
      ),
      label: Text(
        cast != null
            ? (_count == 0 && cast.min == 0
                  ? '全部随机'
                  : '确定 · $_count/${widget.max} 人')
            : widget.library
            ? context.l10n.addLibN(_count)
            : context.l10n.addCharsN(_count),
      ),
    );
    if (desktop) {
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerSignal: _dialogWheel,
        child: Column(
          children: [
            _DesktopPickerHeader(
              title: widget.cast != null
                  ? '快捷灵感库 · 选择角色（${cast!.min == widget.max ? '需选' : '最多'} ${widget.max} 人）'
                  : widget.library
                  ? context.l10n.selectInspiration
                  : context.l10n.selectCharacter,
              tabs: tabs,
              sourceBar: cast == null ? null : _sourceBar(cast.library),
              search: search,
              filters:
                  filters ??
                  Text(
                    context.l10n.quickPickerCodexHint,
                    style: context.texts.bodySmall,
                  ),
            ),
            if (warning != null)
              Text(warning, style: TextStyle(color: context.scheme.error)),
            Expanded(child: grid),
            if (_multi)
              _DesktopPickerFooter(
                picks: _picks,
                controller: _trayScroll,
                confirm: confirm,
                onRemove: (key) => setState(() => _picks.remove(key)),
                onClear: _clear,
              ),
          ],
        ),
      );
    }
    return FractionallySizedBox(
      heightFactor: .85,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          children: [
            if (cast != null) _sourceBar(cast.library),
            if (tabs != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(_pad, 0, _pad, 10),
                child: tabs,
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _pad),
              child: search,
            ),
            const SizedBox(height: 8),
            ?filters,
            if (warning != null)
              Text(warning, style: TextStyle(color: context.scheme.error)),
            Expanded(child: grid),
            if (_multi)
              SelectionBar(
                visible: _count > 0 || widget.cast != null,
                onClear: _clear,
                primary: confirm,
              ),
          ],
        ),
      ),
    );
  }

  Widget _sourceBar(CastLibrary library) {
    final scheme = context.scheme;
    final counts = library.counts;
    Widget tab(String? id, String label) {
      final selected = _source == id;
      final color = selected ? scheme.primary : scheme.onSurfaceVariant;
      final count = id == null ? library.roles.length : counts[id] ?? 0;
      final pending = id != null && library.pending.contains(id);
      final button = Semantics(
        selected: selected,
        child: Stack(
          children: [
            TextButton.icon(
              key: ValueKey('quick-source-${id ?? 'all'}'),
              style: TextButton.styleFrom(
                foregroundColor: color,
                minimumSize: const Size(48, 36),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(5),
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                _scrollToTop();
                setState(() => _source = id);
              },
              icon: Icon(switch (id) {
                null => Icons.grid_view_outlined,
                'local' => Icons.folder_outlined,
                'public' => Icons.public,
                _ => Icons.library_books_outlined,
              }, size: 16),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 190),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    pending && count == 0 ? '…' : '$count',
                    style: context.texts.bodySmall?.copyWith(color: color),
                  ),
                ],
              ),
            ),
            if (selected)
              Positioned(
                left: 2,
                right: 2,
                bottom: 0,
                child: IgnorePointer(
                  child: Container(
                    key: ValueKey('quick-source-underline-${id ?? 'all'}'),
                    height: 3,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
      if (id == null || id == 'local' || id == 'public') return button;
      return Tooltip(message: '外部库 · $label', child: button);
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(
            child: Listener(
              onPointerSignal: (e) =>
                  scrollHorizontallyWithWheel(e, _sourceScroll),
              child: HorizontalScrollStrip(
                key: const ValueKey('quick-library-sources'),
                controller: _sourceScroll,
                showTrack: false,
                child: Row(
                  children: [
                    tab(null, '全部库'),
                    for (final e in library.sources.entries)
                      tab(e.key, e.value),
                  ],
                ),
              ),
            ),
          ),
          if (library.loading) ...[
            const SizedBox(width: 10),
            const SizedBox.square(
              dimension: 13,
              child: CircularProgressIndicator(strokeWidth: 1.6),
            ),
            const SizedBox(width: 6),
            Text(
              '加载中…',
              style: context.texts.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ] else if (library.warning.isNotEmpty)
            Tooltip(
              message: library.warning,
              child: TextButton.icon(
                key: const ValueKey('quick-library-retry'),
                onPressed: library.retry,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('重试'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _searchField(TagCategory? cat, bool desktop) {
    final scheme = context.scheme;
    void update(String value) {
      _scrollToTop();
      setState(() => _search = value);
    }

    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(desktop ? 24 : 12),
      borderSide: desktop
          ? BorderSide(color: scheme.outlineVariant)
          : BorderSide.none,
    );
    return TextField(
      key: const ValueKey('quick-picker-search'),
      controller: _searchCtrl,
      onChanged: update,
      decoration: InputDecoration(
        isDense: true,
        hintText: cat == null
            ? context.l10n.searchTitlePromptHint
            : tagCategoryDef(cat).searchHint,
        hintStyle: desktop ? context.texts.bodySmall : null,
        prefixIcon: const Icon(Icons.search, size: 18),
        suffixIcon: _search.isEmpty
            ? null
            : IconButton(
                tooltip: context.l10n.clear,
                icon: const Icon(Icons.close, size: 16),
                onPressed: () {
                  _searchCtrl.clear();
                  update('');
                },
              ),
        filled: true,
        fillColor: desktop
            ? scheme.surfaceContainerLowest
            : scheme.surfaceContainerHigh,
        border: border,
        enabledBorder: border,
        contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      ),
    );
  }

  Widget _catTabs(TagLibraryState lib, bool desktop) {
    final cats = panelTagCats(lib);
    final labels = [
      for (final cat in cats) tagCategoryDef(cat).label,
      codexTabLabel(),
    ];
    final counts = [
      for (final cat in cats)
        _picks.values.where((pick) => pick.tag?.entry.category == cat).length,
      _picks.values.where((pick) => pick.codex != null).length,
    ];
    final index = _cat == null ? cats.length : cats.indexOf(_cat!);
    void switchTab(int i) => _switch(i < cats.length ? cats[i] : null);
    return desktop
        ? _DesktopPickerTabs(
            labels: labels,
            counts: counts,
            index: index,
            onTap: switchTab,
          )
        : _CatSegTabs(
            labels: labels,
            counts: counts,
            index: index,
            onTap: switchTab,
          );
  }

  Map<String, LibraryPick> _castGrid(
    CastLibrary scope,
    TagLibraryState lib,
    Map<String, String> previews,
  ) {
    const cat = TagCategory.character;
    final favorites =
        scope.sources.keys.any((id) => id != 'local' && id != 'public')
        ? ref.watch(ocFavoritesProvider)
        : const <String>{};
    // Clicking, dragging and removing a pick only change its selection mark.
    // Don't filter thousands of prompts again for those operations.
    final key = (
      scope.roles,
      lib,
      previews,
      favorites,
      _source,
      _filter,
      _search,
    );
    if (key == _lastCastFilter) return _castCards;
    final q = _search.trim().toLowerCase();
    final filter = _validFilter(cat, lib);
    late final copyOf = lib.publicCopyLookup(cat);
    // Legacy local-only workspaces just supply IDs. Preserve local library
    // order in that case, not the order of the imported rule's ID map.
    final entries = scope.roles.values.firstOrNull?.entry == null
        ? lib.of(cat).where((entry) => scope.roles.containsKey(entry.id))
        : scope.roles.values.map((role) => role.entry).whereType<TagEntry>();
    final cards = <String, LibraryPick>{};
    for (final entry in entries) {
      final role = scope.roles[entry.id]!;
      if (_source != null && role.sourceId != _source) continue;
      var e = entry;
      if (role.sourceId == 'public') {
        e = lib.publicCard(e, copyOf(e));
      } else if (role.sourceId != 'local') {
        final tags = lib.externalTags[e.id];
        if (tags != null || favorites.contains(e.id)) {
          e = e.copyWith(tags: tags, favorite: favorites.contains(e.id));
        }
      }
      if (!filter.matches(e) ||
          (!_matches(e, q) &&
              !(scope.sources[role.sourceId]?.toLowerCase().contains(q) ??
                  false))) {
        continue;
      }
      cards[_tagKey(e)] = (
        tag: (entry: e, preview: tagPreviewOf(e, previews)),
        codex: null,
      );
    }
    _lastCastFilter = key;
    return _castCards = cards;
  }

  Widget _tagGrid(TagCategory cat, TagLibraryState lib, bool desktop) {
    final def = tagCategoryDef(cat);
    final pub = widget.cast == null
        ? ref.watch(visiblePublicTagsProvider(cat))
        : null;
    final scope = widget.cast?.library;
    final previews = scope == null || lib.of(cat).any((e) => e.publicId != null)
        ? ref.watch(tagCoverPreviewsProvider(cat))
        : const <String, String>{};
    final entries = scope != null
        ? _castGrid(scope, lib, previews)
        : <String, LibraryPick>{
            for (final entry in _mineList(cat, lib, pub?.value))
              _tagKey(entry): (
                tag: (entry: entry, preview: tagPreviewOf(entry, previews)),
                codex: null,
              ),
          };
    if (entries.isEmpty) {
      if (scope != null) {
        if (scope.loading &&
            (_source == null || scope.pending.contains(_source))) {
          return _empty(def.icon, '正在加载角色…');
        }
        if (scope.roles.isEmpty) {
          return _empty(
            def.icon,
            scope.warning.isNotEmpty ? scope.warning : '当前没有可选角色，请检查角色库范围。',
          );
        }
        if (_source != null &&
            _search.trim().isEmpty &&
            !_validFilter(cat, lib).active) {
          return _empty(def.icon, '这个库中没有可选角色');
        }
      }
      return _empty(
        def.icon,
        _search.trim().isEmpty && !_validFilter(cat, lib).active
            ? context.l10n.noneInCategory(def.label)
            : context.l10n.noCategoryMatches(def.label),
      );
    }
    return _pickGrid(
      desktop: desktop,
      category: def,
      entries: entries,
      tile: (pick, width, number) {
        final tag = pick.tag!;
        void details() => showTagDetailSheet(context, tag.entry);
        Widget tile(String? preview) => GestureDetector(
          onLongPress: details,
          onSecondaryTap: details,
          child: InspirationEntryCard(
            key: ValueKey(tag.entry.id),
            entry: tag.entry,
            preview: preview,
            width: width,
            selected: number != null,
            masked: false,
            selectionNumber: desktop ? number : null,
            showFavoriteBadge: desktop,
            onSelect: () => _toggle(tag.entry, preview),
          ),
        );
        final library = widget.cast?.library;
        final source = library?.sources[library.roles[tag.entry.id]?.sourceId];
        if (source == null) return tile(tag.preview);
        return Tooltip(
          message: '${tag.entry.name} · $source',
          child: tag.entry.id.startsWith('ext:')
              ? Consumer(
                  builder: (_, ref, _) => tile(
                    ref
                        .watch(externalCharacterCoverProvider(tag.entry.id))
                        .value,
                  ),
                )
              : tile(tag.preview),
        );
      },
    );
  }

  Widget _codexGrid(bool desktop) {
    final favs = ref.watch(codexFavoritesProvider).value ?? const [];
    final index = ref.watch(codexIndexProvider).value ?? const <CodexMeta>[];
    final media = ref.watch(codexMediaProvider).value ?? CodexMedia.fallback;
    final q = _search.trim().toLowerCase();
    bool has(String s) => s.toLowerCase().contains(q);
    final entries = {
      for (final f in favs)
        if (q.isEmpty ||
            has(f.entry.title) ||
            has(f.entry.tags) ||
            f.entry.characters.any((c) => has(c.prompt)))
          _codexKey(f): (tag: null, codex: f),
    };
    if (entries.isEmpty) {
      return _empty(
        Icons.menu_book_outlined,
        favs.isEmpty
            ? context.l10n.noFavoritesYet
            : context.l10n.noMatchingEntries,
      );
    }
    return _pickGrid(
      desktop: desktop,
      entries: entries,
      tile: (pick, width, number) {
        final f = pick.codex!;
        final meta =
            index.where((m) => m.id == f.codexId).firstOrNull ??
            CodexMeta(id: f.codexId, type: CodexType.unknown, title: f.codexId);
        void details() => showCodexDetailSheet(
          context,
          meta,
          media,
          entries: [f.entry],
          index: 0,
        );
        return Stack(
          key: ValueKey(f.key),
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onLongPress: details,
              onSecondaryTap: details,
              child: CodexCard(
                codex: meta,
                entry: f.entry,
                media: media,
                fixedAspect: .78,
                decodeWidth: width,
                onTap: () => _toggleCodex(f),
              ),
            ),
            if (number != null)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.scheme.primary, width: 2),
                  ),
                ),
              ),
            // The entry's NEW ribbon already occupies the top-left corner.
            Positioned(
              top: 7,
              right: 7,
              child: IgnorePointer(
                child: LibrarySelectionMark(
                  selected: number != null,
                  number: desktop ? number : null,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _pickGrid({
    required bool desktop,
    TagCategoryDef? category,
    required Map<String, LibraryPick> entries,
    required Widget Function(LibraryPick pick, double width, int? number) tile,
  }) {
    final order = entries.keys.toList(growable: false);
    final numbers = {for (final (i, id) in _picks.keys.indexed) id: i + 1};
    final wide = (category?.previewAspect ?? 1) > 1.2;
    return LayoutBuilder(
      builder: (context, box) {
        final edge = desktop ? 18.0 : _pad;
        final gap = desktop ? 10.0 : _gap;
        final usable = math.max(1.0, box.maxWidth - edge * 2);
        final columns = desktop
            ? ((usable + gap) / (wide ? 265 : 172)).floor().clamp(
                1,
                wide ? 3 : 5,
              )
            : (category == null || wide ? 2 : 3);
        final width = (usable - (columns - 1) * gap) / columns;
        final scale = MediaQuery.textScalerOf(context);
        final extent = category == null
            ? width / .78
            : desktop && category.hasPreview
            ? width /
                      (wide
                          ? 1.6
                          : category.previewAspect >= 1
                          ? 1
                          : 3 / 3.55) +
                  18 +
                  scale.scale(32)
            : InspirationEntryCard.extent(category, width, scale);
        final grid = GridView.builder(
          key: const ValueKey('quick-picker-grid'),
          primary: false,
          controller: _gridScroll,
          padding: EdgeInsets.fromLTRB(
            edge,
            desktop ? 4 : 0,
            edge,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: gap,
            crossAxisSpacing: gap,
            mainAxisExtent: extent,
          ),
          itemCount: order.length,
          itemBuilder: (context, i) {
            final key = order[i];
            return MetaData(
              metaData: key,
              child: tile(entries[key]!, width, numbers[key]),
            );
          },
        );
        if (!desktop) return grid;
        return Scrollbar(
          controller: _gridScroll,
          thumbVisibility: true,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: GalleryDragSelection(
              enabled: _multi,
              mouseOnly: true,
              handleEscape: false,
              scrollController: _gridScroll,
              order: order,
              selected: _picks.keys.toSet(),
              maxSelected: widget.max,
              onChanged: (next) {
                final selected = {
                  for (final key in next)
                    if ((_picks[key] ?? entries[key])
                        case final LibraryPick pick)
                      key: pick,
                };
                setState(() {
                  if (widget.max == 1 && selected.isNotEmpty) {
                    _unresolved.clear();
                  }
                  _picks
                    ..clear()
                    ..addAll(selected);
                });
              },
              child: grid,
            ),
          ),
        );
      },
    );
  }

  Widget _empty(IconData icon, String text) {
    final scheme = context.scheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: scheme.outlineVariant),
          const SizedBox(height: 10),
          Text(
            text,
            style: context.texts.bodyMedium!.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 分类分段:照「我的 / 公共库」那条(底色、滑块、字色都同 [ScopeSegTabs]),
/// 几段等宽,整段任意位置可点。
class _CatSegTabs extends StatelessWidget {
  const _CatSegTabs({
    required this.labels,
    required this.counts,
    required this.index,
    required this.onTap,
  });

  final List<String> labels;

  /// 每段已勾的个数,0 不显示。
  final List<int> counts;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    return SizedBox(
      height: 42,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: LayoutBuilder(
          builder: (context, c) {
            // 段多了(自定义类别)每段至少 64 宽,整条横滑
            final segW = (c.maxWidth / labels.length).clamp(64.0, c.maxWidth);
            final bar = SizedBox(
              width: segW * labels.length,
              child: Stack(
                children: [
                  AnimatedPositioned(
                    duration: Motion.medium,
                    curve: Motion.emphasized,
                    top: 3,
                    bottom: 3,
                    left: 3 + index * segW,
                    width: segW - 6,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(9),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: .06),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // 铺满整条:不 fill 的话这排只有字那么高、贴在顶上,点分段下半截
                  // 也切不过去
                  Positioned.fill(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < labels.length; i++)
                          Expanded(
                            child: Semantics(
                              button: true,
                              selected: i == index,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => onTap(i),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    AnimatedDefaultTextStyle(
                                      duration: Motion.fast,
                                      style: context.texts.labelLarge!.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: i == index
                                            ? scheme.primary
                                            : scheme.onSurfaceVariant,
                                      ),
                                      child: Text(labels[i]),
                                    ),
                                    if (counts[i] > 0) ...[
                                      const SizedBox(width: 4),
                                      Text(
                                        '${counts[i]}',
                                        style: mono(
                                          context,
                                          size: 11,
                                          weight: FontWeight.w700,
                                        ).copyWith(color: scheme.primary),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
            if (segW * labels.length <= c.maxWidth) return bar;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: bar,
            );
          },
        ),
      ),
    );
  }
}
