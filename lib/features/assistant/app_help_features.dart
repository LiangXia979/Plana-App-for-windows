part of 'app_help.dart';

/// Native entry points and IDs from older saved messages. Searchable features
/// come from the manual, including sections with no special native action.
enum HelpFeature {
  inspect('image-metadata', 'read-meta', ToolboxTarget.single),
  edit('image-metadata', 'edit-fields', ToolboxTarget.single),
  clean('image-metadata', 'strip-meta', ToolboxTarget.single),
  batch('image-metadata', 'batch-metadata', ToolboxTarget.batch),
  template('image-metadata', 'export-templates', ToolboxTarget.templates),
  weights('weight-converter', 'convert-formats', ToolboxTarget.weights),
  compare('image-compare', 'pick-pair', ToolboxTarget.compare),
  differences('image-compare', 'read-diff', ToolboxTarget.compare),
  preview('prompt-workbench', 'studio-preview'),
  markup('assistant-entry', 'image-markup'),
  drag('assistant-entry', 'image-drag'),
  saveBlock('inspo-blocks', 'save-block'),
  output('gallery-trash', 'output-folder'),
  recover('gallery-trash', 'trash-recovery'),
  refill('gallery-detail', 'refill-canvas'),
  zip('gallery-export', 'export-zip'),
  update('troubleshooting', 'windows-update');

  const HelpFeature(this.page, this.anchor, [this.target]);
  final String page, anchor;
  final ToolboxTarget? target;

  String get id => '$page#$anchor';
  static HelpFeature? of(ManualTopic topic) =>
      values.where((f) => f.id == topic.id).firstOrNull;
}

bool _metadataSubject(String text) => RegExp(
  '元数据|隐写|图片(?:的)?(?:生成信息|生成参数|参数)|图像(?:信息|参数)|图里(?:的)?(?:参数|生成信息)',
).hasMatch(text);

// A constraint on the assistant is not a request to find an app tool.
// Strip it only for intent detection, preserving the original question.
final _toolRestriction = RegExp(
  r'(?:不要|不用|不需要|无需|不必|别|禁止|不许|不准|不)'
  r'(?:再)?(?:[\u4e00-\u9fff]{1,12}(?:或|和|也别))?'
  r'(?:调用|使用|用|借助|启用|通过|运行)?(?:任何|其它|其他|外部|额外|搜索|联网|的)*工具(?!栏|箱)',
);

bool _asksForTool(String text) =>
    RegExp(
      '工具(?!栏)|处理器|转换器|比对器|编辑器在哪|有.{0,10}处理功能',
    ).hasMatch(text.replaceAll(_toolRestriction, '')) &&
    !RegExp('工具箱(?:入口|开关|设置)|显示工具箱|隐藏工具箱|关闭工具箱').hasMatch(text);

// Resolve the whole opaque ID against the published catalog, including on
// restored turns. Never turn model output into a URL, command or preference.
ManualTopic? _resolveTopic(List<ManualTopic> topics, String? id) {
  if (id == null) return null;
  final item = topics.where((t) => t.id == id).firstOrNull;
  if (item == null || item.anchor.isNotEmpty) return item;
  return topics.where((t) => t.page == id && t.primary).firstOrNull ?? item;
}

String _indexText(String text) => _compact(text).replaceAll('的', '');

class _FeatureTerms {
  _FeatureTerms(this.topic)
    : names = {
        if (topic.operationId == null) topic.label,
        topic.name,
        ...topic.aliases,
      }.where((s) => s.isNotEmpty).map(_indexText).toSet(),
      verbs = topic.actions.map(_indexText).toList(),
      subjects = topic.objects.map(_indexText).toList(),
      context = topic.context.map(_indexText).toList(),
      detail = _indexText(
        '${topic.capabilities} ${topic.anchor.isEmpty ? topic.summary : ''}',
      );
  final ManualTopic topic;
  final Set<String> names;
  final List<String> verbs, subjects, context;
  final String detail;
}

final _index = Expando<List<_FeatureTerms>>();
typedef _Hit = ({ManualTopic topic, int score, bool action, bool object});

class _FeatureMatches {
  const _FeatureMatches(this.ranked);
  final List<_Hit> ranked;
  ManualTopic? get confident {
    if (ranked.isEmpty || ranked.first.score < 150) return null;
    final best = ranked.first;
    if (ranked.length > 1 &&
        best.score - ranked[1].score < 3 &&
        (ranked[1].topic.page != best.topic.page ||
            ranked[1].topic.operationId != null &&
                best.topic.operationId != null)) {
      return null;
    }
    return best.topic;
  }

