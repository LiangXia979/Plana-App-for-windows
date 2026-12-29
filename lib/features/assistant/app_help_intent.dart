part of 'app_help.dart';

// Store only the public choice IDs. A reply must be a short choice, never
// arbitrary text to append to an earlier question or use as a setting command.
class _HelpClarification {
  _HelpClarification(this.question, this.options);
  final String question;
  final Map<String, RegExp> options;
  List<String> get hints => [for (final id in options.keys) 'q:$id'];
  HelpAnswer ask() => _answer(question, AppHelp(pending: hints));

  String? resolve(List<String> pending, String text) {
    if (pending.length != options.length || !hints.every(pending.contains)) {
      return null;
    }
    final reply = _withoutCourtesy(
      text,
    ).replaceFirst(RegExp('^(?:我选|选择|选|用(?!作)|就是|是|我只想|只想|想|要)'), '');
    final index = _choiceIndex(reply);
    if (index != null && index >= 0 && index < options.length) {
      return options.keys.elementAt(index);
    }
    return options.entries
        .where((e) => e.value.hasMatch(reply))
        .firstOrNull
        ?.key;
  }
}

final _layoutChoices =
    _HelpClarification('你要改的是一颗提示词芯片，还是文本框中的文字？可以回复「芯片」或「文本」。', {
      'prompt-blocks#edit-chip': RegExp(r'^(芯片|标签|tag)(布局|模式|视图)?$'),
      'prompt-blocks#edit-text': RegExp(r'^(文本|文字|文档)(布局|模式|框|文档)?$'),
    });
final _importChoices =
    _HelpClarification('你想用图片做什么？可以回复「复用提示词和参数」「用作参考」或「查看元数据」。', {
      'canvas-params#reuse-image': RegExp(
        r'^(?:复用|沿用|导入|提取|还原|完整复现)?(?:提示词|参数|提示词和参数|生成参数|完整复现|复用)$',
      ),
      'canvas-params#use-image': RegExp(
        r'^(?:用作|作为|当作|当)?(?:参考图?|底图|图生图|精确参考|风格参考)$',
      ),
      'image-metadata#read-meta': RegExp(r'^(?:查看|看看|读取|查看图片|看)?(?:元数据|生成信息)$'),
    });

// Ephemeral local hints only. No prompt, canvas, image, account, focus text
// or conversation is inspected. The model directory never receives this set.
Set<String> _helpSurfaces(Ref ref, AssistantSettings prefs) {
  if (!prefs.helpRead || !prefs.helpManual) return const {};
  final tab = ref.read(shellIndexProvider.notifier).workspaceTab;
  if (tab == null) return const {};
  if (tab == kTabCreate) {
    final chips = ref.exists(editorSettingsProvider)
        ? ref.read(editorSettingsProvider).value?.chipMode
        : null;
    return {
      'create',
      if (chips == true) 'chips',
      if (chips == false)
        ref.read(themeSettingsProvider).textCategories ? 'groupedText' : 'text',
    };
  }
  if (tab == kTabTools) {
    return {
      'tools',
      switch (ref.read(uiPrefsProvider).toolsTab) {
        0 => 'weights',
        1 => 'metadata',
        2 => 'compare',
        _ => 'tools',
      },
    };
  }
  return {shellTabName(tab)};
}

// Resolve direction before ranking shared nouns. "设置" can be part of the
// content being imported. It is not always a question about preferences.
class _HelpIntent {
  _HelpIntent(this.text, [this.surfaces = const {}]);
  final String text;
  final Set<String> surfaces;
  late final _Need need = _needFor(text);

