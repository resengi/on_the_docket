import '../../core/constants/app_constants.dart';
import '../../core/constants/app_strings.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/zone_clock.dart';
import '../json_reader.dart';
import 'occurrence_state.dart';

/// A reminder policy on a definition. Every clock a reminder carries is a clock
/// in a zone, or a floating clock with no zone: its instant comes from the same
/// clock-plus-zone arithmetic as a timed placement, so an 8:00 AM New York
/// reminder fires at 5:00 AM in Los Angeles, and a floating 8:00 AM fires at
/// 8:00 wherever the phone is.
///
/// - [RelativeReminder] — N minutes before a timed occurrence's instant.
/// - [DayOfReminder] — a clock in a zone on the occurrence's day, or N
///   days before it.
/// - [AbsoluteReminder] — a clock in a zone on one fixed date; a
///   definition-level reminder that fires once.
sealed class Reminder {
  const Reminder();

  /// [path] names the reminder in a problem (`reminders[1]`); a clock or a
  /// count out of range is a problem under it.
  factory Reminder.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => JsonReader.guarded(
    path,
    () => switch (JsonReader.string(json, 'type', path)) {
      'relative' => RelativeReminder(
        minutesBefore: JsonReader.integer(json, 'minutesBefore', path),
      ),
      'absolute' => AbsoluteReminder(
        date: JsonReader.date(json, 'date', path),
        timeOfDayMinutes: JsonReader.integer(json, 'timeOfDayMinutes', path),
        zone: OccurrenceTiming.readZone(json, path),
      ),
      'dayOf' => DayOfReminder(
        timeOfDayMinutes: JsonReader.integer(json, 'timeOfDayMinutes', path),
        daysBefore: JsonReader.optionalInteger(json, 'daysBefore', path) ?? 0,
        zone: OccurrenceTiming.readZone(json, path),
      ),
      _ => throw FormatException(
        '${JsonReader.at(path, 'type')}: must be relative, absolute or dayOf',
      ),
    },
  );

  /// [minutes] as a clock on a day, 0–1439, as a timed placement's start is
  /// checked.
  static int _clock(int minutes) {
    if (minutes < 0 || minutes >= minutesPerDay) {
      throw ArgumentError.value(minutes, 'timeOfDayMinutes', 'must be 0-1439');
    }
    return minutes;
  }

  static int _count(int value, String name) {
    if (value < 0) {
      throw ArgumentError.value(value, name, 'must be >= 0');
    }
    return value;
  }

  /// The chip text: "30 min", "At 8:00 PM", "1 day before at 8:00 PM",
  /// "Mar 15, 9:00 AM".
  String get label;

  /// [reminders] following a timed [timing]: every clock reminder takes the
  /// timing's zone, or floats with it. Under an all-day timing each reminder
  /// keeps its own zone or floating state.
  static List<Reminder> following(
    List<Reminder> reminders,
    OccurrenceTiming timing,
  ) => switch (timing) {
    TimedTiming(:final zone) => [
      for (final r in reminders)
        switch (r) {
          DayOfReminder d => d.withZone(zone),
          AbsoluteReminder a => a.withZone(zone),
          RelativeReminder() => r,
        },
    ],
    AllDayTiming() => reminders,
  };

  Map<String, dynamic> toJson();

  /// Element-wise equality of two reminder lists, in order.
  static bool sameList(List<Reminder> a, List<Reminder> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  /// Formats a relative minutes value: a preset's name, else "45 min",
  /// "2 hours", "1h 30m", "2 days" or "1d 2h 30m".
  static String relativeLabel(int minutes) {
    final preset = AppConstants.reminderChoices[minutes];
    if (preset != null) {
      return preset;
    }
    if (minutes < 60) {
      return '$minutes min';
    }
    if (minutes < 1440) {
      final hours = minutes ~/ 60;
      final remaining = minutes % 60;
      if (remaining == 0) {
        return AppStrings.plural(hours, 'hour');
      }
      return '${hours}h ${remaining}m';
    }
    final days = minutes ~/ 1440;
    final hours = minutes % 1440 ~/ 60;
    final remaining = minutes % 60;
    if (hours == 0 && remaining == 0) {
      return AppStrings.plural(days, 'day');
    }
    return [
      '${days}d',
      if (hours > 0) '${hours}h',
      if (remaining > 0) '${remaining}m',
    ].join(' ');
  }
}

/// Fires [minutesBefore] minutes before a timed occurrence's start
/// instant; dormant under an all-day placement.
final class RelativeReminder extends Reminder {
  RelativeReminder({required int minutesBefore})
    : minutesBefore = Reminder._count(minutesBefore, 'minutesBefore');

