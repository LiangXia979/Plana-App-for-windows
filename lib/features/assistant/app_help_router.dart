part of 'app_help.dart';

// Classify a turn before consulting history. Only the existing creative/chat
// agent may handle artwork. No model result is an authorization to write.
enum _Destination { create, chat, guide, navigate, preference, change, clarify }

enum _Need { overview, location, usage, trouble, other }

final _unnamedPurpose = RegExp(
  r'^(?:它|这个|这个工具|这个功能|这个选项|这个页面|刚才那个)?(?:是干嘛的|有什么用|有啥用|有什么作用|能做什么|干什么的|用途是什么|是做什么的)$',
);

// Match the *whole* question. A mention of a screenshot, prompt or image
// inside a creative request must not trigger OCR or skip drawing libraries.
final _pictureSubject = RegExp(
  r'^(?:帮猫猫)?(?:看看|看下)?(?:如图|这张|这个|这)?(?:截图|图片|图)?(?:中|上|里面|里)?的?'
  r'(?:plana的?)?(?:这|它|这个|这东西|这个东西|这里|这块)?(?:工具|功能|界面|页面|面板|窗口|软件|按钮|选项|开关|菜单)?'
  r'(?:(?:是个?|是用来)?(?:什么功能|什么工具|什么页面|什么界面|干什么用?的|做什么用?的|干嘛用?的)'
  r'|是什么|是啥|有何用|有什么用|有啥用|有什么作用|有啥作用|能做什么'
  r'|(?:怎么|如何|怎样)(?:用|使用|操作|打开|设置|导入|导出)|在哪里?打开'
  r'|(?:为什么|为啥|怎么)(?:是灰色的?|变灰了?|没反应|用不了|不可用|点不了))$',
);

bool isAttachmentExplanation(String input) {
  if (input.length > 80) return false;
  final text = _withoutCourtesy(_compact(input));
  if (_unnamedPurpose.hasMatch(text) || _pictureSubject.hasMatch(text)) {
    return true;
  }
  // Accept a named control in a screenshot, not a request to edit an image.
  return RegExp(
        r'^(?:如图|(?:这张)?(?:截图|图)(?:中|上|里面|里)|这里|这个界面)(?:的)?'
        r'[a-z0-9\u4e00-\u9fff]{1,18}(?:按钮|选项|开关|菜单|面板)'
        r'(?:怎么用|怎么操作|是什么|有什么用|有啥用|在哪里|为什么是灰色的?|为什么点不了)$',
      ).hasMatch(text) &&
      !_draw.hasMatch(text) &&
      !_visualRequest.hasMatch(text);
}

_Need _needFor(String s) {
  if (RegExp('为什么|为啥|怎么回事|没反应|报错|失败|不生效|不能用|用不了|灰色|不可用').hasMatch(s)) {
    return _Need.trouble;
  }
  if (RegExp('在哪|哪里|哪儿|入口|找不到|怎么进|怎么打开|跳转|前往').hasMatch(s)) {
    return _Need.location;
  }
  if (RegExp(
    '什么用|啥用|干什么|做什么|干嘛|是什么|有啥功能|什么功能|用途|用来干|介绍一下|有什么区别|用处|适合什么|用在哪些|能帮.{0,4}什么|解决什么|有何用|有什么作用|有什么好处',
  ).hasMatch(s)) {
    return _Need.overview;
  }
  if (RegExp('怎么|如何|怎样|步骤|用法|教程|操作方法|切换').hasMatch(s)) return _Need.usage;
  return _Need.other;
}