  late final bool here = RegExp(
    '这里|这个页面|这个工具|当前页面|这个界面|当前工具|这边|这儿|这个面板',
  ).hasMatch(text);
  late final bool image = RegExp(
    '图片|图像|原图|本地图|照片|生成图|张图|图里|图中|从图|图库|相册|作品|元数据|隐写',
  ).hasMatch(text);
  late final bool comparison = RegExp(
    '对比|比对|比较|差异|异同|并排|差别|对着看|对照|找不同',
  ).hasMatch(text);
  late final bool word = RegExp(
    '提示词|这里的词|里的词|一个词|这个词|词条|单词|tag|标签|芯片',
  ).hasMatch(text);
  late final bool chip = RegExp('芯片|标签布局|标签视图|标签模式').hasMatch(text);
  late final bool editor =
      chip ||
      RegExp(
        '提示词编辑器|文本布局|文本模式|文本分类|文本文档|芯片分类|分类标题|空分类|空类别|空分组|补全候选',
      ).hasMatch(text);
  late final bool typo = RegExp('打错|输错|写错|拼错|敲错|改错|错别字').hasMatch(text);
  late final bool wordEdit =
      word &&
      !image &&
      !layoutSwitch &&
      !RegExp(
        '标题|分类名|类别名|分组|画布的?标签|预设|补全|灵感|标注|颜色|翻译|图层|块内|命名块|批量|字体|大小|间距|排序|位置',
      ).hasMatch(text) &&
      (typo || !RegExp('分类|权重|分区|角色|布局设置').hasMatch(text)) &&
      (typo || RegExp('修改|编辑一个|改词|怎么改|如何改|更改|改一下').hasMatch(text));
  late final bool layoutSwitch =
      chip &&
      RegExp('布局|视图|模式').hasMatch(text) &&
      !RegExp(
        '提示词|词条|里面|布局下|分类|名称|标题|权重|打错|写错|编辑一个|的词|里的词|tag',
      ).hasMatch(text) &&
      RegExp('切换|修改|更改|怎么改|怎么换|如何改|切到|改回').hasMatch(text);
  late final bool fileFields =
      image &&
      RegExp('提示词|元数据|生成参数|原图参数|图像参数|图片参数|生成信息|图里的参数|隐写|种子').hasMatch(text) &&
      !RegExp(
        '导出时|保存时|保存下来|设置|模板|批量|自动成块|图生图|参考图|多张|一批|图库分组|导出图片|(?<!已)(?<!已经)保存的图片',
      ).hasMatch(text);
  late final bool inspect =
      fileFields &&
      !reuse &&
      !comparison &&
      RegExp('查看|怎么看|如何看|提取|看看|读取|检查|读出|解析|在哪看|查出|看不到|读不到').hasMatch(text);
  late final bool editFile =
      fileFields &&
      !reuse &&
      !comparison &&
      !editor &&
      RegExp('修改|编辑|更换|改写|更改|写入|重写|怎么改|如何改').hasMatch(text);
  late final bool importImage = RegExp(
    r'^(?:(?:怎么|怎样|如何|从哪|在哪里|在哪)(?:能|可以|才能)?)?(?:导入(?:一张)?(?:图片|原图|图像)|(?:图片|原图|图像)(?:怎么|如何|在哪)?导入)(?:到plana|入口|在哪|在哪里|怎么用|按钮)?$',
  ).hasMatch(_withoutCourtesy(text));
  late final bool reuse =
      image &&
      !comparison &&
      !RegExp(
        '自动成块|设置项|偏好设置|开关|默认|导出时|保存时|写入元数据|改写元数据|修改元数据|编辑元数据|仅查看|只想看|只读',
      ).hasMatch(text) &&
      (RegExp(
                '复用|沿用|套用|复刻|重用|用回|带回|搬回|回填|导回|完整复现|继续创作|接着画|继续画',
              ).hasMatch(text) &&
              RegExp(
                '提示词|tag|设定|设置|参数|种子|配方|元数据|生成信息|画布|创作|复现|复刻',
              ).hasMatch(text) ||
          RegExp('导入|读入|填入|载入|放进|放到|导到').hasMatch(text) &&
              RegExp('提示词|画布|创作页|生成页|正面词|负面词|生成参数|生图参数|完整复现').hasMatch(text) &&
              !RegExp('查看|检查|读取|看看|解析|查看器|参考图|图生图|灵感库|法典').hasMatch(text));

  late final bool gallery =
      RegExp('图库|相册|图库作品').hasMatch(text) ||
      (surfaces.contains('gallery') &&
          !RegExp('本地|桌面|外部|文件|创作页|生成旁|选图').hasMatch(text));
  late final bool convert =
      text.contains('sd') &&
      (text.contains('nai') || text.contains('novelai')) &&
      RegExp('转换|互转|转成|转为|转到|sd转|nai转|语法转换').hasMatch(text);

  // Prefer a destination only when both the task and its object are clear.
  // The key must still resolve in the public registry and current manual.
  late final String? preferred = () {
    if (reuse &&
        !RegExp('替换主体|额外添加|不覆盖|保留原有|保留现有|只导入负面|导入图[ab]').hasMatch(text)) {
      return gallery ? HelpFeature.refill.id : 'canvas-params#reuse-image';
    }
    if (editFile) return HelpFeature.edit.id;
    if (inspect) return HelpFeature.inspect.id;
    if (convert) return HelpFeature.weights.id;
    if (wordEdit) {
      if (chip) return 'prompt-blocks#edit-chip';
      if (editor) return 'prompt-blocks#edit-text';
      if (RegExp('标签|tag').hasMatch(text)) return 'prompt-blocks#edit-chip';
      if (surfaces.contains('chips')) return 'prompt-blocks#edit-chip';
      if (surfaces.contains('text') || surfaces.contains('groupedText')) {
        return 'prompt-blocks#edit-text';
      }
    }
    return null;
  }();

