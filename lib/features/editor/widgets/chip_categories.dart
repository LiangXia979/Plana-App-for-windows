part of 'chip_flow_view.dart';

/// 只描述芯片的显示区间。原文、折叠块和 TopUnit 下标始终交给编辑器管理。
class _ChipCategory {
  const _ChipCategory(this.id, this.start, this.end, this.first, this.last);

  final (String, int) id; // 标记 + 同名组序号，调整权重时仍能记住折叠状态
  final int start, end; // 含起止标记
  final int first, last; // 正文，允许同一行用空格隔开标记和词条
  String get marker => id.$1;
  bool get isEmpty => last < first;

  String displayName(int index, String name) {
    if (index == start && name.startsWith(marker)) {
      name = name.substring(marker.length).trimLeft();
    }
    if (index == end && name.endsWith(marker)) {
      name = name.substring(0, name.length - marker.length).trimRight();
    }
    if (marker == '<artist>' && name.startsWith('artist:')) {
      final short = name.substring('artist:'.length).trimLeft();
      if (short.isNotEmpty) return short;
    }
    return name;
  }
}

const _markerPattern = r'<[\p{L}\p{N}_][\p{L}\p{M}\p{N}_-]*>';
final _opening = RegExp('^($_markerPattern)(?:\\s+|\$)', unicode: true);
final _closing = RegExp('(?:^|\\s+)($_markerPattern)\$', unicode: true);

/// 优先配对最外层的同名标记。组内的其它标记仍是普通芯片，不嵌套。
/// 先从右往左记下最近的同名结束位置，孤立的开头不会吞掉后面的有效组。
Map<int, _ChipCategory> _chipCategories(
  String text,
  List<TopUnit> units,
  List<UnitGroup> weights,
) {
  if (!text.contains('<')) return const {};
  final matches = <int, _ChipCategory>{};
  final closing = <String, (int, int)>{}; // 结束标记所在单元、最后一枚正文
  int weight = weights.length - 1;
  for (var i = units.length - 1; i >= 0; i--) {
    if (weight >= 0 && weights[weight].last == i) {
      i = weights[weight--].first;
      continue;
    }
    final u = units[i];
    if (u.isFold || u.tok!.disabled || !u.tok!.name.contains('<')) continue;
    final raw = text.substring(u.start, u.end);
    final left = _opening.firstMatch(raw)?.group(1);
    final right = _closing.firstMatch(raw)?.group(1);
    if (left != null) {
      final bare = raw == left;
      final inline = !bare && right == left;
      final close = inline ? (i, i) : closing[left];
      if (close != null) {
        final empty =
            inline &&
            raw.substring(left.length, raw.length - left.length).trim().isEmpty;
        matches[i] = _ChipCategory(
          (left, 0),
          i,
          close.$1,
          bare ? i + 1 : i,
          empty ? i - 1 : close.$2,
        );
      }
    }
    if (right != null) closing[right] = (i, raw == right ? i - 1 : i);
  }
  final result = <int, _ChipCategory>{};
  final occurrences = <String, int>{};
  for (var i = 0; i < units.length; i++) {
    final c = matches[i];
    if (c == null) continue;
    final ordinal = occurrences[c.marker] ?? 0;
    result[i] = _ChipCategory((c.marker, ordinal), i, c.end, c.first, c.last);
    occurrences[c.marker] = ordinal + 1;
    i = c.end;
  }
  return result;
}

final _wholeMarker = RegExp('^$_markerPattern\$', unicode: true);

/// 从后往前替换，兼容同一逗号段里的两个标记，也不碰正文中的同名子串。
String? _renameMarkers(
  String text,
  List<TopUnit> units,
  _ChipCategory group,
  String name,
) {
  final raw = name.trim();
  final marker = raw.startsWith('<') ? raw : '<$raw>';
  if (!_wholeMarker.hasMatch(marker) || marker == group.marker) return null;
  final open = units[group.start].start;
  final end = units[group.end].end;
  return text
      .replaceRange(end - group.marker.length, end, marker)
      .replaceRange(open, open + group.marker.length, marker);
}

/// 只在从芯片切回文本时排版。分隔符、权重、块引用和手动空行均保留。
String formatChipCategoryText(String text, Map<String, String> bodies) {
  if (!text.contains('<')) return text;
  final units = topLevelUnits(text, bodies);
  final groups = _chipCategories(text, units, unitGroups(text, units));
  if (groups.isEmpty) return text;
  final newline = text.contains('\r\n') ? '\r\n' : '\n';
  final starts = <int>{}, ends = <int>{};
  for (final group in groups.values) {
    final begin = units[group.start].start;
    final end = units[group.end].end;
    starts.addAll([begin, end - group.marker.length]);
    ends.addAll([begin + group.marker.length, end]);
  }
  return text.replaceAllMapped(RegExp(r'[,，\s]+'), (match) {
    final gap = match[0]!;
    final after = ends.contains(match.start);
    final before = starts.contains(match.end);
    if ((!before && !after) || match.start == 0 || match.end == text.length) {
      return gap;
    }
    final lines = before && after ? 2 : 1;
    final count = '\n'.allMatches(gap).length;
    if (count >= lines) return gap;
    return gap.trimRight() + newline * lines;
  });
}

/// 组内和末尾复用一个输入框，避免补全、输入法和粘贴各自记一份插入位置。
class ChipInputController extends TextEditingController {
  ChipInputController() : super(text: kChipInputPad);

  // 快捷键和切换画布都需要先读取当前编辑框，右键改词时焦点不在普通输入框。
  ChipFlowViewState? _view;
  bool get renaming => _view?._rename != null;
  TextEditingValue get editingValue =>
      renaming ? _view!._nameController.value : value;
  void finishRename() => _view?._finishRename();

