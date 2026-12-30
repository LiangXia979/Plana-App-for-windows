import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/extended_access.dart';
import '../../core/net/gen_abort.dart';
import '../../core/platform/screenshot_text.dart';
import '../../core/store/gen_settings.dart';
import '../../core/store/ui_prefs.dart';
import '../../core/theme/theme_settings.dart';
import '../../l10n/l10n.dart';
import '../desktop/settings_catalog.dart';
import '../editor/editor_settings.dart';
import '../gallery/save_settings.dart';
import '../inspiration/external/oc_sources.dart';
import '../profile/manual/manual_search.dart';
import '../profile/widgets/settings_anchor.dart';
import '../shell/shell_state.dart';
import '../tools/metadata_tool_link.dart' show ToolboxTarget;
import 'agent_model.dart'
    show
        assistantModelPrefProvider,
        effectiveAssistantModelKeyProvider,
        imageChoiceKeyOf;
import 'app_preferences.dart';
import 'subscription/agy_account.dart';
import 'app_help_model.dart';
import 'app_help_trace.dart';
import 'assistant_settings.dart';
import 'llm/llm_provider.dart';

part 'app_help_match.dart';
part 'app_help_agent.dart';
part 'app_help_scope.dart';
part 'app_help_search.dart';
part 'app_help_context.dart';
part 'app_help_features.dart';
part 'app_help_intent.dart';
part 'app_help_router.dart';
part 'app_help_compose.dart';
part 'app_help_guide.dart';
part 'app_help_screenshot.dart';

/// A clarification links to a local target, never to an instruction from
/// a model or a saved message. A fold is a guide, not a global setting.
class HelpChoice {
  const HelpChoice.setting(SettingId id) : setting = id;
  const HelpChoice.fold() : setting = null;
  final SettingId? setting;
  String get key => setting?.name ?? 'foldCategory';
  String label(List<SettingInfo> rows) => setting == null
      ? '收起当前分类'
      : rows.where((r) => r.id == setting).firstOrNull?.label ?? '选项不可用';
  static List<HelpChoice> decode(Object? saved) {
    if (saved is! List || saved.length > 3) return const [];
    final result = <HelpChoice>[];
    for (final key in saved) {
      if (key == 'foldCategory') {
        result.add(const HelpChoice.fold());
      } else if (SettingId.values.asNameMap()[key] case final id?) {
        result.add(HelpChoice.setting(id));
      } else {
        return const [];
      }
    }
    return result;
  }
}

/// Set only on local turns. The model is never asked to invent a value,
/// a source, a permission, or a successful write.
class AppHelp {
  const AppHelp({
    this.setting,
    this.area,
    this.feature,
    this.topicId,
    this.topicLabel,
    this.topicHeading,
    this.topicControl,
    this.pending,
    this.aiAttempted = false,
    this.explicitAsk = false,
    this.missed = false,
    this.partial = false,
    this.canRetry = false,
    this.limits = const {},
    this.choices = const [],
    this.articles = const [],
    this.change,
    this.expired = false,
    this.matched = false,
    this.organized = false,
  });
  final SettingId? setting;
  final SettingsArea? area;
  final HelpFeature? feature;
  final String? topicId;
  final String? topicLabel;
  final String? topicHeading;
  // A public control label must be looked up again in the current topic
  // before it can narrow a follow-up.
  final String? topicControl;
  String? get featureId => topicId ?? feature?.id;
  final bool aiAttempted;
  // Persist the user turn's route for edits/retries and the reply's outcome
  // for the opt-in feedback link. Neither is inferred from localized prose.
  final bool explicitAsk;
  final bool missed;
  final bool partial;
  // Transient, and only exposed for the last completed help pair.
  final bool canRetry;
  final Set<HelpLimit> limits;
  // A non-null value represents an unresolved feature query. Only public
  // topic references are retained, never fragments of a previous question.
  final List<String>? pending;
  static final _publicId = RegExp(
    r'^[a-z][a-z0-9_-]{0,79}(?:#[a-z][a-z0-9_-]{0,79})?$',
  );
  static String? _parseId(Object? id) =>
      id is String && _publicId.hasMatch(id) ? id : null;
  final List<HelpChoice> choices;
  final List<({String id, String title})> articles;
  final PreferenceChange? change;
  final bool expired;
  final bool matched;
  final bool organized;
  AppHelp withChange(PreferenceChange? next) => _copy(change: next);
  AppHelp _copy({
    PreferenceChange? change,
    String? topicControl,
    bool? partial,
    bool? canRetry,
    Set<HelpLimit>? limits,
  }) => AppHelp(
    topicControl: topicControl ?? this.topicControl,
    limits: limits ?? this.limits,
    partial: partial ?? this.partial,
    canRetry: canRetry ?? this.canRetry,
    setting: setting,
    area: area,
    feature: feature,
    topicId: topicId,
    topicLabel: topicLabel,
    topicHeading: topicHeading,
    pending: pending,
    aiAttempted: aiAttempted,
    explicitAsk: explicitAsk,
    missed: missed,
    choices: choices,
    articles: articles,
    change: change,
    expired: expired,
    matched: matched,
    organized: organized,
  );

