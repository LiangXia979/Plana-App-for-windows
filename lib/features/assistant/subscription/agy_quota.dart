import 'dart:convert';

enum AgyQuotaPeriod { fiveHours, daily, weekly, monthly }

typedef AgyQuotaWindow = ({
  AgyQuotaPeriod period,
  double remaining,
  DateTime? resetsAt,
  String group,
});

final _heading = RegExp(r'^#{1,6}\s+(.+)$');
final _pool = RegExp(r'^(?:[-*•]\s*)?\*\*([^*%]+)\*\*:?\s*$');
final _limit = RegExp(
  r'^(5[- ]?hours?|5h|daily|weekly|monthly)\s+(?:limit\s+)?remaining\s*:\s*'
  r'(\d{1,3}(?:\.\d+)?)\s*%(?:\s*\(([^)]*)\))?$',
  caseSensitive: false,
);
final _reset = RegExp(
  r'^resets?\s+(?:at\s+)?(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2}))?'
  r'\s*(?:(UTC|GMT|Z)?([+-]\d{2}:?\d{2})?|[A-Z]{2,5})$',
  caseSensitive: false,
);

DateTime? _parseReset(String? text) {
  if (text == null) return null;
  final match = _reset.firstMatch(text.trim());
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final hour = int.parse(match[4]!);
  final minute = int.parse(match[5]!);
  final second = int.parse(match[6] ?? '0');
  // The local CLI prints local wall time with an abbreviation (e.g. CST).
  // Preserve that time unless an explicit UTC or numeric offset was supplied.
  final offset = match[8];
  final date = match[7] == null && offset == null
      ? DateTime(year, month, day, hour, minute, second)
      : DateTime.utc(year, month, day, hour, minute, second);
  if (date.month != month ||
      date.day != day ||
      date.hour != hour ||
      date.minute != minute ||
      date.second != second) {
    return null;
  }
  if (offset == null) return date;
  final hours = int.parse(offset.substring(1, 3));
  final minutes = int.parse(offset.substring(offset.length - 2));
  if (hours > 23 || minutes > 59) return null;
  final difference = Duration(hours: hours, minutes: minutes);
  return offset.startsWith('-')
      ? date.add(difference)
      : date.subtract(difference);
}

/// Extract only recognized remaining limits. Never display arbitrary CLI text,
/// session context utilization, token counts or unknown account labels.
List<AgyQuotaWindow> parseAgyQuota(String text) {
  final windows = <AgyQuotaWindow>[];
  var inQuota = false;
  var group = '';
  var groupIndex = 0;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      inQuota = heading[1]!.toLowerCase() == 'quota';
      continue;
    }
    if (!inQuota) continue;
    final pool = _pool.firstMatch(line);
    if (pool != null) {
      groupIndex++;
      group = switch (pool[1]!.trim().toLowerCase()) {
        'gemini models' || 'gemini' => 'Gemini',
        'claude and gpt models' ||
        'claude & gpt models' ||
        'claude and gpt' ||
        'claude & gpt' => 'Claude / GPT',
        'claude models' || 'claude' => 'Claude',
        'gpt models' || 'gpt' => 'GPT',
        _ => '#$groupIndex',
      };
      continue;
    }
    final limit = _limit.firstMatch(
      line.replaceFirst(RegExp(r'^[-*•]\s+'), '').replaceAll('**', ''),
    );
    if (limit == null) continue;
    final remaining = double.parse(limit[2]!);
    if (remaining > 100) continue;
    final period = switch (limit[1]!.toLowerCase()) {
      'weekly' => AgyQuotaPeriod.weekly,
      'daily' => AgyQuotaPeriod.daily,
      'monthly' => AgyQuotaPeriod.monthly,
      _ => AgyQuotaPeriod.fiveHours,
    };
    windows.add((
      period: period,
      remaining: remaining,
      resetsAt: _parseReset(limit[3]),
      group: group,
    ));
  }
  return windows;
}
