part of 'desktop_profile_page.dart';

class _SettingHit {
  const _SettingHit(this.section, this.id, this.label, this.group);

  final _Section section;
  final SettingId? id;
  final String label;
  final String group;
}

String _normalize(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[\s·「」＆&]'), '');

/// Index localized labels and option text only. No account data or user content.
List<_SettingHit> _searchSettings(
  AppLocalizations l,
  WidgetRef ref,
  String query,
  Iterable<_Section> sections,
) {
  final words = query
      .trim()
      .split(RegExp(r'\s+'))
      .map(_normalize)
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return const [];
  final retry =
      ref.watch(genSettingsProvider).value?.retryOn429 ??
      const GenSettings().retryOn429;
  final jpg = ref.watch(saveSettingsProvider).value?.format == SaveFormat.jpg;
  final external = ref.watch(ocSourcesProvider).value?.isNotEmpty == true;
  final blocklist = ref.watch(extendedAccessProvider) || external;
  final ranked = <(int, _SettingHit)>[];

  void match(_SettingHit hit, String aliases, List<String> details) {
    final title = _normalize(hit.label);
    final synonyms = _normalize(aliases);
    final other = _normalize(
      [hit.group, hit.section.label(l), ...details].join('|'),
    );
    int score = 0;
    for (final word in words) {
      if (title == word) {
        score += 100;
      } else if (title.contains(word)) {
        score += 50;
      } else if (synonyms.contains(word)) {
        score += 20;
      } else if (other.contains(word)) {
        score += 5;
      } else {
        return;
      }
    }
    ranked.add((score, hit));
  }

  for (final section in sections) {
    match(
      _SettingHit(section, null, section.label(l), section.group(l)),
      section == _Section.shortcuts ? '热键 快捷键 组合键 hotkey shortcut' : '',
      const [],
    );
  }
  for (final row in settingsCatalog(
    l,
    retry: retry,
    jpg: jpg,
    blocklist: blocklist,
    external: external,
  )) {
    match(
      _SettingHit(_profileSection(row.area), row.id, row.label, row.group),
      row.aliases,
      row.details,
    );
  }
  ranked.sort((a, b) {
    final byScore = b.$1.compareTo(a.$1);
    if (byScore != 0) return byScore;
    final bySection = a.$2.section.index.compareTo(b.$2.section.index);
    if (bySection != 0) return bySection;
    return (a.$2.id?.index ?? -1).compareTo(b.$2.id?.index ?? -1);
  });
  return [for (final (_, hit) in ranked) hit];
}

class _SettingsSearchField extends ConsumerWidget {
  const _SettingsSearchField({
    required this.controller,
    required this.focusNode,
    required this.onKeyEvent,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final FocusOnKeyEventCallback onKeyEvent;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final shortcut = ref.watch(desktopShortcutsProvider)[DesktopCommand.search];
    final scheme = context.scheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return Focus(
      canRequestFocus: false,
      onKeyEvent: onKeyEvent,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final showHint =
              bounds.maxWidth >=
              176 * MediaQuery.textScalerOf(context).scale(1);
          return TextField(
            key: const ValueKey('profile-settings-search'),
            controller: controller,
            focusNode: focusNode,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => onSubmit(),
            style: context.texts.bodySmall,
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: scheme.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 13,
              ),
              hintText: l.profileSearch,
              hintStyle: context.texts.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              prefixIcon: const Icon(Icons.search, size: 18),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 34,
                minHeight: 38,
              ),
              suffixIconConstraints: const BoxConstraints(
                minWidth: 34,
                minHeight: 34,
                maxHeight: 38,
              ),
              suffixIcon: controller.text.isNotEmpty
                  ? IconButton(
                      key: const ValueKey('profile-search-clear'),
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).clearButtonTooltip,
                      icon: const Icon(Icons.close, size: 16),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        controller.clear();
                        focusNode.requestFocus();
                      },
                    )
                  : showHint && shortcut != null
                  ? Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Text(
                          shortcutLabel(shortcut),
                          style: context.texts.labelSmall?.copyWith(
                            color: scheme.outline,
                          ),
                        ),
                      ),
                    )
                  : null,
              border: border,
              enabledBorder: border,
              focusedBorder: border.copyWith(
                borderSide: BorderSide(color: scheme.primary, width: 1.5),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SettingsResults extends StatelessWidget {
  const _SettingsResults({
    required this.hits,
    required this.current,
    required this.activeKey,
    required this.onSelect,
  });
  final List<_SettingHit> hits;
  final int current;
  final GlobalKey activeKey;
  final ValueChanged<_SettingHit> onSelect;

  @override
  Widget build(BuildContext context) {
    if (hits.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          context.l10n.profileSearchEmpty,
          style: context.texts.bodySmall,
        ),
      );
    }
    final scheme = context.scheme;
    return SingleChildScrollView(
      key: const ValueKey('profile-settings-results'),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, hit) in hits.indexed)
            Padding(
              key: index == current ? activeKey : null,
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                color: index == current
                    ? scheme.primaryContainer.withValues(alpha: .65)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey(
                    'profile-result-${hit.id?.name ?? hit.section.name}',
                  ),
                  onTap: () => onSelect(hit),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hit.label,
                          style: context.texts.bodySmall!.copyWith(
                            fontWeight: FontWeight.w600,
                            color: index == current
                                ? scheme.primary
                                : scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          hit.id == null ||
                                  hit.section.label(context.l10n) == hit.group
                              ? hit.group
                              : '${hit.section.label(context.l10n)} · ${hit.group}',
                          style: context.texts.labelSmall!.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