  (String, int)? _target;
  bool get inCategory => _target != null;
  bool get composing =>
      value.isComposingRangeValid && !value.composing.isCollapsed;
  void resetTarget() => _target = null;

  String insertTag(String text, Map<String, String> bodies, String tag) {
    if (!inCategory) return appendUnit(text, tag);
    final word = tag.trim();
    if (word.isEmpty) return text;
    final units = topLevelUnits(text, bodies);
    final group = _chipCategories(
      text,
      units,
      unitGroups(text, units),
    ).values.where((c) => c.id == _target).firstOrNull;
    if (group == null) return appendUnit(text, word);
    final close = units[group.end].end - group.marker.length;
    if (group.isEmpty) {
      final open = units[group.start].start + group.marker.length;
      final gap = text.substring(open, close);
      final line = gap.contains('\r\n') ? '\r\n' : '\n';
      final comma = gap.contains('，') ? '，' : ',';
      final delimiter = gap.contains('\n')
          ? (gap.contains(comma) ? comma : '') + line
          : '$comma ';
      return text.replaceRange(open, close, '$delimiter$word$delimiter');
    }
    // 从结束标记向前找，组尾权重的 :: 以及结束标记前已有的换行都留在原位。
    final prefix = text.substring(0, close);
    final offset = RegExp(r'[,，\s]+$').firstMatch(prefix)?.start ?? close;
    return text.replaceRange(offset, offset, ', $word');
  }
}

class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({
    super.key,
    this.mode = 'chip',
    required this.group,
    required this.translation,
    required this.fontSize,
    required this.collapsed,
    required this.onTap,
    required this.onAdd,
    required this.onRename,
    required this.onDelete,
    required this.editor,
  });

  final String mode;
  final _ChipCategory group;
  final String? translation;
  final double fontSize;
  final bool collapsed;
  final VoidCallback onTap;
  final VoidCallback? onAdd, onDelete;
  final VoidCallback onRename;
  final Widget? editor;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final marker = group.marker;
    final name = marker.substring(1, marker.length - 1);
    final translated = translation?.trim().replaceFirstMapped(
      RegExp(r'^<(.+)>$'),
      (m) => m[1]!,
    );
    final title = switch (name) {
      'artist' =>
        context.l10n.localeName.startsWith('zh')
            ? '艺术家'
            : context.l10n.kindArtist,
      'style' => context.l10n.refStyle,
      _ => translated == name ? null : translated,
    };
    final hasTitle = title != null && title.isNotEmpty;
    final subtle = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: fontSize - _kTransDrop,
    );
    return Semantics(
      button: true,
      expanded: !collapsed,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('$mode-category-${group.start}'),
          borderRadius: BorderRadius.circular(8),
          onTap: editor == null ? onTap : null,
          onSecondaryTap: editor == null ? onRename : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
            child: Row(
              children: [
                Icon(
                  collapsed ? Icons.chevron_right : Icons.keyboard_arrow_down,
                  color: scheme.primary,
                  size: fontSize + 3,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child:
                      editor ??
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              marker,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: fontSize - 1,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                          if (hasTitle) ...[
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                title,
                                style: subtle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                ),
                const SizedBox(width: 6),
                Text(
                  context.l10n.itemsCount(group.last - group.first + 1),
                  style: subtle,
                ),
                if (onDelete != null && editor == null)
                  IconButton(
                    key: ValueKey('$mode-category-delete-${group.start}'),
                    tooltip: '${context.l10n.delete} ${group.marker}',
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(28, 26),
                      visualDensity: VisualDensity.standard,
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    color: scheme.error,
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline),
                  ),
                if (onAdd != null && editor == null)
                  IconButton(
                    key: ValueKey('$mode-category-add-${group.start}'),
                    tooltip: context.l10n.addTag,
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(28, 26),
                      visualDensity: VisualDensity.standard,
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 17,
                    color: scheme.primary,
                    onPressed: onAdd,
                    icon: const Icon(Icons.add_rounded),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _categoryDivider(BuildContext context, String mode, int index) =>
    Divider(
      key: ValueKey('$mode-category-divider-$index'),
      height: 10,
      thickness: 1,
      color: context.scheme.outlineVariant.withValues(alpha: .55),
    );

Widget _nameBox(
  BuildContext context, {
  required int index,
  required String keyLabel,
  required bool header,
  required TextEditingController controller,
  required FocusNode focusNode,
  required double fontSize,
  required void Function({bool cancel}) finish,
  Key? controlKey,
}) {
  final scheme = context.scheme;
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: BorderSide(color: scheme.primary),
  );
  return Focus(
    key: controlKey,
    onFocusChange: (focused) {
      if (!focused) finish();
    },
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        if (!controller.value.composing.isCollapsed) {
          return KeyEventResult.skipRemainingHandlers;
        }
        finish(cancel: true);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: IntrinsicWidth(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 104),
        child: TextField(
          key: ValueKey('$keyLabel-rename-$index'),
          controller: controller,
          focusNode: focusNode,
          onTapOutside: (_) => finish(),
          onSubmitted: (_) => finish(),
          style: TextStyle(
            fontSize: fontSize,
            color: scheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            prefixText: header ? '<' : null,
            suffixText: header ? '>' : null,
            fillColor: scheme.primaryContainer.withValues(alpha: .4),
            enabledBorder: border,
            focusedBorder: border,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 9,
              vertical: 7,
            ),
          ),
        ),
      ),
    ),
  );
}