  // Restored messages can navigate but cannot replay a write.
  Map<String, dynamic> toJson() => {
    if (setting != null) 'setting': setting!.name,
    if (area != null) 'area': area!.name,
    if (feature != null) 'feature': feature!.name,
    if (topicId != null) 'topicId': topicId,
    if (topicLabel != null) 'topicLabel': topicLabel,
    if (topicHeading != null) 'topicHeading': topicHeading,
    if (topicControl != null) 'topicControl': topicControl,
    if (pending != null) 'pending': pending,
    if (aiAttempted) 'aiAttempted': true,
    if (explicitAsk) 'explicitAsk': true,
    if (missed) 'missed': true,
    if (partial) 'partial': true,
    if (limits.isNotEmpty) 'limits': [for (final l in limits) l.name],
    if (choices.isNotEmpty) 'choices': [for (final c in choices) c.key],
    if (matched) 'matched': true,
    if (organized) 'organized': true,
    if (change != null || expired) 'expired': true,
    if (articles.isNotEmpty)
      'articles': [
        for (final a in articles) {'id': a.id, 'title': a.title},
      ],
  };
  factory AppHelp.fromJson(Map<String, dynamic> data) => AppHelp(
    setting: SettingId.values.asNameMap()[data['setting']],
    area: SettingsArea.values.asNameMap()[data['area']],
    feature: HelpFeature.values.asNameMap()[data['feature']],
    topicId: _parseId(data['topicId']),
    topicLabel: data['topicLabel'] is String ? data['topicLabel'] : null,
    topicHeading: _parseId(data['topicHeading'])?.split('#').first,
    topicControl: data['topicControl'] is String ? data['topicControl'] : null,
    aiAttempted: data['aiAttempted'] == true,
    explicitAsk: data['explicitAsk'] == true,
    missed: data['missed'] == true,
    partial: data['partial'] == true,
    limits: {
      if (data['limits'] case final List saved)
        for (final l in HelpLimit.values)
          if (saved.take(HelpLimit.values.length).contains(l.name)) l,
    },
    pending: data['pending'] is List
        ? [
            for (final hint
                in (data['pending'] as List).whereType<String>().take(6))
              if ((hint.startsWith('a:') ||
                      hint.startsWith('o:') ||
                      hint.startsWith('q:')) &&
                  _parseId(hint.substring(2)) != null)
                hint,
          ]
        : null,
    choices: HelpChoice.decode(data['choices']),
    expired: data['expired'] == true,
    matched: data['matched'] == true,
    organized: data['organized'] == true && data['matched'] == true,
    articles: [
      if (data['articles'] case final List items)
        for (final a in items.take(3))
          if (a case {'id': String id, 'title': String title})
            if (RegExp(r'^[a-z][a-z0-9_-]{0,79}$').hasMatch(id))
              (id: id, title: title),
    ],
  );
}

typedef HelpAnswer = ({String text, AppHelp help});
HelpAnswer _answer(String text, [AppHelp help = const AppHelp()]) =>
    (text: text, help: help);
const helpUnavailable = '我没能读取本机资料，暂时不知道答案。请稍后再查。';
const _permissions = 'AI 助手 → 设置 → 对话 → 应用权限';

/// Use the same catalog and conditional rows as the desktop search. This
/// function contains no account data and only exposes titles, hints and paths.
List<SettingInfo> helpCatalog(Ref ref, {required bool read}) {
  if (!read) {
    // Navigation uses public labels only. Do not even check conditional rows
    // against the user's current preferences without read access.
    return settingsCatalog(
      l10nNow,
      retry: false,
      jpg: false,
      blocklist: false,
      external: false,
    );
  }
  final external = ref.read(ocSourcesProvider).value?.isNotEmpty == true;
  return settingsCatalog(
    l10nNow,
    retry: ref.read(genSettingsProvider).value?.retryOn429 ?? true,
    jpg: ref.read(saveSettingsProvider).value?.format == SaveFormat.jpg,
    blocklist: external || ref.read(extendedAccessProvider),
    external: external,
  );
}

String _compact(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s，。！？?！!、·「」“”《》：:~～]+'), '');
const _names = <SettingId, String>{
  SettingId.themeMode:
      '深浅模式 深色模式 浅色模式 夜间模式 暗色模式 暗黑模式 亮色模式 主题模式 深色主题 浅色主题 切换到深色 切换到浅色 改成深色 改成浅色',
  SettingId.pageAlign: '页面对齐 设置页对齐 我的页面居左',
  SettingId.showAssistant: '显示AI助手 顶栏AI助手 导航栏AI助手',
  SettingId.showTools: '工具箱 工具栏入口 顶栏工具箱 导航栏工具箱',
  SettingId.textCategories: '文本分类 文本布局分类',
  SettingId.collapsiblePrompts: '提示词卡片折叠 提示词折叠 卡片折叠',
  SettingId.compactSizePresets: '紧凑比例 紧凑比例预设 双列比例',
  SettingId.showQuickInspiration: '快捷灵感 快捷灵感弹窗 快捷灵感按钮 快速灵感',
  SettingId.blockEditorPlace: '块编辑面板 块编辑位置 块编辑器位置',
  SettingId.completionPlace: '提示词补全位置 提示词补全 补全位置 主界面补全 主界面提示词补全',
  SettingId.studioCompletionPlace: '大屏补全 大屏编辑补全 大屏提示词补全 大屏编辑提示词补全 大屏编辑器补全',
  SettingId.studioOpenMode: '大屏提示词 大屏编辑器 大屏编辑提示词 大屏打开方式 独立窗口 副屏',
  SettingId.galleryGroupLayout: '图库分组 图库分组栏 图库分组布局 图库侧边栏 图库左侧分组栏 图库横向滑条 图库横向滚动',
  SettingId.codexHoverPreview: '法典悬停预览 法典预览',
  SettingId.workshopAnim: '工坊抽卡动画 工坊动画 灵感工坊动画 抽卡动画',
  SettingId.promptSections: '分区提示词 提示词分区 分区开关',
  SettingId.foldImageImports: '图片导入自动成块 图片导入时自动成块 导入图片自动成块',
  SettingId.foldLibraryImports: '库词自动成块 库词导入自动成块 灵感导入自动成块',
  SettingId.saveFormat: '图片保存格式 保存格式 导出格式',
  SettingId.saveMeta: '保存元数据 元数据设置 保存图片元数据',
  SettingId.textScale: '全局字号 字体大小 字体缩放',
  SettingId.streamGen: '流式生成 逐步预览',
  SettingId.retryOn429: '自动重试',
};

