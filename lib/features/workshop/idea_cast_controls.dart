import 'package:flutter/material.dart';
import 'idea_workspace.dart';

class IdeaCastControls extends StatelessWidget {
  const IdeaCastControls({
    super.key,
    required this.settings,
    required this.onChanged,
    this.workspace,
    this.compact = false,
  });
  final IdeaRow settings;
  final ValueChanged<IdeaRow>? onChanged;
  final IdeaWorkspace? workspace;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final count = settings['count'] as int? ?? 1;
    final enabled = settings['useOC'] != false;
    final selected = List<String>.from(settings['selected'] ?? const []);
    void resize(int n) => onChanged!({
      'count': n,
      if (selected.length > n) 'selected': selected.take(n).toList(),
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Text('画面人数')),
            IconButton(
              tooltip: '减少画面人数',
              icon: const Icon(Icons.remove, size: 17),
              onPressed: onChanged != null && count > 1
                  ? () => resize(count - 1)
                  : null,
            ),
            Text('$count', textAlign: TextAlign.center),
            IconButton(
              tooltip: '增加画面人数',
              icon: const Icon(Icons.add, size: 17),
              onPressed: onChanged != null && count < 6
                  ? () => resize(count + 1)
                  : null,
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          visualDensity: compact ? VisualDensity.compact : null,
          title: const Text('使用角色库'),
          value: enabled,
          onChanged: onChanged == null ? null : (v) => onChanged!({'useOC': v}),
        ),
        if (enabled && workspace != null)
          _CastSlots(
            api: workspace!,
            compact: compact,
            count: count,
            selected: selected,
            onChanged: onChanged,
          ),
      ],
    );
  }
}

class _CastSlots extends StatefulWidget {
  const _CastSlots({
    required this.api,
    required this.compact,
    required this.count,
    required this.selected,
    required this.onChanged,
  });
  final IdeaWorkspace api;
  final bool compact;
  final int count;
  final List<String> selected;
  final ValueChanged<IdeaRow>? onChanged;
  @override
  State<_CastSlots> createState() => _CastSlotsState();
}

class _CastSlotsState extends State<_CastSlots> {
  late Future<List<IdeaRow>> roster = readRoster();
  int? active;
  String query = '';
  Future<List<IdeaRow>> readRoster() async =>
      ideaRows((await widget.api.request('ideas/ocs'))['records']);
  @override
  void didUpdateWidget(_CastSlots old) {
    super.didUpdateWidget(old);
    if (active != null && active! >= widget.count) active = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final change = widget.onChanged;
    final selected = List.generate(
      widget.count,
      (i) => i < widget.selected.length ? widget.selected[i] : '',
    );
    return FutureBuilder<List<IdeaRow>>(
      future: roster,
      builder: (context, snap) {
        final rows = snap.data ?? const <IdeaRow>[];
        final byId = {for (final r in rows) r['id']: r};
        final slot = active;
        final occupied = {
          for (var i = 0; i < selected.length; i++)
            if (i != slot && byId.containsKey(selected[i]))
              byId[selected[i]]!['name'],
        };
        void choose(String id) {
          selected[slot!] = id;
          setState(() => active = null);
          change!({'selected': selected});
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.compact)
              Text('指定角色或形态', style: theme.textTheme.labelLarge),
            Wrap(
              spacing: 5,
              runSpacing: 3,
              children: [
                for (var i = 0; i < selected.length; i++)
                  ChoiceChip(
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: Text(
                      "${i + 1} · ${selected[i].isEmpty ? '随机' : byId[selected[i]]?['displayName'] ?? (snap.hasData ? '已移除的形态' : '已指定')}",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    showCheckmark: false,
                    selected: slot == i,
                    tooltip: '选择第 ${i + 1} 位的角色或形态',
                    onSelected: change == null
                        ? null
                        : (v) => setState(() {
                            active = v ? i : null;
                            if (v) roster = readRoster();
                            query = '';
                          }),
                  ),
              ],
            ),
            if (slot != null) ...[
              TextField(
                key: ValueKey(slot),
                autofocus: true,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '搜索角色或形态',
                  prefixIcon: const Icon(Icons.search, size: 16),
                  suffixIcon: IconButton(
                    tooltip: '收起选择',
                    onPressed: () => setState(() => active = null),
                    icon: const Icon(Icons.close, size: 16),
                  ),
                ),
                onChanged: (v) =>
                    setState(() => query = v.trim().toLowerCase()),
              ),
              if (selected[slot].isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.casino_outlined, size: 16),
                    onPressed: change == null ? null : () => choose(''),
                    label: Text('第 ${slot + 1} 位改为随机'),
                  ),
                ),
              if (snap.hasError)
                TextButton.icon(
                  onPressed: () => setState(() => roster = readRoster()),
                  icon: const Icon(Icons.refresh),
                  label: const Text('角色库读取失败，重试'),
                )
              else if (!snap.hasData)
                const LinearProgressIndicator()
              else
                Builder(
                  builder: (context) {
                    final matches = rows
                        .where(
                          (r) => r['displayName']
                              .toString()
                              .toLowerCase()
                              .contains(query),
                        )
                        .toList();
                    if (matches.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('没有匹配的角色或形态'),
                      );
                    }
                    return ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 184),
                      child: ListView.builder(
                        primary: false,
                        shrinkWrap: true,
                        itemCount: matches.length,
                        itemBuilder: (context, i) {
                          final r = matches[i];
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
                            ),
                            selected: r['id'] == selected[slot],
                            title: Text(
                              r['displayName'],
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            enabled:
                                change != null && !occupied.contains(r['name']),
                            onTap: () => choose(r['id']),
                          );
                        },
                      ),
                    );
                  },
                ),
            ],
          ],
        );
      },
    );
  }
}
