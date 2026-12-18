import 'package:recurrence_kit/recurrence_kit.dart';
import 'package:uuid/uuid.dart';

import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';
import 'checklist_item.dart';
import 'occurrence_state.dart';

/// The kind of intent a [SeriesRule] expresses from an anchor forward.
/// Each value pairs with a runtime type for [SeriesRule.value]:
///
/// - [recurrence] → `RecurrenceRule` (a cadence window; the rule's start
///   date is the window's anchor)
/// - [shiftDays] → `int` (cumulative day displacement)
/// - [shiftMinutes] → `int` (cumulative clock displacement, applies while
///   timed)
/// - [timing] → `OccurrenceTiming` (a mode pin: establishes the mode and
///   its length)
/// - [timedDurationMinutes] → `int` (length pin, applies while timed)
/// - [allDaySpanDays] → `int` (length pin, applies while all-day)
/// - [title] → `String`
/// - [description], [labelId], [location] → `String?` (null is an
///   explicit clear)
/// - [checklist] → `List<ChecklistItem>` (whole-template replacement)
/// - [keptOccurrence] → `null` (a one-day window: the day stays a member of
///   the series although the pattern in force does not produce it)
enum RuleField {
  recurrence,
  shiftDays,
  shiftMinutes,
  timing,
  timedDurationMinutes,
  allDaySpanDays,
  title,
  description,
  labelId,
  location,
  checklist,
  keptOccurrence;

  /// A length rule, the duration of a timed day or the span of an all-day
  /// one, written over the length of the timing in force.
  bool get isLength =>
      this == RuleField.timedDurationMinutes ||
      this == RuleField.allDaySpanDays;

  /// The pin field this rule field sets, for value-pin fields.
  PinField? get pinField => switch (this) {
    RuleField.title => PinField.title,
    RuleField.description => PinField.description,
    RuleField.labelId => PinField.labelId,
    RuleField.location => PinField.location,
    RuleField.checklist => PinField.checklist,
    _ => null,
  };
}

/// A forward-only modification of a series over a date window. Windows
/// are inclusive at the day level on both ends; a null [endDate] is
/// open-ended. At most one rule per (field, day) is active: the chain
/// builder (`ScheduleChain`) maintains that by consolidation, and the
/// restore validator rejects a backup whose rules violate it.
class SeriesRule {
  SeriesRule({
    required this.id,
    required DateTime startDate,
    required this.field,
    required this.value,
    DateTime? endDate,
  }) : startDate = AppDateUtils.normalizeDate(startDate),
       endDate = endDate == null ? null : AppDateUtils.normalizeDate(endDate) {
    checkValue(field, value);
    if (this.endDate != null && this.endDate!.isBefore(this.startDate)) {
      throw ArgumentError.value(
        endDate,
        'endDate',
        'must not precede startDate',
      );
    }
    if (field == RuleField.keptOccurrence && this.endDate != this.startDate) {
      throw ArgumentError.value(
        endDate,
        'endDate',
        'a kept occurrence is a one-day window',
      );
    }
  }

  /// The rule that keeps [day] a member of the series.
  factory SeriesRule.keptOccurrence(DateTime day) => SeriesRule.create(
    startDate: day,
    endDate: day,
    field: RuleField.keptOccurrence,
    value: null,
  );

  factory SeriesRule.create({
    required DateTime startDate,
    required RuleField field,
    required Object? value,
    DateTime? endDate,
  }) => SeriesRule(
    id: const Uuid().v4(),
    startDate: startDate,
    endDate: endDate,
    field: field,
    value: value,
  );

  factory SeriesRule.fromJson(Map<String, dynamic> json, [String path = '']) {
    final field = JsonReader.enumName(json, 'field', RuleField.values, path);
    return JsonReader.guarded(
      path,
      () => SeriesRule(
        id: JsonReader.string(json, 'id', path),
        startDate: JsonReader.date(json, 'startDate', path),
        endDate: JsonReader.optionalDate(json, 'endDate', path),
        field: field,
        value: decodeValue(field, json, path),
      ),
    );
  }