// Normalize wording only for retrieval. Never use a rewritten sentence as
// authority to change a setting or as a quote from the guide.
String _lookupTerms(String text) => text
    .replaceAll(RegExp('元信息|原数据|meta[ -]?data', caseSensitive: false), '元数据')
    .replaceAll(
      RegExp(
        r'(?:芯片|标签|词条|tag)(?:式|的)?(?:布局|模式|视图|显示方式|编辑模式)',
        caseSensitive: false,
      ),
      '芯片布局',
    )
    .replaceAll(
      RegExp(
        '(?:文本文档|文本|文档|文字)(?:布局|模式|视图)?(?:里面|里|中)?的?(?:分类|分组|类别)(?:标题|折叠)?',
      ),
      '文本分类',
    )
    .replaceAll(RegExp('图库(?:里|中)?的?分组(?:的)?(?:显示方式|排列方式|位置)'), '图库分组布局')
    .replaceAll(RegExp('导入图片时?的?自动成块'), '图片导入时自动成块')
    .replaceAll(RegExp('大屏(?:提示词)?编辑(?:提示词|器)?的?补全'), '大屏补全')
    .replaceAll(RegExp('(?:字|文字|字体|字号)(?:都|太|变|的)?(?:小了|大了|大小|尺寸|缩放)'), '字体大小')
    .replaceAll(RegExp('(?:图片|图像|插图)的?标记功能'), '图片标注');

bool _readMetadata(String text) =>
    text.contains('元数据') &&
    RegExp('怎么看|如何看|查看|提取|读取|检查|解析|查看器|读不到|看不到|在哪看').hasMatch(text) &&
    !RegExp('设置|策略|开关|选项|模板').hasMatch(text);

bool _metadataExport(String text) {
  if (_readMetadata(text) || text.contains('元数据') && text.contains('模板')) {
    return false;
  }
  final saving = RegExp('导出|保存|拖出|分享|复制图片|下载图片').hasMatch(text);
  if (text.contains('元数据')) {
    if (saving) return true;
    if (RegExp('查看|提取|读取|检查|解析|导入|查看器|工具箱|读不到').hasMatch(text)) return false;
    return RegExp('设置|开关|保留|抹掉|清除|去掉|隐藏|移除|自定义|不带').hasMatch(text);
  }
  return saving &&
      RegExp(
        '生成参数|生图参数|生成信息|提示词|prompt',
        caseSensitive: false,
      ).hasMatch(text) &&
      RegExp('保留|携带|不带|带上|附带|去掉|清除|隐藏|移除|包含|去除|不含').hasMatch(text);
}

String _guideTopic(String normalized) {
  if (_readMetadata(normalized)) return '图片元数据';
  if (normalized.contains('元数据') && normalized.contains('模板')) return '导出模板';
  if (_metadataExport(normalized)) return '导出元数据';
  final topic = _topic(normalized);
  if (topic.contains('芯片布局')) {
    final rest = topic
        .replaceAll('芯片布局', '')
        .replaceAll(
          RegExp(
            r'大屏编辑器|大屏|提示词|切换到|切换|改成|改回|换成|变成|切回|设置|打开|使用|开启|启用|切到|按钮|入口|编辑器|创作页|在哪|文本模式|文本|是什么|什么叫|的|到|我|要|想|\s+',
          ),
          '',
        );
    if (rest.isEmpty) return '芯片布局';
  }
  return topic;
}

final _manual = RegExp(
  r'(?:使用|操作|用户)?手册|^/?manual\b|^/帮助|帮助文档|操作指南',
  caseSensitive: false,
);
final _setting = RegExp(
  r'查设置|^/?settings?\b|^/设置|设置项|偏好设置|应用偏好|我的设置|设置里|设置中|开关在哪',
  caseSensitive: false,
);
final _action = RegExp(
  '打开|开启|关闭|启用|停用|禁用|关掉|关一下|开一下|关上|开起来|关了|开了|隐藏|显示|切到|换成|调成|设为|设置为|改为|改成|切换|改回|挪到|放到|设成|调整为',
);
final _question = RegExp(
  '怎么|如何|为啥|为什么|在哪|哪里|哪儿|哪个|什么|是否|能不能|可以吗|找不到|吗|查一下|查看|当前|现在|教程|功能|步骤|支持|有没有|不能|用法|方法|没了|不见了|找一下|帮我查|打开方式|查询|[?？]',
);
final _draw = RegExp(
  '帮我画|我想画|画两|画几|绘制|画一|画个|生成一|生成图|帮我写|帮我生成|翻译|写一段|写个|润色|设计一|画面中|插画|加上|扮演|帮我改写|帮我改一下提示词|改图|改画|构图|画风|帮我优化|帮我分析|调权重|推荐画师|评价一下',
);
final _negated = RegExp(
  '别|不要|不用|不想|不准|不许|不能|不需要|取消|暂时不|先不|不要改|不改|并非|假如|如果|举例|假设|比如|是否|会不会|如何|怎么|还是|只查|只想|仅查|不必|无需|不是',
);
final _topics = RegExp(
  '图库|画布|分区|芯片|文本模式|提示词卡|提示词预设|提示词编辑器|权重面板|法典|重绘|工坊|灵感库|胶片条|补全|生成参数|精确参考|图生图|大屏|设置|助手|语义块|快捷键|回收站|画师串|云端硬盘|临时图|元数据|标注|跨软件|历史栏|多角色|多画布|生图|授权|令牌|工具箱|规则预设|侧边栏|备份|分组|图片导入|图片参数|隐写|图片对比|图片比对|权重转换|回填|星座牌|抽签台|导演工具|批量导出|导出模板|应用权限|角色库|外部库|临时对话|vibe',
  caseSensitive: false,
);
final _private = RegExp(
  r'(?:查看|告诉我|复制|显示|读出?|查一下|发给我|获取|泄露|修改|更改|重置|导出|我的).*(?:密钥|密码|令牌|token|apikey|代理地址|凭据|账号信息|私钥)',
  caseSensitive: false,
);
Iterable<String> _labels(SettingInfo item) sync* {
  yield _compact(item.label);
  for (final alias in (_names[item.id] ?? '').split(' ')) {
    if (alias.isNotEmpty) yield _compact(alias);
  }
}

List<SettingInfo> _matching(String text, List<SettingInfo> rows) {
  final candidates = <(int, SettingInfo)>[];
  final phrasing = text.replaceAll(RegExp('里面的?|里的|中的|的'), '');
  for (final row in rows) {
    var best = 0;
    for (final label in _labels(row)) {
      if (label.length >= 2 &&
          (text.contains(label) || phrasing.contains(label)) &&
          label.length > best) {
        best = label.length;
      }
    }
    if (best > 0) candidates.add((best, row));
  }
  if (candidates.any((e) => e.$2.id == SettingId.studioCompletionPlace)) {
    candidates.removeWhere(
      (e) =>
          e.$2.id == SettingId.completionPlace ||
          e.$2.id == SettingId.studioOpenMode,
    );
  }
  candidates.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final e in candidates) e.$2];
}

