import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/features/assistant/subscription/agy_quota.dart';

void main() {
  test(
    'Pro labels the shared pool without leaking unrecognized CLI headings',
    () {
      final windows = parseAgyQuota('''### Quota
- **Gemini Models**
  - Weekly Limit Remaining: 97%
- **Claude and GPT Models**
  - Weekly Limit Remaining: 100%
- **private@example.com**
  - Weekly Limit Remaining: 23%''');
      expect(windows.map((w) => w.group), ['Gemini', 'Claude / GPT', '#3']);
      expect(windows[1].resetsAt, isNull);
      expect(windows.toString(), isNot(contains('private')));
    },
  );
  test(
    'the local CLI week is remaining quota, unrelated to session context',
    () {
      const text = '''### Session
- Context: 0 / 1048576 tokens (0%)
- Total tokens: 0

### Quota
- **Gemini Models**
  - Weekly Limit Remaining: 100% (resets 2027-01-06 10:47 CST)''';
      final limit = parseAgyQuota(text.replaceAll('\n', '\r\n')).single;
      expect(limit.period, AgyQuotaPeriod.weekly);
      expect(limit.group, 'Gemini');
      expect(limit.remaining, 100);
      expect(limit.resetsAt, DateTime(2027, 1, 6, 10, 47));
    },
  );

  test('separate pools, true zero, partial quota and explicit offsets', () {
    final limits = parseAgyQuota('''## Quota
- **Gemini Models**
  - 5-Hour Limit Remaining: 0% (resets 2027-01-06 10:47 +08:00)
  - Weekly Limit Remaining: 91.5% (resets 2027-01-06 02:47 UTC)
- **Claude Models**
  - Daily Limit Remaining: 15% (resets 2027-01-05 21:47 -0500)
  - **Monthly Limit Remaining: 72%**
### Session
- Weekly Limit Remaining: 10%''');
    expect(limits.map((limit) => limit.remaining), [0, 91.5, 15, 72]);
    expect(limits.map((limit) => limit.period), [
      AgyQuotaPeriod.fiveHours,
      AgyQuotaPeriod.weekly,
      AgyQuotaPeriod.daily,
      AgyQuotaPeriod.monthly,
    ]);
    expect(limits.map((limit) => limit.group), [
      'Gemini',
      'Gemini',
      'Claude',
      'Claude',
    ]);
    for (final limit in limits.take(3)) {
      expect(limit.resetsAt, DateTime.utc(2027, 1, 6, 2, 47));
    }
    expect(limits.last.resetsAt, isNull);
  });

  test('invalid dates do not hide valid quota or invent reset times', () {
    final limits = parseAgyQuota('''### Quota
- **untrusted@example.org**
- Weekly Limit Remaining: 31% (resets 2027-02-31 23:59 CST)
- Daily Limit Remaining: 11% (unknown)
- 5h Limit Remaining: 7% (resets 2027-02-10 19:50 +2560)''');
    expect(limits, hasLength(3));
    expect(limits.every((limit) => limit.resetsAt == null), true);
    expect(limits.toString(), isNot(contains('example.org')));
  });

  test('ignore unrelated, used, invalid and unknown formats', () {
    expect(
      parseAgyQuota('''### Session
- Context: 10 / 100 tokens (10%)
- Total tokens: 100
- Weekly Limit Remaining: 100%
### Quota
- Weekly Limit Used: 80%
- Daily Limit Remaining: 101%
- Weekly Limit Remaining: -1%
- Context: 30%
- Weekly Limit Remaining: 90% and other details
- Unexpected data'''),
      isEmpty,
    );
    expect(parseAgyQuota(''), isEmpty);
  });
}
