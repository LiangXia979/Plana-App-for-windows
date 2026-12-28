part of 'app_help.dart';

bool _categoryQuestion(String raw) {
  final s = _compact(raw);
  return s.length <= 48 &&
      !RegExp('图库|相册|灵感|工坊|法典|预设|侧边栏|分区|标签库|文本分类|文本布局|文本文档').hasMatch(s) &&
      RegExp('分类|类别').hasMatch(s) &&
      RegExp('关闭|关掉|关了|怎么关|如何关|能关|关上|收起|折叠|隐藏|去掉|取消|不要|禁用|不显示').hasMatch(s);
}

const _categoryClarification = AppHelp(
  choices: [HelpChoice.fold(), HelpChoice.setting(SettingId.textCategories)],
);

HelpAnswer _categoryAnswer({bool attachment = false}) => _answer(
  '${attachment ? "按你的文字描述，" : ""}你想只收起当前分类，还是关闭文本布局中的分类显示？后者不影响芯片布局。',
  _categoryClarification,
);

HelpAnswer _foldInstructions() => _answer(
  '点分类标题左侧的小箭头即可收起，再点一次就能展开。收起不会删除提示词，也不影响生成。想恢复整段文本编辑，可以查看「文本分类」。',
  const AppHelp(choices: [HelpChoice.setting(SettingId.textCategories)]),
);

// Resolve anaphora only when the rest of the sentence contains no new
// subject. A different switch, drawing prompt or ordinary chat starts fresh.
String _withoutCourtesy(String text) => text
    .replaceAll(
      RegExp(
        '麻烦|请问|请|帮我|帮忙|给我|能不能|可以帮|我想要|我想|那就|那麻烦|一下|直接|就把|把|将|一下子|先|再|喵|呀|啊|吧|啦|哦|呢',
      ),
      '',
    )
    .replaceFirst(RegExp('^那(?!个)'), '');

int? _choiceIndex(String text) {
  final token = RegExp(
    r'^(?:我选|选择|选|要|就|用)?(?:第)?([1-9一二三四五六七八九两前后])(?:个|项|条|面|者)?(?:的|那个|这个|选项)?$',
  ).firstMatch(text)?[1];
  if (token == null) return null;
  if (token == '后') return -1;
  if (token == '前') return 0;
  if (token == '两') return 1;
  final n = int.tryParse(token);
  return n != null ? n - 1 : '一二三四五六七八九'.indexOf(token);
}

class _ReplyIntent {
  const _ReplyIntent(
    this.command, {
    this.question = false,
    this.conflict = false,
  });
  final String command;
  final bool question;
  final bool conflict;
}

_ReplyIntent? _replyIntent(String text) {
  final plain = _withoutCourtesy(text).replaceAll(
    RegExp(
      '这个开关|那个开关|这个设置|那个设置|这个选项|那个选项|刚才那个|刚才的|上面那个|上一个|这一个|这个|那个|它|该项|此项|这项|那项|开关',
    ),
    '',
  );
  final q =
      RegExp(
        '怎么|如何|在哪|哪里|现在|目前|什么|为何|吗|多少|状态|是否|还是|看看|查询|查看|可以不|有没有|是不是|能否|哪种|啥',
      ).hasMatch(plain) ||
      _negated.hasMatch(text);
  final action = plain.replaceAll(
    RegExp(
      '怎么|如何|在哪里|在哪|哪里|现在|目前|什么|为何|多少|状态|看看|查询|查看|可以不|有没有|是不是|可不可以|能否|哪种|还是|或者|或是|切换到|切换|换成|改成|换到|切到|改为|设为|调成|改回|设置为|显示为|需要|要不要|不要|取消|别|不用|不要|可以|是否|吗|是|为|已经|还|有|要|的|着|了|啥|就|也|和|或',
    ),
    '',
  );
  if (action.isEmpty) {
    return q || RegExp('在哪|这个|那个|它|刚才|这项|上一个').hasMatch(text)
        ? const _ReplyIntent('', question: true)
        : null;
  }
  const open = '打开|开启|启用|开起来|开|显示';
  const close = '关闭|关掉|关上|关|禁用|停用|隐藏';
  if (RegExp('^(?:$open)\$').hasMatch(action)) {
    return _ReplyIntent('开启', question: q);
  }
  if (RegExp('^(?:$close)\$').hasMatch(action)) {
    return _ReplyIntent('关闭', question: q);
  }
  if (RegExp('^(?:$open|$close){2}\$').hasMatch(action)) {
    return _ReplyIntent('', question: q, conflict: !q);
  }
  if (const {
    '独立窗口',
    '页面',
    '固定侧面',
    '跟随',
    '深色',
    '浅色',
    '跟随系统',
    '居中',
    '居左',
    '横向滑条',
    '侧边栏',
    '固定',
    '横向',
    '左侧',
    '滑条',
  }.contains(action)) {
    return _ReplyIntent('改成$action', question: q);
  }
  return null;
}