  // Retain public candidate IDs only. A later fragment can supply a missing
  // object or action. A new full request always outranks this hint.
  List<String> get hints => [
    for (final h in ranked.where((h) => h.action != h.object).take(6))
      '${h.action ? 'a' : 'o'}:${h.topic.id}',
  ];
}

// Expand conversational verbs for discovery only. A synonym can put an
// article in the read-only shortlist, never select an action or setting.
Set<String> _spokenActions(String text) => {
  if (RegExp('接入|接到|接上').hasMatch(text)) '添加',
  if (RegExp('(?:装|丢|扔|塞|加|搬|放|弄|导)(?:到|进|回|进去|过来)').hasMatch(text)) '导入',
  if (RegExp('(?:抹|清|擦|去|删)(?:干净|掉|除|去)|不想.{0,8}(?:看到|读到|扒到)').hasMatch(text))
    '清除',
  if (RegExp(
    '(?:改|变|差)(?:了)?(?:啥|什么|哪些|哪儿|在哪)|(?:哪|什么).{0,3}不一样|对着看',
  ).hasMatch(text))
    '对比',
  if (RegExp('打错|敲错|写错|重新打|重打|换个词').hasMatch(text)) '修改',
};

// Exact names and complementary action/object evidence are decisive.
// Shared character pairs, body text and single terms are recall signals only.
_FeatureMatches _rankFeatures(
  String query,
  List<ManualTopic> topics, {
  List<String> hints = const [],
  _HelpIntent? intent,
}) {
  final text = _indexText(
    _lookupTerms(query),
  ).replaceAll(RegExp('(?<=两张|两幅|两个)不同(?=图|照片|原图|作品)'), '');
  final key = _searchKey(text);
  if (text.length < 2 || topics.isEmpty) return const _FeatureMatches([]);
  final task = intent ?? _HelpIntent(text);
  final parts = _pairs(key);
  final spoken = _spokenActions(text);
  final index = _index[topics] ??= topics.map(_FeatureTerms.new).toList();
  final ranked = <_Hit>[];
  for (final entry in index) {
    final t = entry.topic;
    if (!task.accepts(t)) continue;
    if (t.id == 'canvas-params#reuse-image' && task.preferred != t.id) continue;
    final objects = entry.subjects.where(text.contains).toList();
    final object = objects.isNotEmpty;
    // A compound action can surround its object, e.g. 修改 + 画布 + 名字.
    final action =
        entry.verbs.any(text.contains) ||
        t.operationId != null &&
            objects.any((s) {
              final surrounding = text.replaceFirst(s, '');
              return entry.verbs.any(
                (v) => v.length >= 2 && surrounding.contains(v),
              );
            });
    // Broad terms (weight, position, differences) need evidence of the
    // feature's domain. This keeps creative instructions on the drawing path.
    final local = t.surfaces.any(task.surfaces.contains);
    final explicitScope = entry.context.any(text.contains);
    final inScope = entry.context.isEmpty || explicitScope || local;
    var score = 0;
    void boost(int s) {
      if (s > score) score = s;
    }

    if (t.purposes.isNotEmpty &&
        object &&
        _asksAboutSubject(task.text, t) &&
        (t.purposes.contains(task.need.name) ||
            task.need == _Need.other && t.purposes.contains('overview'))) {
      boost(260);
    } else if (task.preferred == t.id) {
      boost(280);
    } else if (local &&
        task.here &&
        t.followUps.any(
          (cue) =>
              text.contains(_indexText(cue)) && _fitsFollowUp(text, cue, t),
        )) {
      boost(210 + t.priority);
    } else if (action && object && inScope) {
      // Prefer a documented operation over its general section, with
      // explicit wording outranking any inference from the local window.
      final scopeBonus = explicitScope ? 6 : (local ? 3 : 0);
      final operationBonus = t.operationId == null ? 0 : 10 + scopeBonus;
      boost(230 + t.priority + operationBonus);
    } else if (action || object) {
      boost(object ? 72 : 56);
      if (object && inScope && entry.verbs.any(spoken.contains)) {
        boost(120 + t.priority);
      }
      if (inScope &&
          action != object &&
          hints.contains('${action ? 'o' : 'a'}:${t.id}') &&
          (object ||
              entry.verbs.any(
                (v) => text.contains(v) && _fitsFollowUp(text, v, t),
              ))) {
        boost(185 + t.priority);
      }
    }
    for (final name in entry.names) {
      if (name.length < 2) continue;
      if (text == name || key == name) {
        boost(t.operationId != null ? 252 : 200 + (t.primary ? 1 : 0));
      } else if (name.length >= 3 && text.contains(name)) {
        // A bare topic embedded in an unknown operation is not evidence
        // for that operation. Leave those questions for disambiguation.
        final bare = entry.subjects.any((s) => name.endsWith(s)) && !action;
        boost(!inScope || bare || t.name.isEmpty ? 109 : 150 + name.length);
      } else if (key.length >= 2 && name.contains(key)) {
        boost(97 + key.length);
      } else if (parts.isNotEmpty) {
        final overlap = parts.where(name.contains).length;
        if (overlap >= 2) boost(90 * overlap ~/ parts.length);
      }
    }
    if (key.length >= 3) {
      if (entry.detail.contains(key)) boost(65);
      if (t.body.contains(key)) boost(49);
      if (parts.length >= 3 && score < 49) {
        final common = parts
            .where((s) => entry.detail.contains(s) || t.body.contains(s))
            .length;
        if (common >= 3) boost(48 * common ~/ parts.length);
      }
    }
    if (score >= 35) {
      ranked.add((topic: t, score: score, action: action, object: object));
    }
  }
  ranked.sort((a, b) {
    final diff = b.score.compareTo(a.score);
    return diff != 0 ? diff : a.topic.id.compareTo(b.topic.id);
  });
  return _FeatureMatches(ranked);
}

