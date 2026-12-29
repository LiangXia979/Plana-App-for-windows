part of 'app_help.dart';

// The only constraints that may survive a turn are these public concepts.
// They narrow a read, never authorize an action or carry user text forward.
enum HelpLimit {
  wordsOnly('只取提示词'),
  parametersOnly('只取参数'),
  keepParameters('保留现有设置和参数'),
  keepCharacters('不导入角色'),
  keepWords('保留原有提示词'),
  keepOriginal('保留原文件'),
  noDelete('不删除'),
  localFile('使用本地文件'),
  offline('不联网'),
  noUpload('不上传');

  const HelpLimit(this.label);
  final String label;
}

final _only = RegExp(
  '(?:只|仅仅?|光)(?:想|需要|要|打算|希望|用|把|拿|取|选|复用|沿用|导入|提取|复制|搬回?|带回?|保留|勾选|这一?张|图中|图里|原图|图片|的)*',
);
final _preserve = RegExp(
  '保留(?=原|已有|现有|当前|现在|画布)|保持|(?:不要|不想|不用|不需要|不去|别|不)(?:顺便|一起|再|去|同时)?(?:动|改|带|导入|覆盖|替换|碰|影响|更改|改变|设置|同步|应用)|不变',
);
final _wordField = RegExp('提示词|tags?|咒语|正负词|正面词|负面词|词条|词(?!库|典)');
final _parameters = RegExp('参数|设置|设定|种子|seed|采样器|分辨率|步数|cfg');
final _character = RegExp('角色|人物');
final _replaceScope = RegExp(
  '算了|这次|换成|改成|改为|改主意|重新来|全部导入|都要|完整复现|一起导入|也(?:想|要|带|导入)|也算上|也加上|不再|不用保留',
);
final _constraintContinuation = RegExp(
  r'^(?:那|再|还|然后|如果|要是|我|现在|就|能不能|可以|能否|也)*(?:只|仅|光|别|不要|不动|不改|保留|不想|不带|不导入|连同|带上|加上|包括|怎么勾选|选哪|点哪|下一步|接下来|这样|这么做)',
);

// A file already in hand narrows an import to the file picker. A format
// name by itself does not: it can just as easily describe a web response.
final _fileInHand = RegExp(
  '(?:本地|磁盘|手[里头]有|已有|拿到|收到|发(?:了|来|给|的)|给了|下载(?:到|好|了)|存(?:着|了)).{0,14}(?:json|文件|压缩包)|本地(?:的|有个|有|存的)?(?:原图|图片)',
);
final _remoteSource = RegExp('网址|链接|url|https?://|在线|远程|云端|上传');
final _noFile = RegExp(
  '(?:没有?|不是|不用|不要|不想用|不走)(?:一个|这个)?(?:本地|文件|json)|(?:没|还没)(?:有)?(?:拿到|收到|下载)',
);

