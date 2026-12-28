part of 'app_help.dart';

// Only remove navigation words for lookup. The write path always sees the
// actual user input, never a normalized title or a suggested model command.
String _searchKey(String normalized) => _compact(_topic(normalized))
    .replaceAll(
      RegExp(
        '应用设置|软件设置|偏好设置|设置|的|入口|选项|页面|在哪儿|怎么找|能不能|想要|我想|帮我|在哪|怎么|哪里|位置在哪|找不到|开关在哪里|前往|跳转到|打开|关闭|启用|停用|进入|显示一下|这个|那个|麻烦|一下|喵',
      ),
      '',
    )
    .replaceAll(RegExp(r'^(?:那|把|去|找|查|看|有|在)+|(?:吗|呢|呀|啊|吧|了)$'), '');

const _pageAliases = {
  SettingsArea.gallerySave: '图库 相册 图库和保存 相册与保存',
  SettingsArea.appearance: '外观 外观和体验 主题与外观',
  SettingsArea.shortcuts: '快捷键 热键 快捷键设置 组合键 hotkeys shortcuts',
  SettingsArea.generation: '生成 生图 出图 绘图',
  SettingsArea.account: '账号 帐号 账户 账号和接入',
  SettingsArea.network: '网络 代理 网络和代理',
  SettingsArea.dataImport: '备份 备份和导入 恢复备份',
  SettingsArea.presets: '提示词预设',
  SettingsArea.storage: '存储 存储管理 空间管理',
  SettingsArea.stats: '统计 数据统计',
  SettingsArea.about: '关于plana 关于',
};

SettingsArea? _pageFor(String key) {
  if (key.isEmpty) return null;
  for (final area in SettingsArea.values) {
    if (key == _compact(area.label(l10nNow)) ||
        _pageAliases[area]!.split(' ').contains(key)) {
      return area;
    }
  }
  return null;
}

HelpAnswer _pageAnswer(
  SettingsArea area,
  List<SettingInfo> rows, {
  bool matched = false,
}) {
  final groups = {
    for (final r in rows)
      if (r.area == area) r.group,
  }..remove(area.label(l10nNow));
  final detail = groups.isEmpty ? '' : '\n这里可以找到「${groups.join("」「")}」。';
  return _answer(
    '${matched ? "你可能在找" : "在"}「我的 → ${area.label(l10nNow)}」。$detail',
    AppHelp(area: area, matched: matched),
  );
}

HelpAnswer _choicesAnswer(
  List<SettingInfo> rows, {
  bool matched = false,
  SettingsArea? area,
  String? prompt,
}) {
  final choices = rows.take(3).map((r) => HelpChoice.setting(r.id)).toList();
  final heading = prompt ?? (matched ? '我找到了几个可能相关的设置。' : '我不确定你指的是哪一项，没有修改。');
  return _answer(
    '$heading\n可以点选，也可以回复「第一个」或设置名称。',
    AppHelp(area: area, choices: choices, matched: matched),
  );
}

// Character pairs keep Chinese word boundaries local and avoid considering
// isolated characters (e.g. 图、开) evidence for an unrelated setting.
Set<String> _pairs(String s) => {
  for (int i = 1; i < s.length; i++) s.substring(i - 1, i + 1),
};

class _RankedSetting {
  const _RankedSetting(this.row, this.score);
  final SettingInfo row;
  final int score;
}

List<_RankedSetting> _rankSettings(
  String key,
  List<SettingInfo> rows, {
  SettingsArea? area,
}) {
  if (key.length < 2) return const [];
  final tokens = _pairs(key);
  final found = <_RankedSetting>[];
  for (final row in rows) {
    if (area != null && area != row.area) continue;
    final terms = {..._labels(row), ...row.aliases.split(' ').map(_compact)};
    var score = 0;
    for (final name in terms) {
      if (name.length < 2) continue;
      final isLabel = name == _compact(row.label);
      final int s;
      if (name == key) {
        s = isLabel ? 110 : 100;
      } else if (name.contains(key)) {
        s = (isLabel ? 65 : 50) + 20 * key.length ~/ name.length;
      } else if (key.contains(name)) {
        s = 35 + 50 * name.length ~/ key.length;
      } else {
        final pairs = _pairs(name);
        s =
            100 *
            pairs.intersection(tokens).length ~/
            (pairs.length + tokens.length);
      }
      if (s > score) score = s;
    }
    if (score < 25 && row.details.any((d) => _compact(d).contains(key))) {
      score = 25;
    }
    if (score > 0) found.add(_RankedSetting(row, score));
  }
  found.sort(
    (a, b) => b.score != a.score
        ? b.score.compareTo(a.score)
        : a.row.id.index.compareTo(b.row.id.index),
  );
  return found;
}

// A route like "图库的设置" should open a page. Never let a short word in
// the body of a backup article become the answer to a navigation question.
bool _asksForLocation(String text) => RegExp(
  '设置|选项|开关|在哪|哪里|哪儿|怎么找|入口|前往|跳转|怎么进|找不到|怎么打开|如何打开|怎么调|如何调|怎么改|如何改|怎么关|如何关|怎么开|如何开',
).hasMatch(text);

bool _weakGuideHit(String query, ManualHit hit) {
  final q = _searchKey(query);
  if (q.length < 2) return true;
  if (_compact(hit.title).contains(q)) return false;
  // Guide steps with an explicit destination can still answer a location
  // question. A passing mention without a destination cannot.
  final quote = _compact(hit.quote);
  if (!quote.contains(q)) return true;
  return !RegExp('→|前往|点击|打开|点按|位于|设置里|设置中|开关').hasMatch(hit.quote);
}
