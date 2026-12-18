import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/constants/app_constants.dart';

/// Centralized date utility methods.
abstract final class AppDateUtils {
  /// The one wall-clock read under `lib`: a static that defaults to the system
  /// clock. Every day, stamp and tick derives from it; a test assigns it to
  /// drive a chosen instant and restores it after.
  static DateTime Function() now = DateTime.now;

  /// The calendar day now, normalized.
  static DateTime get today => normalizeDate(now());

  /// The device's IANA zone, as `NotificationService` set it at start-up
  /// (UTC when the platform gives none). Every surface renders in it.
  static String get deviceZone => tz.local.name;

  /// Whether [name] is a zone the time-zone database knows. The database
  /// is loaded at start-up; asking before that is a programming error.
  static bool isKnownZone(String name) {
    if (!tz.timeZoneDatabase.isInitialized) {
      throw StateError('the time-zone database is not initialised');
    }
    return tz.timeZoneDatabase.locations.containsKey(name);
  }

  /// The widest range a first-party date picker offers: today ±
  /// [AppConstants.datePickerYearsFromToday] years; a picker may narrow it.
  /// A UI bound only.
  static ({DateTime first, DateTime last}) pickerBounds() {
    final day = today;
    return (
      first: DateTime(
        day.year - AppConstants.datePickerYearsFromToday,
        day.month,
        day.day,
      ),
      last: DateTime(
        day.year + AppConstants.datePickerYearsFromToday,
        day.month,
        day.day,
      ),
    );
  }

  static DateTime normalizeDate(DateTime date) {
    return DateTime(date.year, date.month, date.day);
  }

  /// The calendar day of [date] as `yyyy-mm-dd`: the one text form of a
  /// day, used by composite keys, the database and the backup file.
  static String formatDay(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// The local midnight named by a `yyyy-mm-dd` string from [formatDay]: the
  /// day whose [formatDay] is [text]. Throws [FormatException] for any other
  /// text, a day that overflows its month included.
  static DateTime parseDay(String text) {
    final parts = text.split('-').map(int.tryParse).toList();
    if (parts.length == 3 && !parts.contains(null)) {
      final day = DateTime(parts[0]!, parts[1]!, parts[2]!);
      if (formatDay(day) == text) {
        return day;
      }
    }
    throw FormatException('not a yyyy-mm-dd calendar day', text);
  }

  static bool isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  /// Adds [days] calendar days ([days] may be negative).
  ///
  /// DST-safe replacement for `add(Duration(days: n))`, which adds exact
  /// 24-hour spans and therefore drifts off midnight when the span crosses
  /// a daylight-saving transition (e.g. local midnight + 24h can land at
  /// 01:00 the next day, or 23:00 the *same* day). Calendar arithmetic
  /// keeps a normalized (midnight) input normalized, which the app relies
  /// on for map keys and date equality.
  static DateTime addDays(DateTime date, int days) {
    return DateTime(date.year, date.month, date.day + days);
  }

  /// Whole calendar days from [from] to [to] (positive when [to] is later,
  /// negative when earlier; 0 for the same calendar day).
  ///
  /// DST-safe replacement for `to.difference(from).inDays`, which truncates
  /// to N−1 when the span crosses a spring-forward transition (the real
  /// elapsed time is N days minus one hour). Both endpoints are reduced to
  /// their calendar date in UTC, where every day is exactly 24 hours.
  static int daysBetween(DateTime from, DateTime to) {
    return DateTime.utc(
      to.year,
      to.month,
      to.day,
    ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
  }

  static String formatFullDate(DateTime date) {
    return DateFormat('EEEE, MMMM d, y').format(date);
  }

  /// "Sep 15" in the current year, "Sep 15, 2027" in another.
  static String formatShortDate(DateTime date) => date.year == today.year
      ? DateFormat('MMM d').format(date)
      : formatDateWithYear(date);

  /// "from Sep 16", "until Oct 3", "Sep 16" or "Sep 16 – Oct 3": the days a
  /// range covers, each with its year when it is not this year; null for no
  /// range at all. The review's rows, the pause editor and the count tooltip
  /// describe their ranges with it.
  static String? describeInterval(DateTime? from, DateTime? until) =>
      switch ((from, until)) {
        (null, null) => null,
        (null, final u?) => 'until ${formatShortDate(u)}',
        (final f?, null) => 'from ${formatShortDate(f)}',
        (final f?, final u?) =>
          f == u
              ? formatShortDate(f)
              : '${formatShortDate(f)} – ${formatShortDate(u)}',
      };

  /// "Wed, Oct 14" in the current year, "Wed, Oct 14, 2027" in another.
  static String formatWeekdayDate(DateTime date) => date.year == today.year
      ? DateFormat('EEE, MMM d').format(date)
      : DateFormat('EEE, MMM d, y').format(date);

  /// "Sep 15, 2026".
  static String formatDateWithYear(DateTime date) =>
      DateFormat('MMM d, y').format(date);

  /// A clock in 0–1440; 1440 is the midnight that closes the day and
  /// prints as "12:00 AM" (an end at midnight belongs to its day).
  static String formatTime(int minutesSinceMidnight) {
    final hour = minutesSinceMidnight ~/ 60 % 24;
    final minute = minutesSinceMidnight % 60;
    final h = hour % 12 == 0 ? 12 : hour % 12;
    final m = minute.toString().padLeft(2, '0');
    final p = hour < 12 ? 'AM' : 'PM';
    return '$h:$m $p';
  }

  static const List<String> months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
}

/// A date-time's wall clock as minutes since midnight, the form a timing's
/// clock and [AppDateUtils.formatTime] take; seconds are dropped.
extension MinutesSinceMidnight on DateTime {
  int get minutesSinceMidnight => hour * 60 + minute;
}