Future<HelpAnswer?> _contextReply(
  Ref ref,
  AppHelp context,
  String text,
  AssistantSettings prefs,
  List<SettingInfo> rows,
) async {
  if (context.featureId != null) {
    final answer = await _featureConversation(ref, context, text, prefs);
    if (answer != null || !ref.mounted) return answer;
  }
  var target = context.setting;
  final choices = context.choices;
  final plain = _withoutCourtesy(text);
  final remaining = plain.replaceAll(
    RegExp('打开|开启|关闭|关掉|关了|换成|改成|设置为|切到|启用|禁用'),
    '',
  );
  var index = _choiceIndex(remaining);
  if (index == -1) index = choices.length - 1;
  // Accept the visible title or an unambiguous short name as an answer.
  // An explicit, named command must still go through the existing permission
  // and exact-command checks. Only short selections use the preceding list.
  if (index == null && choices.isNotEmpty && remaining == plain) {
    final name = remaining
        .replaceFirst(RegExp('^(?:我选|选|要|就是)'), '')
        .replaceFirst(RegExp(r'(?:那个|这项|选项)$'), '');
    final byName = [
      for (final (i, c) in choices.indexed)
        for (final row in rows)
          if (c.setting == row.id &&
              name.length >= 2 &&
              _labels(row).any((label) => label.contains(name)))
            i,
    ];
    if (byName.length == 1) index = byName.single;
  }
  final category = choices.any((c) => c.setting == null);
  if (category &&
      RegExp(
        r'^(只|仅)?(收起|折叠|隐藏)(一下|当前|这|一个|这一|这个|个|分类|组|就好|就行|就行了)*$',
      ).hasMatch(plain)) {
    return _foldInstructions();
  }
  if (category &&
      RegExp(
        r'^(关掉|关闭|停用|禁用|恢复|切回)?(文本|文档|文字|彻底|整个|全部|所有|全局|分类开关|原来)(布局|模式|分类|的|那个|显示|开关|全文|编辑|都|关掉|关闭)*$',
      ).hasMatch(plain)) {
    index = choices.indexWhere((c) => c.setting == SettingId.textCategories);
  }
  final selected = index != null && choices.isNotEmpty;
  if (selected) {
    if (index < 0 || index >= choices.length) {
      return _answer('上一条有 ${choices.length} 个选项，请按顺序选择。', context);
    }
    target = choices[index].setting;
    if (target == null) return _foldInstructions();
  }
  final intent = _replyIntent(
    selected ? plain.replaceFirst(remaining, '') : text,
  );
  if (!selected && intent == null) {
    // Follow a page link with a short noun such as “分组” or “那拖动呢”.
    final area =
        context.area ?? rows.where((r) => r.id == target).firstOrNull?.area;
    if (area != null &&
        text.length <= 18 &&
        !_action.hasMatch(text) &&
        !_asksForLocation(text) &&
        _pageFor(_searchKey(text)) == null) {
      final key = _searchKey(text);
      final local = _rankSettings(
        key,
        rows,
        area: area,
      ).where((r) => r.score >= 65).map((r) => r.row).toList();
      if (local.length == 1) {
        return _settingReply(ref, '', local.first, prefs, allowDirect: false);
      }
      if (local.length > 1) return _choicesAnswer(local, area: area);
    }
    return null;
  }
  if (target == null) {
    if (choices.isNotEmpty) {
      return _answer('你指的是哪一项？请点选或回复序号。我还没有改动设置。', context);
    }
    if (context.area case final area?) {
      final page = _pageAnswer(area, rows);
      if (intent?.command.isEmpty ?? true) return page;
      return _answer(
        '「${area.label(l10nNow)}」是设置页面。点「前往设置」打开页面，或告诉我你想调整的具体选项。我没有修改设置。',
        page.help,
      );
    }
    return _answer('上一条没有定位到具体开关。请告诉我设置名称或所在页面，我没有修改设置。');
  }
  final row = rows.where((r) => r.id == target).firstOrNull;
  if (row == null) return _answer('这个设置当前不可用，我没有修改。');
  if (intent?.conflict == true) {
    return _answer('想开启还是关闭「${row.label}」？请只选一个操作。', AppHelp(setting: row.id));
  }
  final response = await _settingReply(
    ref,
    intent == null || intent.question ? '' : intent.command,
    row,
    prefs,
    allowDirect: false,
  );
  if (intent?.question == true &&
      RegExp('怎么|如何|哪里|在哪|哪儿').hasMatch(text) &&
      intent!.command.isNotEmpty &&
      appPreferences[row.id]?.values.first == '关闭') {
    return (
      text: '要${intent.command}「${row.label}」，可点「前往设置」调整开关。\n${response.text}',
      help: response.help,
    );
  }
  return response;
}