  final String id;
  final DateTime startDate;
  final DateTime? endDate;
  final RuleField field;
  final Object? value;

  bool get isOpenEnded => endDate == null;

  bool containsDate(DateTime date) {
    final d = AppDateUtils.normalizeDate(date);
    if (d.isBefore(startDate)) {
      return false;
    }
    if (endDate != null && d.isAfter(endDate!)) {
      return false;
    }
    return true;
  }

  SeriesRule copyWith({
    DateTime? startDate,
    DateTime? endDate,
    bool clearEndDate = false,
  }) => SeriesRule(
    id: id,
    startDate: startDate ?? this.startDate,
    endDate: clearEndDate ? null : (endDate ?? this.endDate),
    field: field,
    value: value,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'startDate': AppDateUtils.formatDay(startDate),
    'endDate': endDate == null ? null : AppDateUtils.formatDay(endDate!),
    'field': field.name,
    'value': encodeValue(field, value),
  };

  /// Throws [ArgumentError] when [value] is not the type contracted by
  /// [field].
  static void checkValue(RuleField field, Object? value) {
    final ok = switch (field) {
      RuleField.recurrence =>
        value is RecurrenceRule && !value.includeStartDate,
      RuleField.shiftDays || RuleField.shiftMinutes => value is int,
      RuleField.timing => value is OccurrenceTiming,
      RuleField.timedDurationMinutes => value is int && value >= 1,
      RuleField.allDaySpanDays => value is int && value >= 0,
      RuleField.title => value is String,
      RuleField.description ||
      RuleField.labelId ||
      RuleField.location => value == null || value is String,
      RuleField.checklist => value is List<ChecklistItem>,
      RuleField.keptOccurrence => value == null,
    };
    if (!ok) {
      throw ArgumentError.value(
        value,
        field.name,
        'wrong type for this rule field',
      );
    }
  }

  /// Field-typed value equality, used by consolidation to detect
  /// "revert to base" and to merge adjacent equal windows.
  static bool valuesEqual(RuleField field, Object? a, Object? b) =>
      switch (field) {
        RuleField.recurrence => (a as RecurrenceRule) == (b as RecurrenceRule),
        RuleField.timing => (a as OccurrenceTiming) == (b as OccurrenceTiming),
        RuleField.checklist => TaskFields.checklistEquals(
          a as List<ChecklistItem>,
          b as List<ChecklistItem>,
        ),
        _ => a == b,
      };

  static Object? encodeValue(RuleField field, Object? value) => switch (field) {
    RuleField.recurrence => (value as RecurrenceRule).toJson(),
    RuleField.timing => (value as OccurrenceTiming).toJson(),
    RuleField.checklist =>
      (value as List<ChecklistItem>).map((c) => c.toJson()).toList(),
    _ => value,
  };

  /// The rule's `value` read as [field]'s type.
  static Object? decodeValue(
    RuleField field,
    Map<String, dynamic> json,
    String path,
  ) => switch (field) {
    RuleField.recurrence => RecurrenceRule.fromJson(
      JsonReader.map(json, 'value', path),
    ),
    RuleField.timing => OccurrenceTiming.fromJson(
      JsonReader.map(json, 'value', path),
      JsonReader.at(path, 'value'),
    ),
    RuleField.checklist => JsonReader.objects(
      json,
      'value',
      path,
      ChecklistItem.fromJson,
    ),
    RuleField.keptOccurrence => null,
    RuleField.shiftDays ||
    RuleField.shiftMinutes ||
    RuleField.timedDurationMinutes ||
    RuleField.allDaySpanDays => JsonReader.integer(json, 'value', path),
    RuleField.title => OccurrenceFields.readTitle(json, 'value', path),
    RuleField.description ||
    RuleField.location => JsonReader.optionalText(json, 'value', path),
    RuleField.labelId => JsonReader.optionalString(json, 'value', path),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is SeriesRule && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
