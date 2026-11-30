part of 'category_sheets.dart';

const _categoryNameLimit = 8;
const _categoryNameFormatters = [
  TextInputFormatter.withFunction(_limitCategoryName),
];

extension _CategoryNameValue on TextEditingValue {
  bool get choosingCandidate => isComposingRangeValid && !composing.isCollapsed;

  String get confirmedText => choosingCandidate
      ? text.replaceRange(composing.start, composing.end, '')
      : text;
}

TextEditingValue _limitCategoryName(
  TextEditingValue _,
  TextEditingValue value,
) {
  // Windows sends the phonetic spelling and then the selected candidate in
  // the composing range. Editing that range interrupts candidate selection.
  if (value.choosingCandidate) return value;
  final end = value.text.characters.take(_categoryNameLimit).toString().length;
  if (end == value.text.length) return value;
  return value.replaced(TextRange(start: end, end: value.text.length), '');
}

class _CategoryNameField extends StatefulWidget {
  const _CategoryNameField({
    required this.controller,
    required this.autofocus,
    required this.decoration,
    required this.onSubmit,
  });
  final TextEditingController controller;
  final bool autofocus;
  final InputDecoration decoration;
  final VoidCallback onSubmit;

  @override
  State<_CategoryNameField> createState() => _CategoryNameFieldState();
}

class _CategoryNameFieldState extends State<_CategoryNameField> {
  // The platform may send the action for Enter after committing the candidate.
  bool _candidateEnter = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      if (event is KeyUpEvent) return KeyEventResult.ignored;
      final key = event.logicalKey;
      _candidateEnter =
          (key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.numpadEnter) &&
          widget.controller.value.choosingCandidate;
      return _candidateEnter
          ? KeyEventResult.skipRemainingHandlers
          : KeyEventResult.ignored;
    },
    child: TextField(
      controller: widget.controller,
      autofocus: widget.autofocus,
      decoration: widget.decoration,
      inputFormatters: _categoryNameFormatters,
      onEditingComplete: () {
        if (!_candidateEnter && !widget.controller.value.choosingCandidate) {
          widget.onSubmit();
        }
        _candidateEnter = false;
      },
    ),
  );
}

class _RenameCategoryDialog extends StatefulWidget {
  const _RenameCategoryDialog({required this.initialName});
  final String initialName;

  @override
  State<_RenameCategoryDialog> createState() => _RenameCategoryDialogState();
}

class _RenameCategoryDialogState extends State<_RenameCategoryDialog> {
  late final _name = TextEditingController(text: widget.initialName);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_name.value.choosingCandidate) Navigator.pop(context, _name.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.renameShort),
    content: _CategoryNameField(
      controller: _name,
      autofocus: true,
      onSubmit: _submit,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: context.scheme.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _name,
        builder: (_, value, child) => FilledButton(
          onPressed: value.choosingCandidate ? null : _submit,
          child: child!,
        ),
        child: Text(context.l10n.save),
      ),
    ],
  );
}

Future<CategoryForm?> showCategoryEditSheet(
  BuildContext context, {
  TagCategoryDef? edit,
}) {
  final desktop = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(desktopModeProvider);
  if (desktop) {
    return showDialog<CategoryForm>(
      context: context,
      builder: (_) => _EditSheet(edit: edit, desktop: true),
    );
  }
  return showModalBottomSheet<CategoryForm>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _EditSheet(edit: edit, desktop: false),
  );
}

class _EditSheet extends ConsumerStatefulWidget {
  const _EditSheet({this.edit, required this.desktop, this.onResult});
  final TagCategoryDef? edit;
  final bool desktop;
  final ValueChanged<CategoryForm?>? onResult;