Set<HelpLimit> _limitsFor(String input, [Set<HelpLimit> previous = const {}]) {
  final text = _compact(input);
  final current = <HelpLimit>{};
  for (final part in input.toLowerCase().split(RegExp(r'[,，。；;！!？?\n]'))) {
    final phrase = _compact(part);
    final only = _only.firstMatch(phrase);
    final keep = _preserve.firstMatch(phrase);
    final focus = only == null ? '' : phrase.substring(only.end);
    final rest = keep == null ? '' : phrase.substring(keep.end);
    final before = keep == null ? '' : phrase.substring(0, keep.start);
    if (only != null && (keep == null || only.start < keep.start)) {
      final what = focus.split(RegExp('别|不要|保留|不动|不带|不想|不改|不导入')).first;
      if (_wordField.matchAsPrefix(what) != null &&
          !RegExp('和|加上|以及|带上|还有|跟|连同|一起|外加').hasMatch(what)) {
        current.add(HelpLimit.wordsOnly);
      } else if (RegExp('^(?:生成|生图|绘图)?参数').hasMatch(what) &&
          !_wordField.hasMatch(what)) {
        current.add(HelpLimit.parametersOnly);
      }
    }
    if (keep != null) {
      bool protects(RegExp noun) =>
          noun.hasMatch(rest) ||
          RegExp('不动|不改|保持|别动|不要动|别改|别带|别碰|不覆盖|别覆盖|不导入|不变').hasMatch(phrase) &&
              noun.hasMatch(before);
      if (protects(_parameters) ||
          RegExp('(?:别|不要|不想|不)(?:动|改|碰)(?:其他|其它|别的)').hasMatch(phrase)) {
        current.add(HelpLimit.keepParameters);
      }
      if (protects(_character)) current.add(HelpLimit.keepCharacters);
      if (protects(_wordField) &&
          RegExp('原|已有|现有|覆盖|替换|不动|别动|不改').hasMatch(phrase)) {
        current.add(HelpLimit.keepWords);
      }
      if (protects(RegExp('原图|原文件|源文件')) &&
          RegExp('保留|覆盖|破坏|动原|改原|替换原|原图不').hasMatch(phrase)) {
        current.add(HelpLimit.keepOriginal);
      }
    }
    if (RegExp('(?:不想|不要|别|不|不用|无需)(?:再|先|去)?删').hasMatch(phrase)) {
      current.add(HelpLimit.noDelete);
    }
    if (RegExp('离线|断网|没网|(?:不想|不要|别|不|无需|不用)联网').hasMatch(phrase)) {
      current.add(HelpLimit.offline);
    }
    if (RegExp('(?:不想|不要|别|不|无需|不用)(?:把.{0,8})?上传').hasMatch(phrase)) {
      current.add(HelpLimit.noUpload);
    }
  }
  final source = text.replaceAll(
    RegExp('(?:没有?|不用|不要|不想|别|不)(?:走|用|填|输入|粘贴)?(?:网址|链接|url|在线|远程|云端|上传)'),
    '',
  );
  if (!_noFile.hasMatch(source) &&
      !_remoteSource.hasMatch(source) &&
      (_fileInHand.hasMatch(source) ||
          RegExp('(?:只|仅)(?:能|想)?(?:用|有|走)?本地').hasMatch(source))) {
    current.add(HelpLimit.localFile);
  }
  if (current.contains(HelpLimit.keepParameters) &&
      _wordField.hasMatch(text) &&
      !_character.hasMatch(text) &&
      !current.contains(HelpLimit.keepWords)) {
    current.add(HelpLimit.wordsOnly);
  }
  if (previous.isEmpty || _replaceScope.hasMatch(text)) return current;
  final replacePick =
      current.contains(HelpLimit.wordsOnly) ||
      current.contains(HelpLimit.parametersOnly);
  return {
    for (final old in previous)
      if (!replacePick ||
          !const {
            HelpLimit.wordsOnly,
            HelpLimit.parametersOnly,
            HelpLimit.keepWords,
            HelpLimit.keepParameters,
            HelpLimit.keepCharacters,
          }.contains(old))
        old,
    ...current,
  };
}

