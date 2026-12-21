import 'package:flutter_test/flutter_test.dart';
import 'package:openote/flashcards/flow_schedule.dart';

/// Europe/Berlin without tz data: +1 h, +2 h from the last Sunday of March
/// 01:00 UTC to the last Sunday of October 01:00 UTC.
int berlin(int utcMs) {
  final t = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true);
  int lastSunday(int month) {
    var d = DateTime.utc(t.year, month + 1, 0, 1);
    while (d.weekday != DateTime.sunday) {
      d = d.subtract(const Duration(days: 1));
    }
    return d.millisecondsSinceEpoch;
  }

  return utcMs >= lastSunday(3) && utcMs < lastSunday(10) ? 120 : 60;
}

int utc(String iso) => DateTime.parse(iso).millisecondsSinceEpoch;
String iso(int? ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms!, isUtc: true).toIso8601String();

FlowSchedule plan(FlowFrequency f, String time, [int day = 1]) =>
    FlowSchedule(frequency: f, time: time, day: day, timeZone: 'CET');

void main() {
  test('monthly on the 31st falls on the last day of February', () {
    final next = nextRun(plan(FlowFrequency.monthly, '10:00', 31),
        utc('2026-01-31T10:00Z'), offsetAt: berlin);
    expect(iso(next), '2026-02-28T09:00:00.000Z');
  });

  test('a time that does not exist (clocks forward) is skipped', () {
    final next = nextRun(plan(FlowFrequency.daily, '02:30'),
        utc('2026-03-28T03:00Z'), offsetAt: berlin);
    expect(iso(next), '2026-03-30T00:30:00.000Z');
  });

  test('a repeated time (clocks back) runs at its first occurrence only', () {
    final next = nextRun(plan(FlowFrequency.daily, '02:30'),
        utc('2026-10-25T00:45Z'), offsetAt: berlin);
    expect(iso(next), '2026-10-26T01:30:00.000Z');
    // before the first occurrence the first one is taken
    expect(
        iso(nextRun(plan(FlowFrequency.daily, '02:30'), utc('2026-10-24T22:00Z'),
            offsetAt: berlin)),
        '2026-10-25T00:30:00.000Z');
  });

  test('weekly: the chosen weekday, Monday = 1 .. Sunday = 7', () {
    // 2026-12-07 is a Monday; 12:00 Berlin = 11:00Z
    expect(
        iso(nextRun(plan(FlowFrequency.weekly, '12:00', 3),
            utc('2026-12-07T10:00Z'), offsetAt: berlin)),
        '2026-12-09T11:00:00.000Z');
    expect(
        iso(nextRun(plan(FlowFrequency.weekly, '12:00', 1),
            utc('2026-12-07T10:00Z'), offsetAt: berlin)),
        '2026-12-07T11:00:00.000Z');
    expect(
        iso(nextRun(plan(FlowFrequency.weekly, '12:00', 1),
            utc('2026-12-07T11:00Z'), offsetAt: berlin)),
        '2026-12-14T11:00:00.000Z');
  });

  test('daily: today if still ahead, else tomorrow; always after `after`', () {
    expect(
        iso(nextRun(plan(FlowFrequency.daily, '12:00'), utc('2026-12-07T10:00Z'),
            offsetAt: berlin)),
        '2026-12-07T11:00:00.000Z');
    final after = utc('2026-12-07T11:00Z');
    expect(nextRun(plan(FlowFrequency.daily, '12:00'), after, offsetAt: berlin)!,
        greaterThan(after));
  });

  test('monthly: the 30th in a 31-day month, the 29th in a leap February', () {
    expect(
        iso(nextRun(plan(FlowFrequency.monthly, '12:00', 29),
            utc('2028-02-01T00:00Z'), offsetAt: berlin)),
        '2028-02-29T11:00:00.000Z');
    expect(
        iso(nextRun(plan(FlowFrequency.monthly, '12:00', 29),
            utc('2027-02-01T00:00Z'), offsetAt: berlin)),
        '2027-02-28T11:00:00.000Z');
  });

  test('the device zone works without an injected offset', () {
    final after = DateTime(2026, 12, 7, 10).millisecondsSinceEpoch;
    final next = nextRun(plan(FlowFrequency.daily, '12:00'), after)!;
    final local = DateTime.fromMillisecondsSinceEpoch(next);
    expect([local.hour, local.minute], [12, 0]);
    expect(next, greaterThan(after));
  });

  group('FlowSchedule.fromJson / validation', () {
    test('round trips', () {
      final p = plan(FlowFrequency.weekly, '07:05', 5);
      final back = FlowSchedule.tryFromJson(p.toJson())!;
      expect([back.frequency, back.time, back.day, back.timeZone],
          [FlowFrequency.weekly, '07:05', 5, 'CET']);
    });

    test('bad time, bad day, bad frequency are refused', () {
      expect(FlowSchedule.tryFromJson({'frequency': 'daily', 'time': '25:00', 'day': 1}),
          isNull);
      expect(FlowSchedule.tryFromJson({'frequency': 'weekly', 'time': '10:00', 'day': 8}),
          isNull);
      expect(FlowSchedule.tryFromJson({'frequency': 'monthly', 'time': '10:00', 'day': 32}),
          isNull);
      expect(FlowSchedule.tryFromJson({'frequency': 'hourly', 'time': '10:00', 'day': 1}),
          isNull);
      expect(FlowSchedule.tryFromJson(null), isNull);
    });
  });
}