final _uiObject = RegExp(
  'plana|界面|截图|创作页|编辑器|布局|视图|面板|菜单|导航栏|工具箱|工坊|星座牌|图库|灵感库|分区|分类标题|选项|开关|按钮|快捷键|用法|手册|设置页|应用设置|侧栏|侧边栏|卡片|大屏|输入框|芯片|标签模式|补全|自动保存',
);
final _createRequest = RegExp(
  '帮(?:我|猫猫|忙)|请你|给(?:我|猫猫)|替我|照着|照这|按这|用这|模仿|仿照|参考这|来一|写一|重写|生成一|换成|改成|换掉|改一下|修改一下',
);
final _createObject = RegExp(
  '(?:写|组织|整理|改写|编排|生成|给我).{0,10}(?:词|段|套|组|tag)|生成.{0,6}(?:张|图)|绘制|重绘|仿画|画一|来.{0,4}(?:提示词|张图)|创作一|反推|配色|衣服|服装|衣着|发型|头发|表情|姿势|背景|动作|角色造型|画风|构图|画面',
);
final _visualRequest = RegExp(
  '分析这|这张图里画|识别图中|提取这张|比较这两|反推|看一下我的画布|(?:画面|图片|这张图|截图|配色|海报).{0,12}(?:布局怎么样|好看吗|如何改进|漂亮吗|感觉如何|美观吗)|(?:点评|评价|分析|描述|识别|解读).{0,8}(?:图片|这张|截图|画面)',
);

class _TurnRoute {
  _TurnRoute(
    this.raw, {
    required this.hasImages,
    required this.withCanvas,
    this.askPlana = false,
  });
  final bool askPlana;
  final String raw;
  final bool hasImages, withCanvas;
  late final normalized = _lookupTerms(raw);
  late final text = _compact(normalized);
  late final manual = askPlana || _manual.hasMatch(raw);
  late final setting = _setting.hasMatch(raw);
  late final explicit =
      askPlana ||
      RegExp(
        r'^/(手册|设置|帮助|manual|settings?)',
        caseSensitive: false,
      ).hasMatch(raw);
  late final export = _metadataExport(text);
  late final metadataLookup =
      _readMetadata(text) || text.contains('元数据') && text.contains('模板');
  late final need = _needFor(text);
  late final question =
      _asksForInstructions(raw) ||
      need == _Need.overview ||
      need == _Need.trouble;
  late final ui = _uiObject.hasMatch(text);
  late final layout = _layoutQuestion(text);
  late final asksHowToUse =
      ui &&
      RegExp('怎么用|如何用|怎样用|怎么使用|怎么操作|操作步骤|教我怎么|帮我查|哪里设置|如何操作').hasMatch(text);
  late final drawingText = _drawingText(
    raw,
    question || export || metadataLookup || _metadataSubject(text),
  );
  bool get illustrated => hasImages || withCanvas;

  // A screenshot can accompany a question. Its pixels never become input to
  // a help lookup, and a request to analyse or edit the picture stays in chat.
  late final bool illustratedGuide =
      !illustrated ||
      manual ||
      explicit ||
      (question || layout) &&
          (ui ||
              setting ||
              export ||
              need == _Need.overview &&
                  !text.contains('区别') &&
                  _topics.hasMatch(text) ||
              text.contains('设置') && RegExp('在哪|哪里|怎么|如何|开关').hasMatch(text) ||
              _asksForTool(text) ||
              _categoryQuestion(normalized) ||
              _names.values.any(
                (names) =>
                    names.split(' ').any((n) => text.contains(n.toLowerCase())),
              ));