List<ManualTopic> _findTopics(String query, List<ManualTopic> topics) =>
    _rankFeatures(query, topics).ranked.take(4).map((h) => h.topic).toList();

// Each public page is addressable even without annotations. Send only
// enriched and locally relevant headings to keep the fallback request small.
String _featureDirectory(
  List<ManualTopic> topics,
  String query,
  List<String> focus,
) {
  final near = _rankFeatures(
    query,
    topics,
  ).ranked.take(6).map((h) => h.topic.id).toSet();
  final directory = [
    for (final t in topics)
      if (t.anchor.isEmpty ||
          t.name.isNotEmpty ||
          near.contains(t.id) ||
          focus.contains(t.id))
        '${t.id} ${t.displayName}${t.capabilities.isEmpty ? '' : ' · ${t.capabilities}'}',
  ];
  return '公开功能地图（ID 名称和用途）\n${directory.join("\n")}';
}

bool _shortFollowUp(String text) => RegExp(
  r'^(?:那|那要|请问)?(?:它|这个|这项|该工具|这个工具|这个功能|它的|那个|这里)?(?:怎么用|怎么操作|在哪里|在哪儿|在哪|如何使用|怎么打开|打开|打开看看|用法|入口在哪|怎么进去|具体步骤|怎么做|怎么弄|然后呢|能做什么|怎么进去用)$',
).hasMatch(_withoutCourtesy(text));

bool _continuesFeature(String text) =>
    text.length <= 48 &&
    (RegExp(
          '^(那|它|这个|那个|这项|上面|刚才|我说|我是说|意思是|我指|也就|比如|具体|是想|想要|我想|能不能|可以|支持|能否|还有|如何|怎么|用来|要|是)',
        ).hasMatch(text) ||
        RegExp(r'(呢|吗|呢喵|吗喵)$').hasMatch(text));

bool _toolboxOverview(String text) =>
    !RegExp('对比|比较|差异|不同|修改|清除|转换|处理|裁剪|去除|压缩|比对').hasMatch(text) &&
    RegExp(
      '工具箱.{0,6}(哪些|有什么|都有啥|有啥|做什么|能干嘛|能干什么|有什么用|怎么用|功能介绍)|有哪些工具|有什么工具',
    ).hasMatch(text) &&
    !_metadataSubject(text);

Future<HelpAnswer> _toolboxReply(Ref ref, AssistantSettings prefs) async {
  if (!prefs.helpManual) return _answer('查阅使用手册的权限已关闭。可在「$_permissions」中开启。');
  final chapters = await manualTopics();
  final articles = [
    for (final t in chapters)
      if (t.anchor.isEmpty && t.section == '工具箱') (id: t.page, title: t.title),
  ];
  if (!ref.mounted ||
      ref.read(assistantSettingsProvider).value?.helpManual != true) {
    return _answer('查阅权限已变化，请重新查询。');
  }
  if (articles.isEmpty) return _answer('当前手册里没查到完整的工具目录。');
  return _answer(
    '「工具箱」里有${articles.map((a) => '「${a.title}」').join('、')}。顶栏没显示工具箱时，可以从「我的」进入。',
    AppHelp(articles: articles),
  );
}

