part of 'app_help.dart';

// Only match controls declared on public manual headings. Never interpret
// recognized text as a question, setting, navigation target or instruction.
final _screenPunctuation = RegExp(r'[^a-z0-9+\u4e00-\u9fff]+');
final _screenCount = RegExp(r'[0-9]+');
String _screenKey(String text) => text
    .toLowerCase()
    .replaceAll('l', 'i') // Windows OCR often reads uppercase I as lowercase L.
    .replaceAll(_screenPunctuation, '')
    .replaceAll(_screenCount, '#');

ManualTopic? _screenTopic(
  String text,
  List<ManualTopic> topics,
  HelpTrace? trace,
) {
  // Keep line boundaries so unrelated words cannot form a label. Windows
  // frequently separates individual Chinese characters with spaces.
  final lines = const LineSplitter()
      .convert(text)
      .take(512)
      .map(_screenKey)
      .where((s) => s.length >= 2 && s.length <= 48)
      .toSet();
  final matches = <ManualTopic>[];
  for (final topic in topics) {
    final screen = topic.screen;
    if (screen == null) continue;
    final labels = screen.controls
        .map((label) => _screenKey(label.replaceAll('{n}', '0')))
        .toSet();
    final evidence = <String>{};
    var hits = 0;
    var hasControl = false;
    for (final label in labels) {
      if (label.length < 2) continue;
      var found = false;
      for (final line in lines) {
        // A short tab can corroborate a longer control only if it stands alone.
        if (label.length == 2 ? line != label : !line.contains(label)) continue;
        evidence.add(line);
        found = true;
        // Require at least one standalone control, allowing for an icon
        // or count. Mentions in explanatory text are weak evidence.
        if (label.length >= 3 && line.length <= label.length + 2) {
          hasControl = true;
        }
      }
      if (found) hits++;
      if (hits >= 2 && evidence.length >= 2 && hasControl) {
        matches.add(topic);
        break;
      }
    }
  }
  trace?.candidates = matches.take(4).map((topic) => topic.id).toList();
  // A dialog may leave its parent visible. Never infer z-order from the
  // number of controls, or suppress an unrelated second feature.
  if (matches.length == 2) {
    final front = matches
        .where(
          (m) =>
              matches.any((other) => m != other && m.screen!.over == other.id),
        )
        .singleOrNull;
    if (front != null) return front;
  }
  return matches.singleOrNull;
}

Future<HelpAnswer?> _screenshotHelp(
  Ref ref,
  Uint8List bytes,
  String question,
  bool Function()? stillCurrent,
  HelpTrace? trace,
  void Function(HelpMiss)? onMiss,
) async {
  if (bytes.isEmpty || bytes.length > 32 * 1024 * 1024) return null;
  bool active() => ref.mounted && (stillCurrent?.call() ?? true);
  bool permitted() =>
      active() &&
      ref.read(assistantSettingsProvider).value?.helpManual == true &&
      imageChoiceKeyOf(ref.read(effectiveAssistantModelKeyProvider)) == null;

  late final AssistantSettings prefs;
  late final ManualTopic target;
  late final List<ManualTopic> topics;
  var stage = '读取偏好';
  try {
    // Never wait for an endpoint, account, library or second model call.
    final (settings, pinned) = await (
      ref.read(assistantSettingsProvider.future),
      ref.read(assistantModelPrefProvider.future),
    ).wait.timeout(const Duration(seconds: 1));
    if (!settings.helpManual ||
        imageChoiceKeyOf(pinned) != null ||
        !permitted()) {
      return null;
    }
    prefs = settings;
    trace?.intent = '截图查手册';
    stage = '识别控件';
    final text = await recognizeScreenshotText(
      bytes,
      smallControls: true,
    ).timeout(const Duration(seconds: 2));
    if (!permitted()) return null;
    if (text.trim().isEmpty) {
      trace?.screenStatus = '未识别到文字';
      return null;
    }
    stage = '读取手册目录';
    topics = await manualTopics().timeout(const Duration(seconds: 1));
    if (!permitted()) return null;
    final match = _screenTopic(text, topics, trace);
    if (match == null) {
      if (trace != null) {
        trace.screenStatus = trace.candidates.isEmpty ? '控件证据不足' : '多个界面无法区分';
      }
      return null;
    }
    target = match;
  } catch (error) {
    // No OCR language/plugin, unsupported file, busy worker or timeout:
    // leave the original attachment and question to the regular model.
    if (active()) {
      trace?.intent = '截图查手册';
      trace?.screenStatus = stage + (error is TimeoutException ? '超时' : '失败');
    }
    return null;
  }

  final screen = target.screen!;
  trace?.screenStatus = '已定位界面';
  final need = _needFor(question);
  final overview =
      screen.overview && need != _Need.usage && need != _Need.location;
  final lead = overview
      ? topics.where((t) => t.id == target.page).singleOrNull
      : null;
  // Once identified, a missing/edited article must stay on the local path.
  // Keep the specific heading for the card and subsequent follow-ups.
  final reply = await _Guide(target, [lead ?? target])
      .localAnswer(ref, prefs)
      .timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          trace?.screenStatus = '读取手册正文超时';
          return _answer(helpUnavailable);
        },
      );
  if (!active()) return reply;
  if (reply.help.articles.isEmpty) {
    if (trace?.screenStatus == '已定位界面') trace?.screenStatus = '未查到手册正文';
    return reply;
  }
  trace?.screenStatus = '已查到手册正文';
  // Only the recognized, public entry identifies this attachment. No OCR
  // output, image bytes, previous topic or live settings enter the request.
  if (prefs.helpMode == AppHelpMode.aiFirst &&
      permitted() &&
      _safeForHelpMatching(question)) {
    onMiss?.call(
      HelpMiss._(
        settings: false,
        manual: true,
        agent: _AgentQuery(screen: target),
        trace: trace,
      ),
    );
  }
  return _answer('截图里是「${screen.name}」。\n${reply.text}', reply.help);
}