  @override
  ConsumerState<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends ConsumerState<_EditSheet> {
  late final _name = TextEditingController(text: widget.edit?.label ?? '');
  late String _icon = kTagCategoryIcons.containsKey(widget.edit?.iconName)
      ? widget.edit!.iconName!
      : kTagCategoryIcons.keys.first;
  late TagCardLayout _layout = widget.edit?.layout ?? TagCardLayout.square;

  @override
  void initState() {
    super.initState();
    // IMEs can commit without changing the text, only its composing range.
    _name.addListener(_nameChanged);
  }

  void _nameChanged() => setState(() {});

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _finish([CategoryForm? form]) {
    final done = widget.onResult;
    if (done != null) {
      done(form);
    } else {
      Navigator.pop(context, form);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n, c = context.scheme;
    final desktop = widget.desktop, creating = widget.edit == null;
    final value = _name.value, icon = kTagCategoryIcons[_icon]!;
    final confirmed = value.confirmedText;
    final label = confirmed.trim();
    final lib = ref.watch(tagLibraryProvider).value ?? const TagLibraryState();
    final taken = takenCategoryLabels(lib, except: widget.edit?.webId);
    final duplicate = !value.choosingCandidate && taken.contains(label);
    bool canSave(TextEditingValue current) =>
        !current.choosingCandidate &&
        current.text.trim().isNotEmpty &&
        !taken.contains(current.text.trim());
    void save() {
      final current = _name.value;
      if (!canSave(current)) return;
      _finish((label: current.text.trim(), iconName: _icon, layout: _layout));
    }

    final title = creating ? l.newCategory : l.editCategory;
    final submit = FilledButton(
      onPressed: canSave(value) ? save : null,
      child: Text(
        creating ? (desktop ? l.categoryCreateAction : l.create) : l.save,
      ),
    );
    final cancel = TextButton(
      onPressed: () => _finish(),
      child: Text(l.cancel),
    );
    final fields = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Container(
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.primaryContainer,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 22, color: c.onPrimaryContainer),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _CategoryNameField(
                controller: _name,
                autofocus: creating,
                onSubmit: save,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: desktop ? l.categoryNameHint : l.categoryName,
                  hintStyle: context.texts.bodySmall?.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                  hintMaxLines: 1,
                  counterText: '',
                  suffixText: desktop
                      ? '${confirmed.characters.length} / $_categoryNameLimit'
                      : null,
                  suffixStyle: mono(
                    context,
                    size: 11,
                    color: c.onSurfaceVariant,
                  ),
                  errorText: duplicate ? l.categoryExists : null,
                  filled: true,
                  fillColor: c.surfaceContainerLowest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide(color: c.outlineVariant),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 14,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 15),
        _section(
          l.icon,
          desktop ? l.categoryIconCount(kTagCategoryIcons.length) : null,
        ),
        LayoutBuilder(
          builder: (_, box) => GridView.count(
            crossAxisCount: (box.maxWidth / 40).floor().clamp(3, 8),
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            mainAxisExtent: desktop ? 42 : null,
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (final entry in kTagCategoryIcons.entries)
                _iconCell(entry.key, entry.value),
            ],
          ),
        ),
        const SizedBox(height: 15),
        _section(
          desktop ? l.categoryCoverRatio : l.previewImage,
          desktop ? l.categoryRatioHint : null,
        ),
        LayoutBuilder(
          builder: (_, box) {
            final columns =
                desktop &&
                    box.maxWidth < MediaQuery.textScalerOf(context).scale(260)
                ? 2
                : 4;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final layout in TagCardLayout.values)
                  SizedBox(
                    width: (box.maxWidth - (columns - 1) * 8) / columns,
                    child: _layoutCell(layout),
                  ),
              ],
            );
          },
        ),
      ],
    );
    if (!desktop) {
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: context.texts.titleMedium),
                const SizedBox(height: 14),
                fields,
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(child: cancel),
                    const SizedBox(width: 8),
                    Expanded(child: submit),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    return DesktopPanelDialog(
      width: 468,
      icon: icon,
      title: title,
      subtitle: l.categoryEditHint,
      onBack: () => _finish(),
      trailing: Container(
        key: const ValueKey('category-tab-preview'),
        constraints: const BoxConstraints(maxWidth: 116),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: ShapeDecoration(
          color: c.primaryContainer,
          shape: StadiumBorder(
            side: BorderSide(color: c.primary.withValues(alpha: .28)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: c.onPrimaryContainer),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label.isEmpty ? l.untitled : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.labelMedium?.copyWith(
                  color: c.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
      body: fields,
      leadingAction: widget.onResult == null
          ? null
          : TextButton(
              onPressed: () => _finish(),
              child: Text(l.categoryBackToManager),
            ),
      actions: [cancel, submit],
    );
  }

  Widget _section(String label, String? hint) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Text(
          label,
          style: context.texts.labelLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        if (hint != null)
          Text(
            hint,
            style: context.texts.labelSmall?.copyWith(
              color: context.scheme.onSurfaceVariant,
            ),
          ),
      ],
    ),
  );

  Widget _iconCell(String key, IconData icon) {
    final c = context.scheme, selected = key == _icon;
    return Semantics(
      button: true,
      selected: selected,
      label: key,
      child: Material(
        color: selected
            ? c.primary
            : Color.alphaBlend(
                c.primary.withValues(alpha: .052),
                c.surfaceContainerLowest,
              ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: selected
                ? c.primary
                : c.outlineVariant.withValues(alpha: .5),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _icon = key),
          child: Icon(
            icon,
            size: 20,
            color: selected ? c.onPrimary : c.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _layoutCell(TagCardLayout layout) {
    final c = context.scheme, selected = layout == _layout;
    final fg = selected ? c.primary : c.onSurfaceVariant;
    final ratio = switch (layout) {
      TagCardLayout.portrait => '13 : 19',
      TagCardLayout.landscape => '19 : 13',
      TagCardLayout.square => '1 : 1',
      TagCardLayout.none => context.l10n.categoryTextOnly,
    };
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Color.alphaBlend(
          c.primary.withValues(alpha: selected ? .10 : .05),
          c.surfaceContainerLowest,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected
                ? c.primary
                : c.outlineVariant.withValues(alpha: .5),
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _layout = layout),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Column(
              children: [
                SizedBox(
                  height: 27,
                  child: Center(
                    child: layout == TagCardLayout.none
                        ? Icon(Icons.notes, size: 21, color: fg)
                        : Container(
                            width: 25 * (layout.aspect > 1 ? 1 : layout.aspect),
                            height:
                                25 / (layout.aspect > 1 ? layout.aspect : 1),
                            decoration: BoxDecoration(
                              border: Border.all(color: fg, width: 1.5),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  layout.label,
                  textAlign: TextAlign.center,
                  style: context.texts.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (widget.desktop)
                  Text(
                    ratio,
                    textAlign: TextAlign.center,
                    style: context.texts.labelSmall?.copyWith(color: fg),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
