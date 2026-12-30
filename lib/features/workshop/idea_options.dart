import 'package:flutter/material.dart';
import 'draw_setting_controls.dart';
import 'workshop_cast_library.dart';
import 'idea_workspace.dart';
import 'star_cast_picker.dart';
import 'workshop_select.dart';
import 'rule_picker.dart';
import 'rule_summary.dart';
import 'role_source_controls.dart';
import 'workshop_sources.dart';

const defaultStarTokenBudget = 20000;

Future<IdeaRow?> chooseIdeaOptions(
  BuildContext context,
  IdeaRow current,
  List<IdeaRow> rules,
  List<IdeaRow> roles, [
  List<IdeaRow> models = const [],
  List<IdeaRow> categories = const [],
  IdeaRow materialNames = const {},
  IdeaWorkspace? workspace,
  String? plannerError,
]) {
  final result = {...current};
  final modelAnchor = GlobalKey();
  bool revealed = false;
  void revealPlanner() {
    if (plannerError == null || revealed) return;
    revealed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Wait for the catalog. During loading the bottom of the dialog can
      // still be too short to scroll both the warning and picker into view.
      final anchor = modelAnchor.currentContext;
      if (anchor != null) Scrollable.ensureVisible(anchor, alignment: .08);
    });
  }

  final hasLibraries = workspace?.readLibraries != null;
  final library = WorkshopCastLibrary(roles);
  Future<List<IdeaRow>>? modelRequest;
  var cast = List<String>.from(current['cast'] ?? const []);
  var useCast = current['noCast'] == true
      ? 'none'
      : current['randomCast'] == true
      ? 'random'
      : cast.isEmpty
      ? 'rule'
      : 'fixed';
  var randomGirls = current['randomGirls'] == true;
  var randomCount = current['randomCount'] as int? ?? 1;
  final savedBudget = current['tokenBudget'];
  var customBudget =
      savedBudget is int &&
      savedBudget > 0 &&
      savedBudget != defaultStarTokenBudget;
  var budgetText = customBudget ? '$savedBudget' : '$defaultStarTokenBudget';
  var rule = rules.where((r) => r['id'] == current['preset']).firstOrNull;
  return showDialog<IdeaRow>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final needsRoster =
            hasLibraries &&
            rule?['id'] != designRuleId &&
            (useCast == 'fixed' || useCast == 'random');
        if (needsRoster) library.start(workspace!, result);
        return ListenableBuilder(
          listenable: library,
          builder: (context, _) {
            final waiting = needsRoster && library.loading;
            final roster = library.roster;
            final selected = cast.where(roster.containsKey).toList();
            final resolving = waiting && cast.length != selected.length;
            final theme = Theme.of(context);
            final colors = theme.colorScheme;
            final help = theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            );
            final restricted = usesRestricted(rule?['settings']);
            final scope = restricted
                ? 'reviewed'
                : (result['scope'] as String?) ?? '';
            final budget = customBudget
                ? int.tryParse(budgetText.trim(), radix: 10)
                : defaultStarTokenBudget;
            final invalidBudget = budget == null || budget <= 0;

            Widget modelField(
              List<IdeaRow> choices,
              String label,
              String key,
              String hint,
            ) {
              final value = result[key] as String? ?? '';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(label, style: theme.textTheme.labelMedium),
                  const SizedBox(height: 5),
                  WorkshopSelect<String>(
                    id: 'workshop-model-$key',
                    value: value,
                    choices: {
                      '': '跟随当前助手',
                      if (value.isNotEmpty &&
                          !choices.any((r) => r['id'] == value))
                        value: '已选模型暂不可用',
                      for (final x in choices)
                        x['id'] as String: x['name'] as String,
                    },
                    onChanged: (v) => update(() => result[key] = v),
                  ),
                  const SizedBox(height: 3),
                  Text(hint, style: help),
                ],
              );
            }

            Widget modelSettings(List<IdeaRow> choices) {
              revealPlanner();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  modelField(
                    choices.where((m) => m['writerOnly'] != true).toList(),
                    '抽卡模型',
                    'planner',
                    '通常请求 3 次。算上角色核对、补抽和重试，每批最多请求 7 次。',
                  ),
                  const SizedBox(height: 10),
                  SettingCard(
                    children: [
                      SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        title: const Text('抽卡使用流式回复'),
                        subtitle: const Text('仅影响抽牌，实际接收方式由接口决定。'),
                        value: result['plannerStream'] == true,
                        onChanged: (v) =>
                            update(() => result['plannerStream'] = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  modelField(
                    choices,
                    '写词模型',
                    'writer',
                    choices.any((m) => m['writerOnly'] == true)
                        ? 'Antigravity 仅负责写词，每张卡请求一次。抽卡请另选模型，出图仍走原绘图渠道。'
                        : '写词填入画布或直接出图时使用。写词模型可能按用量计费。',
                  ),
                ],
              );
            }

            final count = rule?['settings']?['count'] as int?;
            final designing = rule?['id'] == designRuleId;
            final eligible = useCast != 'random'
                ? 0
                : roster.values
                      .where(
                        (r) => !randomGirls || WorkshopCastLibrary.isGirl(r),
                      )
                      .map(castIdentity)
                      .toSet()
                      .length;
            final needed = count ?? randomCount;
            final duplicate =
                selected.map((id) => castIdentity(roster[id]!)).toSet().length <
                selected.length;
            final invalidCast =
                selected.isEmpty ||
                duplicate ||
                (count != null && selected.length != count) ||
                selected.length > 6;
            Widget group(List<Widget> children) => SettingCard(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ],
            );
            return AlertDialog(
              backgroundColor: settingsBackground(theme),
              surfaceTintColor: Colors.transparent,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 18,
              ),
              title: const Text('抽牌设置'),
              contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              content: SizedBox(
                width: 570,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('抽取规则', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 6),
                      SettingCard(
                        children: [
                          ListTile(
                            title: Text(rule?['name'] ?? '自由抽牌'),
                            subtitle: Text(
                              rules.isEmpty
                                  ? '请先到「规则与模板」添加一条抽取规则。'
                                  : rule == null
                                  ? '从多套规则中挑选合适的组合，最多出 3 张牌。'
                                  : [
                                      ?ruleCaption(
                                        rule!['settings']['direction'],
                                      ),
                                      ruleSummary(
                                        rule!['settings'],
                                        categories,
                                        batch: false,
                                      ),
                                      ...ruleCategories(
                                        rule!['settings'],
                                        categories,
                                        summarize: true,
                                        materialNames: materialNames,
                                      ),
                                    ].join(' · '),
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: const Icon(
                              Icons.unfold_more_rounded,
                              size: 20,
                            ),
                            onTap: rules.isEmpty
                                ? null
                                : () async {
                                    final choice = await chooseDrawRule(
                                      context,
                                      rules,
                                      categories,
                                      rule?['id'] ?? '',
                                      ai: true,
                                      materialNames: materialNames,
                                    );
                                    if (choice != null && context.mounted) {
                                      update(
                                        () => rule = choice['id'] == ''
                                            ? null
                                            : choice,
                                      );
                                    }
                                  },
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text('素材范围', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 6),
                      group([
                        if (restricted)
                          const Text('全部已审核 · 限制题材仅在指定规则时抽取')
                        else
                          SegmentedButton<String>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: '', label: Text('两种都试')),
                              ButtonSegment(
                                value: 'common',
                                label: Text('常用精选'),
                              ),
                              ButtonSegment(
                                value: 'reviewed',
                                label: Text('全部已审核'),
                              ),
                            ],
                            selected: {scope},
                            onSelectionChanged: (s) =>
                                update(() => result['scope'] = s.first),
                          ),
                        if (!restricted) ...[
                          const SizedBox(height: 6),
                          Text(
                            [
                              switch (scope) {
                                'common' => '只从标为「常用精选」的素材中抽取。',
                                'reviewed' => '包括常用精选和其他已审核素材。',
                                _ => '分别尝试常用精选和全部已审核素材，再比较结果。',
                              },
                              if (rule != null &&
                                  expandsReviewed(rule!['settings']))
                                expandedScopeHint
                              else if (rule != null &&
                                  hasMaterialLimits(rule!['settings']))
                                '仍按规则限定的素材抽取。',
                            ].join(),
                            style: help,
                          ),
                        ],
                      ]),
                      const SizedBox(height: 14),
                      if (designing)
                        const Text('每张牌都是新角色，不使用已有 OC。')
                      else ...[
                        Text('角色', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 6),
                        group([
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SegmentedButton<String>(
                              key: const ValueKey('star-cast-mode'),
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: 'rule',
                                  label: Text('按规则'),
                                ),
                                ButtonSegment(
                                  value: 'random',
                                  label: Text('随机 OC'),
                                ),
                                ButtonSegment(
                                  value: 'fixed',
                                  label: Text('指定 OC'),
                                ),
                                ButtonSegment(
                                  value: 'none',
                                  label: Text('不使用 OC'),
                                ),
                              ],
                              selected: {useCast},
                              onSelectionChanged: (s) =>
                                  update(() => useCast = s.first),
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (needsRoster &&
                              !waiting &&
                              library.warning.isNotEmpty)
                            TextButton(
                              onPressed: library.retry,
                              child: Text('${library.warning}，点击重试'),
                            ),
                          if (useCast == 'random') ...[
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (count == null) ...[
                                  const Text('出场人数'),
                                  DropdownButton<int>(
                                    key: const ValueKey('star-random-count'),
                                    value: randomCount,
                                    isDense: true,
                                    items: [
                                      for (var i = 1; i <= 6; i++)
                                        DropdownMenuItem(
                                          value: i,
                                          child: Text('$i 人'),
                                        ),
                                    ],
                                    onChanged: (v) =>
                                        update(() => randomCount = v!),
                                  ),
                                ] else
                                  Text('预设需要 $count 人'),
                                FilterChip(
                                  label: const Text('只抽女孩'),
                                  showCheckmark: false,
                                  selected: randomGirls,
                                  onSelected: (v) =>
                                      update(() => randomGirls = v),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              waiting
                                  ? '已加载 $eligible 位符合条件的 OC，正在补齐角色库…'
                                  : eligible < needed
                                  ? '符合条件的 OC 只有 $eligible 位，当前需要 $needed 位。请调整人数或筛选。'
                                  : '可抽 $eligible 位 OC。同一角色的不同形态算一位，同批优先换人。',
                              style: !waiting && eligible < needed
                                  ? help?.copyWith(color: colors.error)
                                  : help,
                            ),
                          ] else if (useCast == 'fixed') ...[
                            if (!waiting && selected.length != cast.length)
                              Text(
                                '部分已选角色不在当前范围内，应用后只保留下方角色。',
                                style: help?.copyWith(color: colors.error),
                              ),
                            StarCastPicker(
                              library: library,
                              selected: resolving ? cast : selected,
                              requiredCount: count,
                              duplicate: duplicate,
                              onChanged: (ids) => update(() => cast = ids),
                            ),
                          ] else
                            Text(
                              useCast == 'none'
                                  ? '只保留规则中的人数，不从角色库抽取。'
                                  : restricted
                                  ? '这套规则默认不抽 OC。选择「随机 OC」或「指定 OC」可以更改。'
                                  : '预设决定人数和是否使用 OC，未指定时沿用手动抽取设置。来源按下方范围选择。',
                              style: help,
                            ),
                        ]),
                      ],
                      if (hasLibraries && !designing && useCast != 'none') ...[
                        const SizedBox(height: 14),
                        Text('角色库范围', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 6),
                        group([
                          RoleSourceControls(
                            value: WorkshopSources.read(result['roleSources']),
                            onChanged: (v) => update(() {
                              final old = WorkshopSources.read(
                                result['roleSources'],
                              );
                              if (old.mode == v.mode) library.reset();
                              result['roleSources'] = v.toJson();
                            }),
                          ),
                        ]),
                      ],
                      const SizedBox(height: 14),
                      Text('Token 预算', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 6),
                      group([
                        SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: false,
                              label: Text('默认 20,000'),
                            ),
                            ButtonSegment(value: true, label: Text('自定义')),
                          ],
                          selected: {customBudget},
                          onSelectionChanged: (s) =>
                              update(() => customBudget = s.first),
                        ),
                        if (customBudget) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            initialValue: budgetText,
                            keyboardType: TextInputType.number,
                            selectAllOnFocus: true,
                            style: theme.textTheme.bodyMedium,
                            decoration: InputDecoration(
                              labelText: '每批上限',
                              suffixText: 'Tokens',
                              border: const OutlineInputBorder(),
                              isDense: true,
                              errorText: invalidBudget ? '请输入有效的正整数' : null,
                            ),
                            onChanged: (v) => update(() => budgetText = v),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          '每批抽牌累计输入和输出，完成即停，无需用满。接口未返回用量时按估算值计算。',
                          style: help,
                        ),
                      ]),
                      const SizedBox(height: 12),
                      TextFormField(
                        initialValue: result['note'],
                        minLines: 2,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          labelText: '创作偏好（可选）',
                          hintText: '例如雨后的街角，想看人物之间的互动',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (v) => result['note'] = v,
                      ),
                      const SizedBox(height: 6),
                      ExpansionTile(
                        initiallyExpanded: plannerError != null,
                        tilePadding: EdgeInsets.zero,
                        shape: const Border(),
                        title: Text('模型与回复', style: theme.textTheme.titleSmall),
                        subtitle: Text(
                          ['planner', 'writer'].every((k) => result[k] == '')
                              ? '抽牌和写词都跟随当前助手'
                              : '已单独选择模型',
                          style: help,
                        ),
                        childrenPadding: const EdgeInsets.symmetric(
                          vertical: 8,
                        ),
                        children: [
                          if (plannerError != null &&
                              result['planner'] == current['planner'])
                            Container(
                              key: modelAnchor,
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.errorContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Semantics(
                                key: const ValueKey('workshop-planner-error'),
                                liveRegion: true,
                                child: Text(
                                  plannerError,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onErrorContainer,
                                  ),
                                ),
                              ),
                            ),
                          if (workspace == null || models.isNotEmpty)
                            modelSettings(models)
                          else
                            // Only the expanded section needs the model catalog.
                            Builder(
                              builder: (_) => FutureBuilder<List<IdeaRow>>(
                                future: modelRequest ??= workspace
                                    .request('workshop/models')
                                    .then(ideaRows),
                                builder: (context, snapshot) {
                                  if (snapshot.hasError) {
                                    revealPlanner();
                                    return TextButton(
                                      onPressed: () =>
                                          update(() => modelRequest = null),
                                      child: const Text('无法读取模型，点击重试'),
                                    );
                                  }
                                  if (!snapshot.hasData) {
                                    return const LinearProgressIndicator();
                                  }
                                  return modelSettings(snapshot.requireData);
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed:
                      invalidBudget ||
                          (needsRoster && library.failed) ||
                          (useCast == 'fixed' && resolving) ||
                          (!designing &&
                              ((useCast == 'fixed' && invalidCast) ||
                                  (useCast == 'random' && eligible < needed)))
                      ? null
                      : () => Navigator.pop(context, {
                          ...result,
                          'tokenBudget': budget,
                          'scope': scope,
                          'preset': rule?['id'] ?? '',
                          'noCast': useCast == 'none',
                          'randomCast': useCast == 'random',
                          'randomGirls': randomGirls,
                          'randomCount': randomCount,
                          'cast': useCast == 'fixed' ? selected : <String>[],
                        }),
                  child: const Text('应用'),
                ),
              ],
            );
          },
        );
      },
    ),
  ).whenComplete(library.dispose);
}
