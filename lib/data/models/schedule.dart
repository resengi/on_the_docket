import 'package:recurrence_kit/recurrence_kit.dart';

import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';
import 'pause_window.dart';
import 'series_rule.dart';

/// When a definition's occurrences happen: either a recurrence from a start
/// date, modified forward by rules and interrupted by pauses, or a single day.
/// One schedule per definition; the shape is the type, never a flag.
sealed class Schedule {
  const Schedule();

  /// The schedule a document states: `{"type": "recurring", …}` or
  /// `{"type": "oneOff", …}`.
  static Schedule fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => switch (JsonReader.string(json, 'type', path)) {
    'recurring' => RecurringSchedule.fromJson(json, path),
    'oneOff' => OneOffSchedule.fromJson(json, path),
    final other => throw FormatException(
      '${JsonReader.at(path, 'type')}: "$other" is not "recurring" or "oneOff"',
    ),
  };

  Map<String, dynamic> toJson();

  /// This schedule with a series reference listed in [ids] re-pointed at
  /// its new id (the Trash's keep-both copy); a recurrence has
  /// none.
  Schedule withSeriesIds(Map<String, String> ids);
}

/// A recurrence counted from [startDate] (the user's "Started" date),
/// modified forward by [rules], and paused over [pausedRanges] (see
/// [PauseWindow]).
///
/// The start date is where generation begins and where the base cadence
/// counts from; it is itself an occurrence when the pattern places one
/// there, or when the base rule's `includeStartDate` says so. Windows
/// opened by recurrence rules count from the rule's
/// own start date (`ScheduleWindow.cadenceOrigin`). Pause ranges are
/// judged by the day an occurrence is shown on and stored exactly as
/// entered.
final class RecurringSchedule extends Schedule {
  RecurringSchedule({
    required DateTime startDate,
    required this.recurrence,
    List<SeriesRule> rules = const [],
    List<PauseWindow> pausedRanges = const [],
  }) : startDate = AppDateUtils.normalizeDate(startDate),
       rules = List.unmodifiable(rules),
       pausedRanges = List.unmodifiable(pausedRanges) {
    // A series never ends before it starts.
    if (recurrence.end case EndsOnDate(
      :final date,
    ) when date.isBefore(this.startDate)) {
      throw ArgumentError(
        'the end date ${AppDateUtils.formatDay(date)} is before the start '
        'date ${AppDateUtils.formatDay(this.startDate)}',
      );
    }
  }

  factory RecurringSchedule.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => RecurringSchedule(
    startDate: JsonReader.date(json, 'startDate', path),
    recurrence: RecurrenceRule.fromJson(
      JsonReader.map(json, 'recurrence', path),
    ),
    rules: JsonReader.objects(json, 'rules', path, SeriesRule.fromJson),
    pausedRanges: JsonReader.objects(
      json,
      'pausedRanges',
      path,
      PauseWindow.fromJson,
    ),
  );

  final DateTime startDate;

  /// The base cadence; windows in [rules] replace it forward.
  final RecurrenceRule recurrence;

  /// Forward-only, dated, per-field modifications. Owned and consolidated
  /// by the domain layer; the UI never edits the list directly.
  final List<SeriesRule> rules;

  final List<PauseWindow> pausedRanges;

  /// Whether [day], as a shown day, falls inside any paused range.
  bool isPausedOn(DateTime day) => pausedRanges.any((w) => w.containsDate(day));

  /// This schedule with a different chain: base cadence and rule windows.
  RecurringSchedule withChain({
    required RecurrenceRule recurrence,
    required List<SeriesRule> rules,
  }) => copyWith(recurrence: recurrence, rules: rules);

  RecurringSchedule withPausedRanges(List<PauseWindow> pausedRanges) =>
      copyWith(pausedRanges: pausedRanges);

  RecurringSchedule withStartDate(DateTime startDate) =>
      copyWith(startDate: startDate);

  RecurringSchedule copyWith({
    DateTime? startDate,
    RecurrenceRule? recurrence,
    List<SeriesRule>? rules,
    List<PauseWindow>? pausedRanges,
  }) => RecurringSchedule(
    startDate: startDate ?? this.startDate,
    recurrence: recurrence ?? this.recurrence,
    rules: rules ?? this.rules,
    pausedRanges: pausedRanges ?? this.pausedRanges,
  );

  @override
  Schedule withSeriesIds(Map<String, String> ids) => this;

  @override
  Map<String, dynamic> toJson() => {
    'type': 'recurring',
    'startDate': AppDateUtils.formatDay(startDate),
    'recurrence': recurrence.toJson(),
    'rules': rules.map((r) => r.toJson()).toList(),
    'pausedRanges': pausedRanges.map((w) => w.toJson()).toList(),
  };
}

/// A single day. [convertedFromId] names the archived series this one-off was
/// made from, or is null for a one-off created as one.
final class OneOffSchedule extends Schedule {
  OneOffSchedule({required DateTime date, this.convertedFromId})
    : date = AppDateUtils.normalizeDate(date);

  factory OneOffSchedule.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => OneOffSchedule(
    date: JsonReader.date(json, 'date', path),
    convertedFromId: JsonReader.optionalString(json, 'convertedFromId', path),
  );

  final DateTime date;
  final String? convertedFromId;

  OneOffSchedule withDate(DateTime date) =>
      OneOffSchedule(date: date, convertedFromId: convertedFromId);

  @override
  Schedule withSeriesIds(Map<String, String> ids) => OneOffSchedule(
    date: date,
    convertedFromId: ids[convertedFromId] ?? convertedFromId,
  );

  @override
  Map<String, dynamic> toJson() => {
    'type': 'oneOff',
    'date': AppDateUtils.formatDay(date),
    'convertedFromId': convertedFromId,
  };
}