String _topic(String text) {
  final query = text
      .replaceAll(_manual, ' ')
      .replaceAll(_setting, ' ')
      .replaceAll(
        RegExp(
          r'plana|麻烦|猫猫|可以|能否|请问|帮我|帮忙|帮咱|能不能|请|查阅|查看|查询|查找|搜索|搜一下|看一下|找一下|查一下|看看|一下|关于|有没有|里面|里的|中的|使用方法|怎么用|如何使用|怎样|如何|怎么|在哪里|在哪儿|在哪|哪里|为什么|为啥|功能|教程|操作方法|介绍|说明|相关|内容|条目|章节|设置里的|设置中|我的|我想|我该|我需要|喵|[？?！!~～，。、「」：“”《》:]',
          caseSensitive: false,
        ),
        ' ',
      )
      .replaceAll(
        RegExp(
          r'^\s*(?:/|搜|查|看|找|翻|一下|在|里|中|的|下|用|是|有什么|什么|有关|关于|打开|去|有)+|(?:么|吗|吧|呢|里|中|的|了|呀|啊|是啥|是什么|有什么|什么|步骤|怎么弄)+\s*$',
        ),
        ' ',
      )
      .trim();
  return query.replaceAll(RegExp(r'\s+'), ' ');
}

Future<HelpAnswer> _manualReply(
  Ref ref,
  String query,
  AssistantSettings prefs, {
  void Function()? onMiss,
  bool navigation = false,
  ManualTopic? topic,
  List<String>? pending,
  String? withinPage,
  bool matched = false,
}) async {
  if (!prefs.helpManual) {
    return _answer('查阅使用手册的权限已关闭。我没有查阅手册。可在「$_permissions」中开启。');
  }
  if (query.isEmpty) return _answer('你想查手册里的哪一项？例如「查手册 芯片分类」。');
  try {
    final extended = ref.read(extendedAccessProvider);
    final answer = await ref.read(manualQueryProvider)(
      query,
      extended: extended,
      topic: topic,
    );
    if (!ref.mounted ||
        ref.read(assistantSettingsProvider).value?.helpManual != true ||
        ref.read(extendedAccessProvider) != extended) {
      return _answer('权限或手册版本已变化，请重新查询。');
    }
    final warning = answer.incomplete ? '有本机文章读取失败，结果可能不完整。' : '';
    final hits = answer.hits
        .where(
          (h) =>
              (topic == null || h.id == topic.page) &&
              (withinPage == null || withinPage == h.id) &&
              (!navigation || !_weakGuideHit(query, h)),
        )
        .toList();
    if (hits.isEmpty) {
      if (!answer.incomplete) onMiss?.call();
      return _answer(
        '我在使用手册里没查到「$query」，不知道确切答案。$warning',
        AppHelp(
          missed: !answer.incomplete,
          pending: answer.incomplete ? null : pending,
        ),
      );
    }
    final best = hits.first;
    return _answer(
      '${topic == null ? best.quote : _topicAnswer(topic, best, query)}${warning.isEmpty ? "" : "\n$warning"}',
      AppHelp(
        feature: topic == null ? null : HelpFeature.of(topic),
        topicId: topic?.id ?? (hits.length == 1 ? best.id : null),
        topicLabel: topic?.displayName,
        topicHeading: topic?.operationId == null ? null : topic?.anchor,
        matched: matched,
        articles: [for (final h in hits) (id: h.id, title: h.title)],
      ),
    );
  } catch (_) {
    return _answer('这次没能读取使用手册，我不知道确切答案。请稍后重试。');
  }
}

int? _requestedValue(String text, SettingId id, AppPreference item) {
  final off = RegExp('关闭|关掉|关一下|禁用|停用|关上|隐藏|关了').hasMatch(text);
  final on = RegExp(
    '打开|开启|启用|开一下|开起来|开了|显示',
  ).hasMatch(text.replaceFirst('显示工具箱', '工具箱'));
  if (item.values.first == '关闭') {
    if (on == off) return null;
    return on ? 1 : 0;
  }
  if (off) return null;
  final options = switch (id) {
    SettingId.themeMode => ['跟随系统', '浅色|亮色', '深色|暗黑|暗色|夜间'],
    SettingId.pageAlign => ['居中', '居左|靠左'],
    SettingId.galleryGroupLayout => ['横向|滑条|横滑', '侧边|左侧|侧栏'],
    SettingId.studioOpenMode => ['页面|页内', '独立窗口|弹窗|副屏|独立窗'],
    _ => ['跟随|光标', '固定|侧面|侧栏'],
  };
  final matches = [
    for (var i = 0; i < options.length; i++)
      if (RegExp(options[i]).hasMatch(text)) i,
  ];
  return matches.length == 1 ? matches.first : null;
}

// Opt-in immediate execution is deliberately narrower than queries and proposals.
// Extra clauses, negation, a quotation, a retry or a vague follow-up require a tap.
bool _directCommand(
  String input,
  SettingInfo row,
  AppPreference item,
  int target,
) {
  final literal = input
      .trim()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceFirst(RegExp(r'^(?:请帮我|麻烦帮我|请|帮我|给我)(?:把)?'), '')
      .replaceFirst(RegExp('^把'), '')
      .replaceFirst(RegExp('[喵~～。！!]+\$'), '');
  for (final name in _labels(row)) {
    final x = literal.toLowerCase();
    if (item.values.first == '关闭') {
      if ((target == 1 ? ['开启', '打开', '启用'] : ['关闭', '关掉', '停用']).any(
        (v) => x == '$v$name' || x == '$name$v',
      )) {
        return true;
      }
    } else {
      if ([
        '改成',
        '设为',
        '切换到',
        '改为',
        '换成',
      ].any((v) => x == '$name$v${item.values[target]}')) {
        return true;
      }
    }
  }
  return false;
}

