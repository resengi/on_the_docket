import 'package:timezone/timezone.dart' as tz;

import '../../data/models/occurrence_state.dart';
import 'date_utils.dart';

/// Clock-to-instant arithmetic for one IANA zone: a definition stores a clock
/// time and a zone; each occurrence's instant is derived here and rendered in
/// whatever zone a surface asks for.
///
/// Pure Dart over the `timezone` package; no clock reads. The zone database
/// is loaded once at start-up by `NotificationService`.
abstract final class ZoneClock {
  /// The most calendar days a carry between two zones can move a clock: offsets
  /// run from twelve hours behind UTC to fourteen ahead, so two zones can
  /// differ by more than a day (11:30 PM in Pago Pago is two days later in
  /// Kiritimati). A window widened by this many days on each side holds every
  /// carried occurrence.
  static const int maxDayShift = 2;

  /// The instant (UTC) at [minutesFromMidnight] of [day]'s clock in [zone]
  /// — the device's zone for a floating clock (null); minutes may exceed
  /// a day (an end total). On a spring-forward day a clock that does not
  /// exist moves forward by the length of the gap (2:30 on a day that skips
  /// from 2:00 to 3:00 is 3:30); on a fall-back day a clock that exists
  /// twice is taken once, the first.
  static DateTime instantOf(
    String? zone,
    DateTime day,
    int minutesFromMidnight,
  ) {
    final location = tz.getLocation(zone ?? AppDateUtils.deviceZone);
    final d = AppDateUtils.addDays(
      AppDateUtils.normalizeDate(day),
      minutesFromMidnight ~/ minutesPerDay,
    );
    final clock = minutesFromMidnight % minutesPerDay;
    final first = tz.TZDateTime(
      location,
      d.year,
      d.month,
      d.day,
      clock ~/ 60,
      clock % 60,
    );
    // A fall-back fold: the same clock also exists under the offset in
    // force a day earlier; that earlier instant is the one taken.
    final wall = DateTime.utc(d.year, d.month, d.day, clock ~/ 60, clock % 60);
    final earlierOffset = location
        .timeZone(first.millisecondsSinceEpoch - Duration.millisecondsPerDay)
        .offset
        .inMilliseconds;
    if (earlierOffset != first.timeZoneOffset.inMilliseconds) {
      final candidate = wall.millisecondsSinceEpoch - earlierOffset;
      if (candidate < first.millisecondsSinceEpoch &&
          location.timeZone(candidate).offset.inMilliseconds == earlierOffset) {
        return DateTime.fromMillisecondsSinceEpoch(candidate, isUtc: true);
      }
    }
    return first.toUtc();
  }

  /// The zone's city as people say it: "America/New_York" → "New York".
  static String displayName(String zone) =>
      zone.split('/').last.replaceAll('_', ' ');

  /// [instant] as a calendar day and clock in [zone].
  static ({DateTime day, int minutes}) localOf(DateTime instant, String zone) {
    final local = tz.TZDateTime.from(instant, tz.getLocation(zone));
    return (
      day: DateTime(local.year, local.month, local.day),
      minutes: local.minutesSinceMidnight,
    );
  }
}
