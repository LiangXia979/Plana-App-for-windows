part of 'app_help.dart';

// A feature name can identify the right chapter without answering the question.
// Keep the selected page/step for navigation, even when the answer is drawn
// from its overview. No model response can supply a target or a setting value.
class _Guide {
  const _Guide(this.target, this.sources);
  final ManualTopic target;
  final List<ManualTopic> sources;
  ManualTopic get lead => sources.first;

  AppHelp citation(AppHelp cited, {bool organized = false}) {
    final topic = cited.topicId == target.page ? target : null;
    return AppHelp(
      feature: topic == null ? cited.feature : HelpFeature.of(topic),
      topicId: topic?.id ?? cited.topicId,
      topicLabel: topic?.displayName ?? cited.topicLabel,
      topicHeading: topic?.operationId == null
          ? cited.topicHeading
          : topic?.anchor,
      articles: cited.articles,
      matched: organized || cited.matched,
      organized: organized,
    );
  }

  Future<HelpAnswer> localAnswer(
    Ref ref,
    AssistantSettings prefs, [
    void Function()? offer,
  ]) async {
    final verified = await _topicReply(ref, lead, prefs);
    if (verified.help.articles.isEmpty) return verified;
    final local = (text: verified.text, help: citation(verified.help));
    if (offer == null) return local;
    // An edited step, missing source or incomplete local index is authoritative.
    final public = await publicManualExcerpt(lead);
    if (ref.mounted &&
        verified.text ==
            _topicAnswer(lead, (
              id: lead.page,
              title: lead.title,
              quote: public,
            ), lead.label)) {
      offer();
    }
    return local;
  }
}

// A short question often splits the object and the action across a title and
// its summary. Require both parts of the query, plus a unique public article.
// Only explicit evidence in that article can supply the steps.
ManualTopic? _namedGuide(_HelpIntent goal, List<ManualTopic> all) {
  final key = _searchKey(
    goal.text,
  ).replaceAll(RegExp('有什么用|有啥用|能做什么|用来干什么|用途|怎么用|如何使用|是什么|有何用|干嘛|具体|请教'), '');
  if (key.length < 3 || key.length > 32) return null;
  bool matches(ManualTopic t) {
    if (t.anchor.isNotEmpty || !goal.verifies(t)) return false;
    final title = _indexText(t.title);
    if (title.contains(key)) return true;
    final intro = _indexText(t.summary);
    for (var i = 2; i <= key.length - 2; i++) {
      final left = key.substring(0, i), right = key.substring(i);
      if (left.length >= 3 && title.contains(left) && intro.contains(right) ||
          right.length >= 3 && title.contains(right) && intro.contains(left)) {
        return true;
      }
    }
    return false;
  }

  final page = all.where(matches).singleOrNull;
  if (page == null) return null;
  final sections = all.where(
    (t) =>
        t.page == page.page &&
        t.anchor.isNotEmpty &&
        t.operationId == null &&
        goal.verifies(t),
  );
  final pairs = _pairs(key);
  var high = 0;
  ManualTopic? best;
  for (final t in sections) {
    final title = _indexText(t.label);
    final score =
        pairs.where(title.contains).length * 4 +
        pairs.where(t.body.contains).length;
    if (score > high) {
      high = score;
      best = t;
    }
  }
  return best ??
      sections.where((t) => t.primary).firstOrNull ??
      (goal.need == _Need.overview ? page : null);
}

_Guide? _guideFor(
  _HelpIntent goal,
  List<ManualTopic> topics,
  ManualTopic? match,
) {
  final need = goal.need;
  if (need == _Need.location || need == _Need.other) return null;
  // Deliberate fast paths: a named operation with its own documented answer,
  // or an exact action on a known object. Comparing two files is an operation.
  if (match != null &&
      (match.purposes.contains(need.name) ||
          need == _Need.overview &&
              goal.image &&
              goal.text.contains('区别') &&
              RegExp('两张|两幅|两个|这俩|这两|两份').hasMatch(goal.text) ||
          need == _Need.usage &&
              !_needsExplanation(goal, match) &&
              (match.operationId != null ||
                  match.name.isNotEmpty &&
                      !RegExp(
                        '怎么用|如何使用|怎么操作|使用方法|怎样使用',
                      ).hasMatch(goal.text)))) {
    return null;
  }
  final target = match ?? _namedGuide(goal, topics);
  if (target == null || !goal.verifies(target)) return null;
  final root = topics.where((t) => t.id == target.page).firstOrNull;
  if (root == null) return null;
  final overview = need == _Need.overview && root.summary.isNotEmpty;
  final evidence = _articleEvidence(target, topics, goal);
  return _Guide(
    target,
    {
      if (overview) root,
      target,
      if (!overview && goal.verifies(root)) root,
      ...evidence,
    }.take(4).toList(),
  );
}