  final int minutesBefore;

  @override
  String get label => Reminder.relativeLabel(minutesBefore);

  @override
  Map<String, dynamic> toJson() => {
    'type': 'relative',
    'minutesBefore': minutesBefore,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RelativeReminder && minutesBefore == other.minutesBefore;

  @override
  int get hashCode => Object.hash(RelativeReminder, minutesBefore);

  @override
  String toString() => 'RelativeReminder($minutesBefore min)';
}

/// Fires at [timeOfDayMinutes] of [zone]'s clock on the occurrence's day
/// there, [daysBefore] days earlier (0 = the day itself).
final class DayOfReminder extends Reminder {
  DayOfReminder({
    required int timeOfDayMinutes,
    required this.zone,
    int daysBefore = 0,
  }) : timeOfDayMinutes = Reminder._clock(timeOfDayMinutes),
       daysBefore = Reminder._count(daysBefore, 'daysBefore');

  /// Minutes since midnight (0–1439).
  final int timeOfDayMinutes;
  final int daysBefore;

  /// The IANA zone; null for a floating clock.
  final String? zone;

  bool get isFloating => zone == null;

  DayOfReminder withZone(String? zone) => DayOfReminder(
    timeOfDayMinutes: timeOfDayMinutes,
    daysBefore: daysBefore,
    zone: zone,
  );

  /// The instant for an occurrence whose day in [zone] is [day].
  DateTime fireTimeFor(DateTime day) => ZoneClock.instantOf(
    zone,
    AppDateUtils.addDays(day, -daysBefore),
    timeOfDayMinutes,
  );

  @override
  String get label {
    final time = AppDateUtils.formatTime(timeOfDayMinutes);
    if (daysBefore == 0) return 'At $time';
    return '${AppStrings.plural(daysBefore, 'day')} before at $time';
  }

  @override
  Map<String, dynamic> toJson() => {
    'type': 'dayOf',
    'timeOfDayMinutes': timeOfDayMinutes,
    if (daysBefore > 0) 'daysBefore': daysBefore,
    if (zone != null) 'zone': zone,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DayOfReminder &&
          timeOfDayMinutes == other.timeOfDayMinutes &&
          daysBefore == other.daysBefore &&
          zone == other.zone;

  @override
  int get hashCode =>
      Object.hash(DayOfReminder, timeOfDayMinutes, daysBefore, zone);

  @override
  String toString() =>
      'DayOfReminder($timeOfDayMinutes min, $daysBefore days before, ${zone ?? 'floating'})';
}

/// Fires once, at [timeOfDayMinutes] of [zone]'s clock on [date].
final class AbsoluteReminder extends Reminder {
  AbsoluteReminder({
    required DateTime date,
    required int timeOfDayMinutes,
    required this.zone,
  }) : date = AppDateUtils.normalizeDate(date),
       timeOfDayMinutes = Reminder._clock(timeOfDayMinutes);

  final DateTime date;

  /// Minutes since midnight (0–1439).
  final int timeOfDayMinutes;

  /// The IANA zone; null for a floating clock.
  final String? zone;

  bool get isFloating => zone == null;

  DateTime get fireTime => ZoneClock.instantOf(zone, date, timeOfDayMinutes);

  AbsoluteReminder withZone(String? zone) => AbsoluteReminder(
    date: date,
    timeOfDayMinutes: timeOfDayMinutes,
    zone: zone,
  );

  /// The same clock and zone on [date] moved by [days] (a copy to another
  /// day carries its reminders with it).
  AbsoluteReminder movedBy(int days) => AbsoluteReminder(
    date: AppDateUtils.addDays(date, days),
    timeOfDayMinutes: timeOfDayMinutes,
    zone: zone,
  );

  @override
  String get label =>
      '${AppDateUtils.formatShortDate(date)}, ${AppDateUtils.formatTime(timeOfDayMinutes)}';

  @override
  Map<String, dynamic> toJson() => {
    'type': 'absolute',
    'date': AppDateUtils.formatDay(date),
    'timeOfDayMinutes': timeOfDayMinutes,
    if (zone != null) 'zone': zone,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AbsoluteReminder &&
          date == other.date &&
          timeOfDayMinutes == other.timeOfDayMinutes &&
          zone == other.zone;

  @override
  int get hashCode =>
      Object.hash(AbsoluteReminder, date, timeOfDayMinutes, zone);

  @override
  String toString() =>
      'AbsoluteReminder(${AppDateUtils.formatShortDate(date)} $timeOfDayMinutes min, ${zone ?? 'floating'})';
}