// A verified quotation may list mutually exclusive options. Screen both model
// wording and the local fallback. Keep complete sentences, never remove a
// negation from an instruction. The model can only cite the displayed subset.
final _mutatesParameters = RegExp(
  '完整复现|全部导入|全选|词\\s*\\+\\s*角色|(?:勾选|选择|应用|导入|修改|覆盖|带上|复用|替换|同步|调整|写入).{0,10}(?:参数|设置|分辨率|步数|种子|seed|采样器|cfg)',
  caseSensitive: false,
);
final _addsCharacters = RegExp(
  '完整复现|全部导入|全选|词\\s*\\+\\s*角色|(?:勾选|选择|加入|导入|带上|复用|替换|同步).{0,8}角色',
);
final _keeps = RegExp(
  '不(?:会|用|要|必|需要)?(?:再|去)?(?:删[除掉]?|导入|上传|修改|勾选|覆盖|替换|联网|更改|改变|影响)|无需(?:删除|上传|联网)|(?:取消勾选|取消选中|取消多余的)|保留原有',
);
bool _conflicts(String text, Set<HelpLimit> limits) {
  if (limits.isEmpty) return false;
  final s = text.replaceAll(_keeps, '');
  return limits.any(
    (l) => switch (l) {
      HelpLimit.wordsOnly =>
        _mutatesParameters.hasMatch(s) ||
            _addsCharacters.hasMatch(s) ||
            RegExp('只(?:取|要|选)参数|带角色|连同角色').hasMatch(s),
      HelpLimit.parametersOnly => RegExp(
        '仅提示词|完整复现|词\\s*\\+\\s*角色|全选|(?:勾选|导入|带上|复用).{0,6}提示词',
      ).hasMatch(s),
      HelpLimit.keepParameters => _mutatesParameters.hasMatch(s),
      HelpLimit.keepCharacters => _addsCharacters.hasMatch(s),
      HelpLimit.keepWords => RegExp(
        '完整复现|替换主体|清空提示词|覆盖(?:原有|已有)?提示词',
      ).hasMatch(s),
      HelpLimit.keepOriginal => RegExp(
        '覆盖(?:原|源)|替换原|删除原|写回原|直接修改原',
      ).hasMatch(s),
      HelpLimit.noDelete => RegExp('删[除掉去]?|移入回收站|清空').hasMatch(s),
      HelpLimit.localFile => RegExp('网址|链接|在线接入|从云端|客户端自行登录').hasMatch(s),
      HelpLimit.offline => RegExp(
        '(?:输入|粘贴|访问|打开).{0,10}(?:网址|链接)|上传|联网|从云端|客户端自行登录',
      ).hasMatch(s),
      HelpLimit.noUpload => s.contains('上传'),
    },
  );
}

bool _addresses(String text, Set<HelpLimit> limits) => limits.every(
  (l) => switch (l) {
    HelpLimit.wordsOnly => RegExp(
      '仅提示词|只(?:取|要|选|勾选|导入)(?:正负|正面|负面)?(?:提示)?词',
    ).hasMatch(text),
    HelpLimit.parametersOnly => RegExp(
      '只(?:取|要|选|勾选|导入)(?:生成)?参数',
    ).hasMatch(text),
    HelpLimit.keepParameters => RegExp(
      '仅提示词|取消勾选.{0,6}参数|保留.{0,6}(?:参数|设置)|不(?:改|动|导入|勾选|影响).{0,6}(?:参数|设置)',
    ).hasMatch(text),
    HelpLimit.keepCharacters => RegExp(
      '仅提示词|不(?:选|导入|勾选|带).{0,4}角色|取消勾选.{0,5}角色',
    ).hasMatch(text),
    HelpLimit.keepWords => RegExp('保留|追加|额外添加|不覆盖|只取参数').hasMatch(text),
    HelpLimit.keepOriginal => RegExp('另存|副本|原图不变|不覆盖原').hasMatch(text),
    HelpLimit.localFile => RegExp('本地|拖入|选择文件|打开文件').hasMatch(text),
    HelpLimit.offline => RegExp('离线|无需联网|不用联网|不联网').hasMatch(text),
    HelpLimit.noUpload => RegExp('无需上传|不用上传|不上传|在本机').hasMatch(text),
    HelpLimit.noDelete => true,
  },
);

String _focusText(String raw, Set<HelpLimit> limits) {
  if (limits.isEmpty) return raw;
  return raw
      .split(RegExp(r'(?<=[。！？\n])'))
      .where((part) => !_conflicts(part, limits))
      .join()
      .trim();
}

final _stepPrompt = RegExp(
  r'^(?:那|然后|下一步|再|接下来|具体|这个|它)*(?:然后|下一步|接下来|之后|怎么调|怎么做|怎么操作|点哪(?:里|儿|个)?|怎么勾选|怎么选|选哪个|怎么继续|要点什么|还要做什么)(?:吗|喵|呢|呀|啊)*$',
);