Future<HelpAnswer> _settingReply(
  Ref ref,
  String text,
  SettingInfo row,
  AssistantSettings prefs, {
  required bool allowDirect,
  bool Function()? stillCurrent,
}) async {
  final id = row.id;
  final help = AppHelp(setting: id);
  final section = row.area.label(l10nNow);
  final path = [
    '我的',
    section,
    if (row.group != section) row.group,
    row.label,
  ].join(' → ');
  HelpAnswer reply(String info, [PreferenceChange? offer]) =>
      _answer('$info\n$path', help.withChange(offer));
  if (!prefs.helpRead) return reply('读取应用偏好的权限已关闭。我只能指路，没有查询当前值或修改设置。');
  final current = await currentPreference(ref, id);
  if (!ref.mounted ||
      ref.read(assistantSettingsProvider).value?.helpRead != true) {
    return reply('读取权限已变化，请重新查询。');
  }
  final now = current == null ? '我不知道这个设置的当前值。' : '查询时为「$current」。';
  final wantsChange =
      _action.hasMatch(
        text.replaceAll('打开方式', '').replaceAll('显示工具箱', '工具箱'),
      ) &&
      !_negated.hasMatch(text) &&
      !RegExp(
        '查询|查设置|查一下|查看|帮我查|去哪里|知道|在哪|找不到|没找到|位置在哪|有没有|要不要|是不是|了吗|了没|是什么|什么是|能否|可不可以|可以吗|有啥|原因|有什么|去设置|跳转|前往|目前|现在是|当前|详细|[^开]了吗|开着|关着',
      ).hasMatch(text);
  final item = appPreferences[id];
  if (!wantsChange) {
    final hint = switch (id) {
      SettingId.studioOpenMode => '要拖到副屏，请选择「独立窗口」，再打开大屏编辑器。',
      SettingId.promptSections => '关闭并确认后，所有画布的分区会合入各自的主体。',
      SettingId.saveMeta =>
        'PNG 和 WebP 可选择保留原始元数据、清除或自定义。${current?.startsWith('JPG') == true ? '' : 'JPG 导出不保留生成参数。'}',
      _ =>
        row.details.isNotEmpty && row.details.first.length > 9
            ? row.details.first
            : '',
    };
    return reply('$now$hint');
  }
  if (item == null) {
    return reply(
      '$now${id == SettingId.promptSections ? "关闭分区会合并所有画布的提示词。" : ""}这项设置需要你手动调整，我没有修改。',
    );
  }
  if (prefs.helpEdit == AppEditAccess.deny) {
    return reply('$now修改应用偏好的权限已关闭，我没有修改。');
  }
  if (current == null || !item.values.contains(current)) {
    return reply('当前值无法确认，我没有修改。');
  }
  final target = _requestedValue(text, id, item);
  if (target == null) {
    return reply('$now没有确定要切换到哪一项，我没有修改。可选「${item.values.join("」「")}」。');
  }
  final previous = item.values.indexOf(current);
  if (previous == target) return reply('已经是「$current」，无需修改。');
  final change = PreferenceChange(id, previous, target);
  if (allowDirect &&
      prefs.helpEdit == AppEditAccess.allow &&
      ref.read(assistantSettingsProvider).value?.helpEdit ==
          AppEditAccess.allow &&
      (stillCurrent?.call() ?? true) &&
      _directCommand(text, row, item, target)) {
    final outcome = await executePreferenceChange(ref, change);
    return reply(outcome.message, outcome.change);
  }
  return reply('${change.description}。等待你确认，尚未修改。', change);
}

// Per-turn guidance for factual questions only. This does not edit the user's
// rule library, selected preset, drawing syntax, or stored conversation.
String? factualAnswerNote(String input) {
  if (_draw.hasMatch(input) ||
      !(_question.hasMatch(input) ||
          RegExp(
            r'求证|查证|查查|查一下|知道|真伪|谁是|解释|介绍一下|靠谱么|真的吗|[?？]|\b(what|where|why|when|how|who|which|can you check)\b',
            caseSensitive: false,
          ).hasMatch(input))) {
    return null;
  }
  return '回答事实性问题时，只把有依据的内容当作事实。未查到就说“没查到”，不知道就说“不知道”，无法查证要说明。区分推测与事实，不编造来源、设置值或操作结果。你不能直接读取本机手册或修改应用设置，不声称已经代办。';
}

Future<HelpAnswer?> answerAppQuestion(
  Ref ref,
  String input, {
  SettingId? previous,
  AppHelp? context,
  List<AppHelp> recent = const [],
  bool hasImages = false,
  bool askPlana = false,
  Uint8List? singleImage,
  bool allowDirect = false,
  bool withCanvas = false,
  bool Function()? stillCurrent,
  void Function(HelpMiss)? onMiss,
  HelpTrace? trace,
}) async {
  final route = _TurnRoute(
    input.trim(),
    askPlana: askPlana,
    hasImages: hasImages,
    withCanvas: !askPlana && withCanvas,
  );
  if (askPlana) {
    final prefs = await ref.read(assistantSettingsProvider.future);
    if (!ref.mounted) return null;
    if (!prefs.helpManual) {
      return _answer('查阅使用手册的权限已关闭。可在「$_permissions」中开启。');
    }
    if (hasImages) {
      if (singleImage == null) return _answer('问 Plana 每次只能识别一张界面截图，请单独附图再问。');
      final screen = await _screenshotHelp(
        ref,
        singleImage,
        route.raw,
        stillCurrent,
        trace,
        onMiss,
      );
      return screen ??
          _answer(
            '没有识别出 Plana 界面，图片未发送给模型。请补充页面或按钮名称。',
            const AppHelp(missed: true),
          );
    }
  }
  final prior = route.illustrated
      ? null
      : context ?? (previous == null ? null : AppHelp(setting: previous));
  final result = await _lookupQuestion(
    ref,
    route,
    prior,
    recent,
    singleImage,
    !askPlana && allowDirect,
    stillCurrent,
    onMiss,
    trace,
  );
  if (result == null && askPlana) {
    return _answer(_noMatch, const AppHelp(missed: true));
  }
  if (result == null || result.help.articles.isEmpty) return result;
  final repeat =
      prior?.featureId != null &&
      result.help.featureId == prior?.featureId &&
      !route.explicit &&
      !route.manual &&
      (_continuesFeature(route.text) ||
          _shortFollowUp(route.text) ||
          _stepPrompt.hasMatch(route.text) ||
          _constraintContinuation.hasMatch(route.text));
  return _boundedReply(
    result,
    _limitsFor(input, repeat ? prior!.limits : const {}),
  );
}

