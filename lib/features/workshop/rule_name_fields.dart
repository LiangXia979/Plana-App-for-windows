import 'package:flutter/material.dart';
import 'idea_workspace.dart';
import 'rule_summary.dart';

class RuleNameFields extends StatefulWidget {
  const RuleNameFields({
    super.key,
    this.initial = '',
    required this.rules,
    required this.onChanged,
    this.onSubmitted,
  });
  final String initial;
  final List<IdeaRow> rules;
  final ValueChanged<String> onChanged;
  final VoidCallback? onSubmitted;
  @override
  State<RuleNameFields> createState() => _RuleNameFieldsState();
}

class _RuleNameFieldsState extends State<RuleNameFields> {
  late final split = widget.initial.indexOf('·');
  late final group = TextEditingController(
    text: split > 0 ? widget.initial.substring(0, split).trim() : '',
  );
  late String name = split > 0
      ? widget.initial.substring(split + 1).trim()
      : widget.initial;
  @override
  void dispose() {
    group.dispose();
    super.dispose();
  }

  void changed() {
    final prefix = group.text.trim();
    widget.onChanged(
      name.trim().isEmpty
          ? ''
          : prefix.isEmpty
          ? name.trim()
          : '$prefix · ${name.trim()}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = {
      for (final r in widget.rules)
        if (r['name'].toString().contains('·')) ruleGroupName(r['name']),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextFormField(
          autofocus: widget.onSubmitted != null,
          initialValue: name,
          decoration: const InputDecoration(
            labelText: '名称',
            hintText: '如「湖边散步」',
          ),
          onChanged: (v) {
            name = v;
            changed();
          },
          onFieldSubmitted: (_) => widget.onSubmitted?.call(),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: group,
          decoration: InputDecoration(
            labelText: '分组（可选）',
            hintText: '输入新分组，留空归入「我的规则」',
            suffixIcon: groups.isEmpty
                ? null
                : PopupMenuButton<String>(
                    tooltip: '选择已有分组',
                    icon: const Icon(Icons.arrow_drop_down),
                    onSelected: (v) {
                      group.text = v;
                      changed();
                    },
                    itemBuilder: (_) => [
                      for (final g in groups)
                        PopupMenuItem(value: g, child: Text(g)),
                    ],
                  ),
          ),
          onChanged: (_) => changed(),
        ),
      ],
    );
  }
}