bool _continuesStep(String text, ManualTopic topic) {
  if (text.length > 45) return false;
  if (_stepPrompt.hasMatch(text)) return true;
  if (!_constraintContinuation.hasMatch(text)) return false;
  final cue = _indexText(text);
  if (topic.followUps.any(
    (s) => s.length >= 3 && cue.contains(_indexText(s)),
  )) {
    return true;
  }
  final body = _indexText(topic.body);
  return _limitsFor(text).any(
    (l) => switch (l) {
      HelpLimit.wordsOnly || HelpLimit.keepWords => body.contains('提示词'),
      HelpLimit.parametersOnly ||
      HelpLimit.keepParameters => body.contains('参数'),
      HelpLimit.keepCharacters => body.contains('角色'),
      HelpLimit.localFile => body.contains('本地'),
      HelpLimit.keepOriginal => body.contains('原图'),
      HelpLimit.noDelete => body.contains('删除'),
      HelpLimit.offline || HelpLimit.noUpload => body.contains('本机'),
    },
  );
}

HelpAnswer _boundedReply(HelpAnswer result, Set<HelpLimit> limits) {
  if (result.help.articles.isEmpty || limits.isEmpty) return result;
  final text = _focusText(result.text, limits);
  final missing = !_addresses(text, limits);
  final help = result.help._copy(
    limits: limits,
    partial: missing || result.help.partial,
  );
  if (text.isEmpty || missing && _conflicts(result.text, limits)) {
    return _answer(
      '找到了相关章节，但没查到同时满足「${limits.map((l) => l.label).join("、")}」的具体步骤。',
      help,
    );
  }
  if (missing && !result.help.partial) {
    return _answer(
      '手册里没查到能否满足「${limits.map((l) => l.label).join("、")}」。能确认的部分如下。\n$text',
      help,
    );
  }
  return _answer(text, help);
}

// A unique partial match on a public control is evidence about that control
// only. Never equate the broader request with the narrower documented action.
typedef _ControlHint = ({ManualTopic topic, String term, String label});
_ControlHint? _nearbyControl(String input, List<ManualTopic> topics) {
  final key = _searchKey(_lookupTerms(input)).replaceAll(
    RegExp(
      '想知道|有没有|支不支持|支持|有办法|是否|允许|能否|可不可以|能|可以|应用|软件|客户端|界面|自定义|调整|更换|修改|改变|切换|换个|换一下|换|改|其他|别的|样式|类型|一种|一下|吗|呢|啊|呀',
    ),
    '',
  );
  if (key.length < 2 ||
      key.length > 10 ||
      const {
        '图片',
        '设置',
        '工具',
        '提示词',
        '模型',
        '画布',
        '图像',
        '功能',
        '标签',
        '文件',
        '生成',
        '选项',
        '布局',
        '模式',
        '参数',
        '内容',
      }.contains(key)) {
    return null;
  }
  final hits = <_ControlHint>[];
  for (final topic in topics) {
    for (final control in topic.screen?.controls ?? const <String>[]) {
      final label = _indexText(control);
      if (label == key) return null;
      if (label.contains(key) && topic.body.contains(control.toLowerCase())) {
        hits.add((topic: topic, term: key, label: control));
      }
    }
  }
  return hits.singleOrNull;
}

HelpAnswer _partialHelp(HelpAnswer answer, {_ControlHint? hint}) {
  if (answer.help.articles.isEmpty) return answer;
  final intro = hint == null
      ? '手册里只核实了下面这部分，其余内容没查到。'
      : '关于「${hint.term}」，手册里没查到这项操作，只查到「${hint.topic.screen!.name}」里的「${hint.label}」。';
  return _answer(
    '$intro\n${answer.text}',
    answer.help._copy(partial: true, topicControl: hint?.label),
  );
}

bool _relevantPartial(String input, _HelpSource source) {
  final topic = source.topic;
  final query = _indexText(_searchKey(_lookupTerms(input)));
  final facts = _indexText(
    [topic.title, topic.label, topic.displayName, source.quote].join(' '),
  );
  final meaningful = _pairs(query).where(
    (pair) => !const {
      '图片',
      '提示',
      '示词',
      '设置',
      '功能',
      '页面',
      '操作',
      '支持',
      '可以',
      '导入',
      '导出',
      '使用',
      '切换',
      '修改',
    }.contains(pair),
  );
  return meaningful.where(facts.contains).length >= 2;
}