Future<HelpAnswer?> _lookupQuestion(
  Ref ref,
  _TurnRoute route,
  AppHelp? prior,
  List<AppHelp> recent,
  Uint8List? singleImage,
  bool allowDirect,
  bool Function()? stillCurrent,
  void Function(HelpMiss)? onMiss,
  HelpTrace? trace,
) async {
  final hasImages = route.hasImages, withCanvas = route.withCanvas;
  final raw = route.raw;
  // A deictic question belongs to this attachment, never the previous
  // feature. A miss continues directly to the normal multimodal turn.
  if (hasImages && !withCanvas && isAttachmentExplanation(raw)) {
    if (singleImage == null) return null;
    return _screenshotHelp(ref, singleImage, raw, stillCurrent, trace, onMiss);
  }
  final normalized = route.normalized;
  final text = route.text;
  final manual = route.manual;
  final setting = route.setting;
  final explicit = route.explicit;
  final export = route.export;
  final metadataLookup = route.metadataLookup;
  final uiQuestion = route.question || route.layout;
  final toolboxOverview = _toolboxOverview(text);
  final chips =
      text.contains('芯片布局') ||
      RegExp('提示词.{0,12}(?:一颗一颗|一粒一粒|一块一块|一个个标签)').hasMatch(text);
  // Illustrated turns are read-only and cannot confirm an older instruction.
  switch (route.first) {
    case _Destination.create:
    case _Destination.chat:
      return null;
    case _Destination.clarify:
      return _answer('你想问提示词的芯片布局，还是其他页面的布局？我没有读取截图，可以补充页面或按钮名称。');
    default:
      break;
  }
  if (hasImages && !manual && _categoryQuestion(normalized)) {
    return _categoryAnswer(attachment: true);
  }
  if (_private.hasMatch(text) && !manual) {
    return _answer('我不能读取或修改账号凭据、密钥或密码，没有执行操作。');
  }
  final prefs = await ref.read(assistantSettingsProvider.future);
  if (!ref.mounted) return null;
  final task = _HelpIntent(
    text,
    uiQuestion ? _helpSurfaces(ref, prefs) : const {},
  );
  final asksOperation =
      uiQuestion ||
      task.reuse && RegExp('^(就是|是指|意思是|我说|我是说|我指|比如)').hasMatch(text);
  final key = _searchKey(normalized);
  final area = _pageFor(key);
  final location = _asksForLocation(text);
  final tool = _asksForTool(text);
  final explicitSetting =
      !manual &&
      (setting ||
          text.contains('设置') && !task.reuse && !route.layout ||
          area != null && location ||
          !route.layout &&
              RegExp('开关|默认|启用|停用|固定侧面|显示工具箱|隐藏工具箱').hasMatch(text));
  final pending = prior?.pending;
  final clarification =
      pending != null && pending.any((h) => h.startsWith('q:'));
  final priorHints = clarification ? null : pending;
  final mayContinue =
      priorHints != null &&
      !manual &&
      !explicitSetting &&
      !withCanvas &&
      !_draw.hasMatch(raw) &&
      text.length <= 48;
  final topics = prefs.helpManual && (!explicitSetting || tool)
      ? await manualTopics()
      : const <ManualTopic>[];
  if (!ref.mounted) return null;
  if (clarification && !manual && !explicitSetting && !withCanvas) {
    for (final prompt in [_layoutChoices, _importChoices]) {
      final id = prompt.resolve(pending, text);
      if (id == null) continue;
      final selected = _resolveTopic(topics, id);
      if (trace != null) {
        trace.intent = '澄清选择';
        trace.question = _safeForHelpMatching(raw) ? raw : trace.question;
      }
      if (selected != null) return _topicReply(ref, selected, prefs);
      return _answer(prefs.helpManual ? '没查到这一步的说明。' : '查阅使用手册的权限已关闭。');
    }
  }
  final found = _rankFeatures(
    text,
    topics,
    intent: task,
    hints: mayContinue && (_continuesFeature(text) || text.length <= 12)
        ? priorHints
        : const [],
  );
  final askAgain =
      task.need == _Need.overview &&
      prior?.featureId != null &&
      _unnamedPurpose.hasMatch(_withoutCourtesy(text));
  final best =
      found.confident ??
      (askAgain ? _resolveTopic(topics, prior?.featureId) : null);
  // These limits are explicitly documented, not inferred from an empty
  // search. Re-read the installed article just like any other local answer.
  if (best?.page == 'support-scope' &&
      !route.illustrated &&
      (manual || route.question || text.contains('plana')) &&
      !_draw.hasMatch(raw) &&
      !task.comparison &&
      !RegExp('以及|同时|还有|另外|并且').hasMatch(text)) {
    trace?.intent = '支持范围';
    return _topicReply(ref, best!, prefs);
  }
  final instruction =
      best?.operationId != null || task.reuse || task.convert || task.wordEdit;
  if (instruction && !asksOperation && !explicitSetting && !explicit) {
    return null;
  }
  final continuation =
      mayContinue &&
      (best != null ||
          RegExp('^(我是说|我说的是|我指的是|指的是|意思是|是指|就是想|具体是)').hasMatch(text) ||
          (_continuesFeature(text) || text.length <= 12) &&
              (_metadataSubject(text) ||
                  _topics.hasMatch(text) ||
                  found.hints.any(priorHints.contains)));
  final followFeature =
      prior?.featureId != null &&
      !explicitSetting &&
      !manual &&
      !task.editor &&
      !task.wordEdit &&
      !task.reuse &&
      (RegExp(
            '^(那|它|这个功能|这个工具|这项|还|也|有没有|可以|能否|能不能|支持|能|想问|有办法)',
          ).hasMatch(text) &&
          RegExp(
            '比较|对比|批量|比对|复制|支持|导入|导出|上传|本地|单张|使用|选择|参数|处理|位置|能用|步骤',
          ).hasMatch(text));
  final taskRequest = tool && RegExp('想要|我想|需要|寻找|找个|找一个|帮我找').hasMatch(text);
  // Settings and generation keep their own handlers. A single file operation
  // is different from deciding what future exports should contain.
  final file = RegExp(
    '已有|现有|原图|这张|单张|文件里|本地图片|已(?:经)?保存|图片里面|图片里|批量|多张|一批',
  ).hasMatch(text);
  final metadata =
      export &&
      !task.reuse &&
      !(best != null &&
          RegExp('(?:修改|重写|改写|编辑).*元数据.*(?:保存|导出)|对比|比较|比对').hasMatch(text) &&
          !explicitSetting) &&
      !tool &&
      !file &&
      RegExp('保存|导出|拖出|分享|下载|复制|设置|开关|策略|不带|保留|自定义').hasMatch(text);
  final feature =
      !metadata &&
          !explicitSetting &&
          (!chips || best?.operationId != null) &&
          !toolboxOverview &&
          (manual ||
              tool ||
              (best?.name.isNotEmpty ?? false) ||
              _question.hasMatch(raw))
      ? best
      : null;
  if (trace != null) {
    if (!route.illustrated && _safeForHelpMatching(raw)) trace.question = raw;
    trace.intent = manual
        ? '手册'
        : explicitSetting || metadata
        ? '设置'
        : continuation
        ? '补充查询'
        : tool || feature != null
        ? '功能'
        : '本机查询';
    trace.candidates = [
      for (final r in found.ranked.take(5)) '${r.topic.id} (${r.score})',
    ];
  }
  final referring =
      prior != null &&
      (prior.featureId != null ||
          prior.area != null ||
          prior.setting != null ||
          prior.choices.isNotEmpty) &&
      RegExp(
        '^那?(刚才那个|刚才的|上面那个|这个开关|这个选项|这项设置|这个功能|这个工具|这个页面|它的|它还|这里的|这页面|该选项|该设置)',
      ).hasMatch(text);
  final app = RegExp(
    'plana|本软件|这个软件|应用设置|软件设置',
    caseSensitive: false,
  ).hasMatch(raw);
  final explanation =
      prefs.helpManual &&
          !explicitSetting &&
          !metadata &&
          !toolboxOverview &&
          !route.explicit &&
          route.question
      ? _guideFor(task, topics, feature)
      : null;
  final destination = route.resolve(
    knownFeature:
        feature != null ||
        explanation != null ||
        toolboxOverview ||
        taskRequest,
    settingsPage: area != null && location,
    metadata: metadata,
    followUp: continuation || followFeature || referring && uiQuestion,
  );
  if (onMiss != null &&
      prefs.helpMode == AppHelpMode.aiFirst &&
      !route.illustrated &&
      !withCanvas &&
      _safeForHelpMatching(raw) &&
      (stillCurrent?.call() ?? true)) {
    final plan = _planHelpQuery(
      ref,
      prefs,
      route,
      destination,
      prior: prior,
      recent: recent,
      task: task,
      topics: topics,
      feature: feature,
      guide: explanation,
      settingQuery: explicitSetting || metadata,
      continuation: continuation || followFeature || referring,
      trace: trace,
    );
    if (plan != null) {
      onMiss(plan);
      // Only a queued turn whose selected account changed can surface this
      // without consulting the original model. Never claim a search ran.
      return _answer(
        '本次 AI 帮助查询未完成，请重试。',
        AppHelp(pending: found.hints.isEmpty ? null : found.hints),
      );
    }
  }
  if (prior != null &&
      !metadata &&
      (feature == null ||
          _continuesFeature(text) &&
              (askAgain || found.ranked.first.score < 220)) &&
      (prior.featureId == null ||
          !(task.wordEdit || task.reuse || task.editor || task.importImage)) &&
      !manual &&
      !explicit &&
      !withCanvas &&
      !_draw.hasMatch(raw)) {
    final reply = await _contextReply(
      ref,
      prior,
      text,
      prefs,
      helpCatalog(ref, read: prefs.helpRead),
    );
    if (reply != null) {
      trace?.intent = '连续追问';
      return reply;
    }
  }
  if (!manual && _categoryQuestion(normalized)) {
    return RegExp('收起|只折叠').hasMatch(text)
        ? _foldInstructions()
        : _categoryAnswer();
  }
  if (task.wordEdit &&
      asksOperation &&
      !explicitSetting &&
      feature == null &&
      !manual) {
    if (!prefs.helpManual) return _answer('查阅使用手册的权限已关闭。可在「$_permissions」中开启。');
    return _layoutChoices.ask();
  }
  if (task.importImage && asksOperation && feature == null && !manual) {
    if (!prefs.helpManual) return _answer('查阅使用手册的权限已关闭。可在「$_permissions」中开启。');
    return _importChoices.ask();
  }
  if (destination == _Destination.chat) return null;
  if (trace != null && !continuation) {
    trace.intent = switch (destination) {
      _Destination.preference => '设置查询',
      _Destination.change => '设置修改',
      _Destination.navigate => '查找入口',
      _ => switch (route.need) {
        _Need.overview => '功能用途',
        _Need.trouble => '排查问题',
        _Need.usage => '操作方法',
        _ => '功能查询',
      },
    };
  }

  final featureQuery =
      !explicitSetting &&
      !metadata &&
      (tool ||
          followFeature ||
          continuation ||
          feature != null ||
          referring && prior.featureId != null);
  void miss([_Guide? guide]) {
    if (onMiss == null ||
        !ref.mounted ||
        prefs.helpMode != AppHelpMode.localFirst ||
        route.illustrated ||
        !_safeForHelpMatching(raw) ||
        !(stillCurrent?.call() ?? true)) {
      return;
    }
    final settings =
        guide == null &&
        prefs.helpRead &&
        !manual &&
        !metadataLookup &&
        !featureQuery;
    if (!settings && !prefs.helpManual) return;
    onMiss(
      HelpMiss._(
        settings: settings,
        manual: prefs.helpManual,
        guide: guide,
        trace: trace,
        focus: [
          if ((referring || followFeature) && prefs.helpManual)
            if (_resolveTopic(topics, prior?.featureId) case final t?) t.id,
          if (continuation && prefs.helpManual)
            for (final hint in priorHints)
              if (_resolveTopic(topics, hint.substring(2)) case final t?) t.id,
          if (settings && referring) ...[
            if (prior.area case final a?) a.name,
            if (prior.setting case final id?) id.name,
            for (final c in prior.choices)
              if (c.setting != null) c.setting!.name,
          ],
        ],
      ),
    );
  }

  // Asking how the manual describes a switch is never an instruction to
  // change it, even if the quoted text contains an exact command.
  if (explanation != null) {
    return explanation.localAnswer(ref, prefs, () => miss(explanation));
  }
  if (feature != null) {
    final specific = feature.followUps.any(
      (cue) =>
          cue.length >= 3 && text.contains(cue) && feature.body.contains(cue),
    );
    return _topicReply(
      ref,
      feature,
      prefs,
      focus:
          (specific || task.comparison && text.contains('报告')) &&
              feature.operationId == null
          ? text
          : null,
      onMiss: miss,
    );
  }
  if (toolboxOverview) return _toolboxReply(ref, prefs);
  if (manual || metadataLookup) {
    return _manualReply(ref, _guideTopic(normalized), prefs, onMiss: miss);
  }
  if (chips &&
      !metadata &&
      !text.contains('文本分类') &&
      (task.layoutSwitch ||
          _guideTopic(normalized) == '芯片布局' ||
          !text.contains('芯片布局'))) {
    final info = await _manualReply(ref, '芯片布局', prefs, onMiss: miss);
    if (info.help.articles.isEmpty) return info;
    return (
      text: '芯片布局也叫标签视图。在创作页点「提示 / 排除」右侧的标签图标，在大屏编辑器点顶部的「芯片」。\n\n${info.text}',
      help: info.help,
    );
  }
  // A capability question mentioning the toolbox is not a request for
  // the similarly named navigation preference.
  if (featureQuery &&
      !RegExp(
        '(?:显示|隐藏|打开|开启|关闭|禁用|启用|关掉|找不到|没有)工具箱|工具箱(?:在哪|的?位置|不见|怎么关|怎么开|入口)',
      ).hasMatch(text)) {
    if (continuation && key.length <= 2 && prefs.helpManual) {
      miss();
      return _answer(
        '还没查到具体功能。可以补充一下想处理的对象。',
        AppHelp(missed: true, pending: priorHints),
      );
    }
    return _manualReply(
      ref,
      _guideTopic(normalized),
      prefs,
      onMiss: miss,
      navigation: true,
      withinPage: followFeature || referring && prior.featureId != null
          ? prior?.featureId?.split('#').first
          : null,
      pending: continuation && found.hints.isEmpty ? priorHints : found.hints,
    );
  }
  final rows = helpCatalog(ref, read: prefs.helpRead);
  if (area != null &&
      (location || setting || explicit || _action.hasMatch(text))) {
    return _pageAnswer(area, rows);
  }
  final matches = _matching(text, rows);
  if (trace != null &&
      (destination == _Destination.preference ||
          destination == _Destination.change)) {
    trace.candidates = [
      for (final r in _rankSettings(key, rows).take(5))
        '${r.row.id.name} (${r.score})',
    ];
  }
  if (metadata && !matches.any((r) => r.id == SettingId.saveMeta)) {
    matches.addAll(rows.where((r) => r.id == SettingId.saveMeta));
  }
  if (matches.any((r) => r.id == SettingId.textCategories) &&
      !text.contains('打开方式') &&
      !text.contains('独立窗口')) {
    matches.removeWhere((r) => r.id == SettingId.studioOpenMode);
  }
  final exact =
      matches.length == 1 &&
      _labels(matches.single).any(_compact(raw).contains);
  final related = prior?.area;
  if (matches.isEmpty &&
      key.length >= 2 &&
      (setting || explicit || location || related != null)) {
    final samePage = related == null
        ? const <_RankedSetting>[]
        : _rankSettings(key, rows, area: related);
    final ranked = samePage.isNotEmpty && samePage.first.score >= 65
        ? samePage
        : _rankSettings(key, rows);
    final group = rows.where((r) => _compact(r.group) == key).toList();
    if (group.length > 1) {
      return _choicesAnswer(
        group,
        area: group.first.area,
        prompt: '「${group.first.group}」里有多项设置，你想看哪一项？',
      );
    }
    if (ranked.isNotEmpty && ranked.first.score >= 65) {
      final high = ranked.first.score;
      matches.addAll(
        ranked
            .where((r) => r.score >= 65 && r.score >= high - 15)
            .map((r) => r.row),
      );
    }
  }
  if (matches.length > 1) return _choicesAnswer(matches);
  if (matches.isNotEmpty) {
    return _settingReply(
      ref,
      route.illustrated ? '' : raw,
      matches.first,
      prefs,
      allowDirect:
          allowDirect && !route.illustrated && exact && !explicit && !setting,
      stillCurrent: stillCurrent,
    );
  }
  if (setting ||
      explicit ||
      text.contains('设置') ||
      (_action.hasMatch(text) && app && !_question.hasMatch(raw))) {
    final term = key;
    if (term.length >= 2 && prefs.helpManual) {
      var empty = false;
      final info = await _manualReply(
        ref,
        term,
        prefs,
        navigation: true,
        onMiss: () => empty = true,
      );
      if (info.help.articles.isEmpty && !empty) return info;
      if (info.help.articles.isNotEmpty) {
        return (
          text: '我没查到对应的设置，没有修改。以下是手册中相关的内容。\n\n${info.text}',
          help: info.help,
        );
      }
    }
    if (term.length >= 2 && prefs.helpRead) miss();
    return _answer(
      '我没查到对应的设置，不知道它的当前状态，也没有改动。可以告诉我你想在哪个页面做什么。',
      const AppHelp(missed: true),
    );
  }
  if (!_question.hasMatch(raw) && !app && !continuation) return null;
  return _manualReply(
    ref,
    _guideTopic(normalized),
    prefs,
    onMiss: miss,
    navigation: location && !chips,
    pending: found.hints.isEmpty ? null : found.hints,
  );
}