Future<HelpAnswer> _topicReply(
  Ref ref,
  ManualTopic topic,
  AssistantSettings prefs, {
  bool matched = false,
  String? focus,
  void Function()? onMiss,
}) => _manualReply(
  ref,
  focus ?? topic.label,
  prefs,
  topic: topic,
  matched: matched,
  onMiss: onMiss,
);

Future<HelpAnswer?> _featureConversation(
  Ref ref,
  AppHelp previous,
  String text,
  AssistantSettings prefs,
) async {
  final id = previous.featureId;
  if (id == null || text.length > 42) return null;
  if (!prefs.helpManual) {
    if (_shortFollowUp(text)) {
      return _answer('查阅使用手册的权限已关闭。可在「$_permissions」中开启。');
    }
    return null;
  }
  final topics = await manualTopics();
  if (!ref.mounted) return null;
  final last = _resolveTopic(topics, id);
  if (last == null) return null;
  final q = _withoutCourtesy(text);
  if (last.purposes.isNotEmpty && _asksAboutSubject(q, last)) {
    final need = _needFor(q);
    final related = topics
        .where(
          (t) =>
              t.page == last.page &&
              t.anchor == last.anchor &&
              t.purposes.contains(need.name) &&
              t.objects.any(last.objects.contains),
        )
        .singleOrNull;
    if (related != null) return _topicReply(ref, related, prefs);
  }
  if (_continuesStep(text, last) && _HelpIntent(text).verifies(last)) {
    return _topicReply(ref, last, prefs);
  }
  if (_shortFollowUp(text) && _needFor(text) != _Need.overview) {
    return _topicReply(ref, last, prefs);
  }
  final task = _HelpIntent(text);
  if (!task.accepts(last)) return null;
  if (RegExp('设置|开关|登录|界面|账户|模型|主题|生成一|导出时|保存时|保存的图片').hasMatch(q)) return null;
  if (!_continuesFeature(text) && q.length > 12) return null;
  if (RegExp('覆盖原图|改变原图|影响原图|原图会|替换原图').hasMatch(q) &&
      last.body.contains('原图')) {
    return _topicReply(ref, last, prefs, focus: q);
  }
  final fragment = _indexText(q);
  // Literal fragments only work inside the article. To cross articles,
  // require both a declared predecessor and an explicit follow-up cue.
  final key = _searchKey(fragment);
  final here = topics.where(
    (t) =>
        (t.page == last.page || t.follows.contains(last.id)) &&
        t.anchor.isNotEmpty &&
        task.accepts(t),
  );
  ManualTopic? choice;
  var best = 0;
  for (final t in here) {
    var strength =
        t.page == last.page && key.length >= 3 && t.body.contains(key)
        ? t.operationId == null
              ? 30
              : 35
        : 0;
    for (final s in t.followUps) {
      final cue = _indexText(s);
      if (!fragment.contains(cue) || !_fitsFollowUp(q, cue, t)) continue;
      final weight =
          cue.length * 10 +
          (t.id == last.id ? 2 : 0) +
          (t.operationId == null ? 0 : 1);
      if (weight > strength) strength = weight;
    }
    if (strength > best) {
      best = strength;
      choice = t;
    }
  }
  if (choice != null) {
    return _topicReply(ref, choice, prefs, focus: q.isEmpty ? null : q);
  }
  return null;
}

String _topicAnswer(ManualTopic topic, ManualHit hit, String query) {
  final feature = HelpFeature.of(topic);
  final target = feature?.target;
  final path = target?.location ?? '';
  final intro = switch (feature) {
    HelpFeature.edit => '可以在「$path」改已有图片的参数。拖入原图，或点「从历史选择」。',
    HelpFeature.clean => '打开「$path」，选中要清理的原图。',
    HelpFeature.differences =>
      '${query == topic.label || query.startsWith("有没有") ? "有的，" : ""}打开「$path」。${topic.capabilities}',
    HelpFeature.preview => '打开大屏编辑器。',
    _ => path.isEmpty || hit.quote.contains(path) ? '' : '打开「$path」。',
  };
  return [if (intro.isNotEmpty) intro, hit.quote].join('\n');
}