  // A real ID is not sufficient evidence for a different task. These checks
  // are also applied to model selections and previously saved conversation IDs.
  late final String _indexed = _indexText(text);
  bool accepts(ManualTopic t) {
    if (t.excludes.any((s) => _indexed.contains(_indexText(s)))) return false;
    if ((reuse || editor || wordEdit) &&
        (t.page == 'image-metadata' || t.page == 'image-compare')) {
      return false;
    }
    if (comparison && image && t.page == 'image-metadata') return false;
    if (layoutSwitch && t.operationId != null && t.purposes.isEmpty) {
      return false;
    }
    if (chip && t.anchor == 'text-categories') return false;
    if (!chip &&
        t.anchor == 'chip-categories' &&
        RegExp('文本分类|文本布局|文本模式|文本文档').hasMatch(text)) {
      return false;
    }
    if (t.id == 'canvas-params#reuse-image' &&
        (comparison || inspect || editFile)) {
      return false;
    }
    if (wordEdit && preferred != null && t.id != preferred) return false;
    return true;
  }

  // Relevance is checked independently of whether the proposed key exists.
  bool verifies(ManualTopic topic) {
    if (!accepts(topic)) return false;
    if (preferred != null && topic.id != preferred) return false;
    if (editor && topic.section == '工具箱') return false;
    return true;
  }
}

// Keep an instruction to change the artwork on the normal agent path even
// when it ends with "可以吗". Naming a control is not a request to draw.
bool _creativeTask(String text) =>
    !RegExp(
      '教程|手册|工具|按钮|操作步骤|怎么用|在哪里|教我|帮我查|开关|偏好设置|补全位置|面板位置|打开方式',
    ).hasMatch(text) &&
    (RegExp('(?:帮我|给我|替我|能否帮|能帮我|请你).{0,22}(?:修改|导入|改成|沿用|复用|改下|改为|改一下|改写|编辑|调整|转换)')
                .hasMatch(text) &&
            RegExp('提示词|tag|这张图|画布|改图|原图|词条').hasMatch(text) ||
        RegExp('更好看|好看一点|好看些|优化一下|更自然|更漂亮').hasMatch(text));

String _drawingText(String raw, bool uiQuestion) {
  if (!uiQuestion) return raw;
  return raw
      .replaceAll(RegExp('生成的?图(?:片|像)?(?=的|里|中|上|怎么看|怎么设置|导入|复用)'), '图片')
      .replaceAll(RegExp('改(?=画布上?的?(?:提示词|标签|名)|图库的?(?:标签|分组|名|封面))'), '更换')
      .replaceAll(
        RegExp('改图(?:片|像)?(?:的|里|中的|里的)?(?=元数据|原数据|元信息|生成参数|提示词|参数|种子)'),
        '改',
      );
}

// Require a question or a clear help request for instructional operations.
// "把提示词改成…" and "帮我复用这张图…" still belong to the drawing agent.
bool _asksForInstructions(String text) =>
    RegExp(
      '怎么|怎样|如何|在哪|哪里|哪儿|哪个|什么|找不到|没看到|有没有|能不能|可以吗|吗|方法|操作步骤|快捷键|教程|求助|查一下|请问|[?？]',
    ).hasMatch(text) ||
    _manual.hasMatch(text) ||
    _asksForTool(text);

// Only a fragment whose subject was omitted, or is supported by the last
// article, may borrow a verb such as "修改". An explicit new noun wins.
bool _fitsFollowUp(String query, String cue, ManualTopic topic) {
  final remainder = _indexText(_withoutCourtesy(query))
      .replaceAll(_indexText(cue), '')
      .replaceAll(
        RegExp(
          '这个功能|这个工具|这个页面|这个界面|这个面板|当前页面|刚才|上面|这里|这儿|这边|这个|那个|当前|工具|功能|如何|怎么|怎样|想要|可以|是否|能否|能不能|还想|支持|能|吗|什么|哪些|我|它|也|只能|只|要|再|下|了|还|呢|想|看|用|和|有|的|一下',
        ),
        '',
      );
  if (remainder.isEmpty) return true;
  if (remainder.length < 2 || remainder.length > 14) return false;
  final evidence = _indexText(
    [
      topic.label,
      topic.name,
      ...topic.aliases,
      ...topic.objects,
      ...topic.followUps,
      topic.body,
    ].join(' '),
  );
  return evidence.contains(remainder);
}
