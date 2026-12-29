import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Session-only diagnostics. No disk logging, provider payloads or model text.
final helpTraceProvider = NotifierProvider<HelpTraceLog, List<String>?>(
  HelpTraceLog.new,
);

class HelpTraceLog extends Notifier<List<String>?> {
  int _generation = 0;

  @override
  List<String>? build() => null;

  void enable(bool value) {
    _generation++;
    state = value ? const [] : null;
  }

  HelpTrace? start() => state == null ? null : HelpTrace._(_generation);

  void record(HelpTrace trace, String result) {
    final items = state;
    if (items == null || trace._generation != _generation) return;
    final now = DateTime.now().toString().substring(11, 19);
    final row = [
      '$now  ${trace.intent}',
      trace.question,
      if (trace.candidates.isNotEmpty) '候选  ${trace.candidates.join("，")}',
      if (trace.screenStatus case final status?) '本机识别  $status',
      if (trace.screenStatus == null || trace.calls > 0)
        trace.calls == 0 ? '未调用 AI' : 'AI 查询 ${trace.calls} 次  ${trace.method}',
      if (trace.retried) '已在本轮预算内重试一次',
      '结果  $result',
    ].join('\n');
    state = List.unmodifiable([row, ...items.take(19)]);
  }
}

class HelpTrace {
  HelpTrace._(this._generation);
  final int _generation;
  String question = '已隐藏问题内容';
  String intent = '本机查询';
  String? screenStatus;
  List<String> candidates = const [];
  int calls = 0;
  bool retried = false;
  String method = '';
}
