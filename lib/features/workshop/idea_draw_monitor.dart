import 'package:flutter/material.dart';
import 'idea_workspace.dart';

class IdeaDrawMonitor extends StatelessWidget {
  const IdeaDrawMonitor({
    super.key,
    required this.events,
    this.audit,
    this.supplements = const [],
  });
  final List<IdeaRow>? events;
  final IdeaRow? audit;
  final List<String> supplements;

  @override
  Widget build(BuildContext context) {
    final log = events;
    final draws = log?.where((e) => e['kind'] == 'draw').toList() ?? [];
    final queries = log?.where((e) => e['kind'] == 'related').length ?? 0;
    final rounds = draws.map((e) => e['round']).toSet().length;
    final scope = audit == null ? '本次' : '此牌';
    final chats = log?.where((e) => e['kind'] == 'model').length ?? 0;
    final counted =
        chats > 0 || (draws.isNotEmpty && draws.first.containsKey('unique'));
    final modelSummary = counted ? ' · 本批模型请求 $chats 次' : '';
    final summary = log == null
        ? '旧牌没有引擎记录'
        : draws.isEmpty
        ? '尚无抽取回执'
        : '$scope实抽 $rounds 轮 · ${draws.length} 次抽取 · 联想 $queries 次';
    final selection = audit?['approvedRound'] == null
        ? '最终选用首批第 ${audit?['initial']} 组的候选 ${audit?['variant']}'
        : '第 ${audit?['approvedRound']} 轮确认候选 ${audit?['variant']}';
    final related = supplements.isEmpty
        ? '未采用联想素材'
        : '采用联想：${supplements.join('、')}';
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 930),
        child: ExpansionTile(
          key: ValueKey('idea-monitor-${audit?['branch'] ?? 0}'),
          leading: const Icon(Icons.timeline, size: 20),
          title: const Text('素材引擎记录'),
          subtitle: Text('$summary$modelSummary'),
          enabled: log != null && log.isNotEmpty,
          childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final e in log ?? <IdeaRow>[])
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(_line(e)),
              ),
            if (audit != null) Text('$selection · $related'),
          ],
        ),
      ),
    );
  }

  String _line(IdeaRow e) {
    if (e['kind'] == 'model') return '聊天模型 · ${e['stage']}';
    if (e['kind'] == 'unavailable') return '${e['rule']} · ${e['message']}';
    final round = '第 ${e['round']} 轮';
    if (e['branch'] == 0 && e.containsKey('unique')) {
      final scope = e['scope'] == 'common' ? '常用精选' : '全部已审核';
      return '$round · ${e['rule']} · $scope · 抽出 ${e['count']} 组，纳入 ${e['unique']} 组';
    }
    if (e['branch'] == 0) return '$round · 首批抽出 ${e['count']} 组';
    final direction = audit == null ? ' · 方向 ${e['branch']}' : '';
    if (e['kind'] == 'decision') {
      final action = switch (e['action']) {
        'accept' => '已选定',
        'fresh' => '重新找方向',
        'exhausted' => '结束此方向',
        _ => '继续补抽',
      };
      return '$round$direction · 候选 ${e['candidate']} · $action · ${e['focus']}';
    }
    final target = e['target'] == null ? '' : '候选 ${e['target']}';
    if (e['kind'] == 'related') {
      return '$round$direction · $target联想查询，返回 ${e['count']} 项';
    }
    final locks = (e['locks'] as List).join('、');
    final cast = (e['cast'] as List? ?? []).join('、');
    if (e.containsKey('mode')) {
      final mode = e['mode'] == 'fresh' ? '整组换新' : '定向补抽';
      return '$round$direction · $mode · 新增 ${e['unique']} 组'
          '${locks.isEmpty ? '' : ' · 锁定 $locks'}${cast.isEmpty ? '' : ' · 保留角色 $cast'}';
    }
    final path = target.isEmpty ? '重抽' : '从候选 ${e['source']} 重抽为$target';
    return '$round$direction · $path · ${locks.isEmpty ? '未锁素材' : '锁定 $locks'}${cast.isEmpty ? '' : ' · 保留角色 $cast'}';
  }
}
