import 'dart:math';

import '../core/constants/app_constants.dart';
import '../data/models/occurrence.dart';
import '../data/models/occurrence_state.dart';
import '../shared/utils/date_utils.dart';

/// A form's timing: a start day, a start clock, the all-day flag and a length
/// in each mode. Every end is derived, so no form state can hold an end before
/// its start, and an end edit always leaves the end after the start: an end
/// time picked at or before the start clock on a one-day draft is on the next
/// day, 12:00 AM is the closing midnight of the day it is shown on, a start
/// move keeps the length, and the start never moves through an end edit.
///
/// The clock is the device's; the pages carry it into the stored zone. A task
/// is a point: its page builds a zero length itself.
final class DraftTiming {
  DraftTiming({
    required DateTime day,
    required this.startMinutes,
    required this.allDay,
    this.spanDays = 0,
    this.durationMinutes = AppConstants.defaultEventDurationMinutes,
  }) : day = AppDateUtils.normalizeDate(day) {
    if (startMinutes < 0 || startMinutes >= minutesPerDay) {
      throw ArgumentError.value(startMinutes, 'startMinutes', 'must be 0-1439');
    }
    if (spanDays < 0) {
      throw ArgumentError.value(spanDays, 'spanDays', 'must be >= 0');
    }
    if (durationMinutes < 0) {
      throw ArgumentError.value(
        durationMinutes,
        'durationMinutes',
        'must be >= 0',
      );
    }
  }

  /// A new definition's draft: all day, one day, the default clock and length
  /// ready for the switch to timed.
  DraftTiming.allDayOn(DateTime day)
    : this(
        day: day,
        startMinutes: AppConstants.defaultClockMinutes,
        allDay: true,
      );

  /// The draft of a device-local [placement]: its own length in its mode,
  /// the other mode's default (the default clock when all-day).
  factory DraftTiming.of(Placement placement) => switch (placement.timing) {
    AllDayTiming(:final spanDays) => DraftTiming(
      day: placement.startDay,
      startMinutes: AppConstants.defaultClockMinutes,
      allDay: true,
      spanDays: spanDays,
    ),
    TimedTiming(:final startMinutes, :final durationMinutes) => DraftTiming(
      day: placement.startDay,
      startMinutes: startMinutes,
      allDay: false,
      durationMinutes: durationMinutes,
    ),
  };

  /// The start day.
  final DateTime day;

  /// The start clock, minutes since the day's midnight (0–1439), kept
  /// while all day for the switch back.
  final int startMinutes;
  final bool allDay;

  /// Days after the start day an all-day draft covers (0 = one day).
  final int spanDays;

  /// A timed draft's length; 0 is a point (a task's due time).
  final int durationMinutes;

  /// The timed draft as a floating timing, whose end arithmetic it uses.
  TimedTiming get _timed => TimedTiming(
    startMinutes: startMinutes,
    durationMinutes: durationMinutes,
    zone: null,
  );

  /// The day the end falls on, as days after the start day.
  int get endDayOffset => allDay ? spanDays : _timed.endDayOffset;

  /// The timed end clock on its day, in (0, 1440]: 1440 is the closing
  /// midnight, shown as 12:00 AM; a point's end is its start.
  int get endMinutes => _timed.endMinutes;

  DateTime get endDay => AppDateUtils.addDays(day, endDayOffset);

  /// Whether the draft covers more than its start day.
  bool get spans => endDayOffset > 0;

  /// The start day moved; the length kept.
  DraftTiming withDay(DateTime value) => _copy(day: value);

  /// The start clock moved; the length kept, so the end day follows.
  DraftTiming withStartMinutes(int value) => _copy(startMinutes: value);

  /// The mode switched. The days the draft covers carry across: to all
  /// day, the span is the days the timed draft covered; to timed, the
  /// timed length stands when it covers the span, and otherwise the end
  /// day moves to the span's last day as [withEndDay] moves it.
  DraftTiming withAllDay(bool value) {
    if (value == allDay) {
      return this;
    }
    if (value) {
      return _copy(allDay: true, spanDays: _timed.endDayOffset);
    }
    final timed = _copy(allDay: false);
    return spanDays == _timed.endDayOffset
        ? timed
        : timed.withEndDay(AppDateUtils.addDays(day, spanDays));
  }

  /// The end time picked as [clock] (0–1439). On a one-day draft the end is the
  /// next moment after the start whose clock reads it, so a clock at or before
  /// the start is on the next day and an equal clock is 24 hours; while the
  /// draft spans days it is that clock on the end day. 12:00 AM is the closing
  /// midnight of its day either way.
  DraftTiming withEndMinutes(int clock) {
    final offset = _timed.endDayOffset;
    final length = offset == 0
        ? (clock - startMinutes - 1) % minutesPerDay + 1
        : offset * minutesPerDay +
              (clock == 0 ? minutesPerDay : clock) -
              startMinutes;
    return _copy(durationMinutes: length);
  }

  /// The end day picked as [value], never before the start day. All day:
  /// the span. Timed: a later day keeps the end clock; the start day
  /// keeps it when it is after the start clock and otherwise resets the
  /// end to the closing midnight.
  DraftTiming withEndDay(DateTime value) {
    final offset = max(0, AppDateUtils.daysBetween(day, value));
    if (allDay) {
      return _copy(spanDays: offset);
    }
    final clock = endMinutes;
    final length = offset > 0
        ? offset * minutesPerDay + clock - startMinutes
        : clock > startMinutes
        ? clock - startMinutes
        : minutesPerDay - startMinutes;
    return _copy(durationMinutes: length);
  }

  /// The stored timing in the device's clock; [zone] is the timed clock's,
  /// null for a floating one.
  OccurrenceTiming timing({required String? zone}) =>
      allDay ? AllDayTiming(spanDays: spanDays) : _timed.copyWith(zone: zone);

  DraftTiming _copy({
    DateTime? day,
    int? startMinutes,
    bool? allDay,
    int? spanDays,
    int? durationMinutes,
  }) => DraftTiming(
    day: day ?? this.day,
    startMinutes: startMinutes ?? this.startMinutes,
    allDay: allDay ?? this.allDay,
    spanDays: spanDays ?? this.spanDays,
    durationMinutes: durationMinutes ?? this.durationMinutes,
  );

  @override
  String toString() =>
      'DraftTiming(${AppDateUtils.formatDay(day)} $startMinutes, '
      '${allDay ? '$spanDays+ days' : '$durationMinutes min'})';
}