  late final _Destination first = () {
    if (explicit) return manual ? _Destination.guide : _Destination.preference;
    if (raw.contains('```') || raw.length > 300) {
      return _Destination.chat;
    }
    if (!manual && !setting && _visualRequest.hasMatch(text)) {
      return _Destination.chat;
    }
    if (!asksHowToUse &&
        _createRequest.hasMatch(text) &&
        _createObject.hasMatch(text) &&
        !manual &&
        !RegExp('按钮|开关|怎么操作|如何操作|在哪里设置').hasMatch(text)) {
      return _Destination.create;
    }
    if (!manual &&
        !setting &&
        !asksHowToUse &&
        (_draw.hasMatch(drawingText) || _creativeTask(text))) {
      return _Destination.create;
    }
    if (!illustratedGuide) return _Destination.chat;
    if (!manual &&
        !setting &&
        illustrated &&
        text.contains('布局') &&
        !text.contains('芯片布局') &&
        !layout &&
        _withoutCourtesy(text)
            .replaceAll(
              RegExp(
                '这个|这种|图中|图上|如图|截图里|这样|哪种|什么|怎么|用|开|切换到|提示词|布局|界面|模式|能|做|出来|效果|标签|显示|的|这|是',
              ),
              '',
            )
            .isEmpty) {
      return _Destination.clarify;
    }
    if (manual || layout || text.contains('自动保存')) return _Destination.guide;
    if (setting || text.contains('设置') || _action.hasMatch(text)) {
      return !question && _action.hasMatch(text)
          ? _Destination.change
          : _Destination.preference;
    }
    if (need == _Need.location) return _Destination.navigate;
    return _Destination.guide;
  }();

  // Require an app subject or a recognized continuation. Merely mentioning
  // a prompt, an image or a tag is not sufficient to intercept a chat turn.
  _Destination resolve({
    required bool followUp,
    required bool knownFeature,
    required bool settingsPage,
    required bool metadata,
  }) {
    if (knownFeature || manual) {
      return need == _Need.location
          ? _Destination.navigate
          : _Destination.guide;
    }
    if (settingsPage || setting || metadata || explicit) {
      return first == _Destination.change ? first : _Destination.preference;
    }
    if (followUp) return first;
    final asks =
        question ||
        _question.hasMatch(raw) ||
        _action.hasMatch(text) ||
        text.contains('设置') ||
        metadataLookup ||
        layout;
    if (asks &&
        (ui ||
            metadataLookup ||
            _asksForTool(text) ||
            _topics.hasMatch(text) ||
            RegExp(
              '本软件|这个软件|有.{1,15}模式吗|提示词.{0,12}(?:小块|小方块|胶囊|标签|分开显示|一颗|模式|框)',
            ).hasMatch(text) ||
            _names.values.any(
              (v) => v.split(' ').any((s) => text.contains(s.toLowerCase())),
            ))) {
      return first;
    }
    return _Destination.chat;
  }
}

// UI nouns omitted from a conversational fragment are allowed only inside
// this grammar. Editing a chip, its group or a weight remains a distinct task.
bool _layoutQuestion(String text) {
  if (!text.contains('芯片布局')) return false;
  return _withoutCourtesy(text)
      .replaceAll(
        RegExp(
          '芯片布局|创作页|大屏编辑器|提示词|输入框|编辑器|大屏|或者|还是|这种|这样|这个|就是|说的|指的|想问|怎么|如何|怎样|哪里|在哪|切换|打开|启用|开启|设置|显示成|显示|切到|改成|改回|改为|换成|是什么|什么叫|是不是|截图中|截图|图中|图上|如图|是|的|里|用|到|吗|么|我|想|要|那|和|或',
        ),
        '',
      )
      .isEmpty;
}

// Match a question about the subject itself, not just a mention. For example
// a question about a deck's animation or budget needs its own evidence.
bool _asksAboutSubject(String text, ManualTopic t) {
  if (t.id == 'prompt-blocks#chip-layout') return _layoutQuestion(text);
  var core = _withoutCourtesy(text).replaceAll(
    RegExp(
      'plana|这个功能|功能|这个|那个|里面|一下|如何|怎么|怎样|是干嘛|干嘛|干什么|做什么|有什么用|有啥用|是什么|有什么|什么用|用途|在哪儿|在哪里|在哪|哪里|入口|哪儿|操作|介绍|能|可以|打开|使用|用法|用来|用|找|个|是|到|里|的|吗|呢|啊|了|它|有',
    ),
    '',
  );
  for (final name in [t.section, ...t.objects]) {
    core = core.replaceAll(_compact(name), '');
  }
  if (t.purposes.contains('usage') &&
      core.length >= 2 &&
      t.name.contains(core)) {
    return true;
  }
  return core.isEmpty;
}
