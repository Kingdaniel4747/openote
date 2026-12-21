// Renewal schedule of a flow: daily, weekly or monthly at a time of day, in
// the device's time zone (Dart has no zone database without a package). The
// zone name is only stored for display. The UTC offset is injectable so
// tests can check clock changes deterministically.

enum FlowFrequency { daily, weekly, monthly }

class FlowSchedule {
  const FlowSchedule(
      {required this.frequency,
      required this.time,
      required this.day,
      required this.timeZone});

  final FlowFrequency frequency;

  /// "HH:mm", 24 h.
  final String time;

  /// Weekly: 1 = Monday .. 7 = Sunday. Monthly: 1..31. Daily: unused.
  final int day;

  /// Name of the device zone when saved (display only).
  final String timeZone;

  Map<String, Object?> toJson() => {
        'frequency': frequency.name,
        'time': time,
        'day': day,
        'timezone': timeZone,
      };

  FlowSchedule copyWith(
          {FlowFrequency? frequency, String? time, int? day, String? timeZone}) =>
      FlowSchedule(
          frequency: frequency ?? this.frequency,
          time: time ?? this.time,
          day: day ?? this.day,
          timeZone: timeZone ?? this.timeZone);

  /// Null when [json] is not a valid schedule.
  static FlowSchedule? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final freq =
        FlowFrequency.values.where((f) => f.name == json['frequency']).firstOrNull;
    final time = json['time'], day = json['day'];
    if (freq == null ||
        time is! String ||
        !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time) ||
        day is! int ||
        day < 1 ||
        day > (freq == FlowFrequency.weekly ? 7 : 31)) {
      return null;
    }
    final zone = json['timezone'];
    return FlowSchedule(
        frequency: freq,
        time: time,
        day: day,
        timeZone: zone is String ? zone : '');
  }
}

/// UTC offset of the device zone in minutes at [utcMs].
int deviceOffsetMinutes(int utcMs) =>
    DateTime.fromMillisecondsSinceEpoch(utcMs).timeZoneOffset.inMinutes;

/// The first run strictly after [after] (ms since epoch), or null when none
/// is found within a year. A day-of-month beyond the month's end means its
/// last day; a wall time that does not exist (clocks forward) is skipped; a
/// repeated one (clocks back) counts at its first occurrence only.
int? nextRun(FlowSchedule plan, int after,
    {int Function(int utcMs) offsetAt = deviceOffsetMinutes}) {
  final parts = plan.time.split(':');
  final hour = int.parse(parts[0]), minute = int.parse(parts[1]);
  final start = DateTime.fromMillisecondsSinceEpoch(
      after + offsetAt(after) * 60000,
      isUtc: true);
  const dayMs = 86400000;
  for (var n = 0; n < 370; n++) {
    final date = DateTime.utc(start.year, start.month, start.day + n);
    if (plan.frequency == FlowFrequency.weekly && date.weekday != plan.day) {
      continue;
    }
    if (plan.frequency == FlowFrequency.monthly) {
      final last = DateTime.utc(date.year, date.month + 1, 0).day;
      if (date.day != (plan.day < last ? plan.day : last)) continue;
    }
    // The wall time as if it were UTC; the real instant is wall − offset.
    final wall = DateTime.utc(date.year, date.month, date.day, hour, minute)
        .millisecondsSinceEpoch;
    int? first;
    for (final off in {offsetAt(wall - dayMs), offsetAt(wall), offsetAt(wall + dayMs)}) {
      final t = wall - off * 60000;
      if (offsetAt(t) == off && (first == null || t < first)) first = t;
    }
    if (first != null && first > after) return first;
  }
  return null;
}
