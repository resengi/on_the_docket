import '../../domain/occurrence/resolution.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/zone_clock.dart';
import 'definition_base.dart';
import 'event_definition.dart';
import 'occurrence_checklist_state.dart';
import 'occurrence_records.dart';
import 'occurrence_state.dart';
import 'reminder.dart';
import 'task_definition.dart';

/// Who an occurrence is: its definition plus its anchor — the day the
/// schedule generated it, or the day its record is keyed by.
final class OccurrenceIdentity {
  OccurrenceIdentity({required this.definitionId, required DateTime anchorDate})
    : anchorDate = AppDateUtils.normalizeDate(anchorDate);

  final String definitionId;
  final DateTime anchorDate;

  /// The record key: unique across occurrences, for maps and dedup.
  String get key =>
      OccurrenceRecord.buildCompositeKey(definitionId, anchorDate);

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is OccurrenceIdentity && key == other.key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => 'OccurrenceIdentity($key)';
}

/// Exists and shows, or cancelled and shows struck. Deleted occurrences
/// are never projected.
enum OccurrenceVisibility { live, cancelled }

/// Which of the two sources makes the occurrence exist.
enum ExistenceSource { schedule, fact }

/// Where an occurrence lands: its start day and timing. Every derived
/// bound comes from here, so consumers never do span arithmetic.
final class Placement {
  Placement({required DateTime startDay, required this.timing})
    : startDay = AppDateUtils.normalizeDate(startDay);

  final DateTime startDay;
  final OccurrenceTiming timing;

  DateTime get endDay => AppDateUtils.addDays(startDay, timing.endDayOffset);

  /// Whether this placement lands on or after [day]: it ends on it or
  /// later. The forward walk and liveness judge by it.
  bool landsOnOrAfter(DateTime day) =>
      !endDay.isBefore(AppDateUtils.normalizeDate(day));

  int get daysSpanned => timing.endDayOffset + 1;

  bool get isAllDay => timing.isAllDay;
  bool get isMultiDay => timing.endDayOffset > 0;

  int? get startMinutes => switch (timing) {
    TimedTiming(:final startMinutes) => startMinutes,
    AllDayTiming() => null,
  };

  int? get endMinutes => switch (timing) {
    TimedTiming(:final endMinutes) => endMinutes,
    AllDayTiming() => null,
  };

  /// The start instant (UTC), from the clock and the zone; an all-day
  /// placement starts at its day's midnight on the device.
  DateTime get startInstant => switch (timing) {
    TimedTiming(:final startMinutes, :final zone) => ZoneClock.instantOf(
      zone,
      startDay,
      startMinutes,
    ),
    AllDayTiming() => startDay,
  };

  /// The end instant (UTC): the end clock on the end day in the zone; an
  /// all-day placement's is its last day's midnight on the device.
  DateTime get endInstant => switch (timing) {
    TimedTiming(:final endTotalMinutes, :final zone) => ZoneClock.instantOf(
      zone,
      startDay,
      endTotalMinutes,
    ),
    AllDayTiming() => endDay,
  };

  /// The day this placement starts on in [zone]: its own day when all-day
  /// or floating (the same everywhere), else the day its start instant
  /// falls on there.
  DateTime dayIn(String zone) => switch (timing) {
    AllDayTiming() => startDay,
    TimedTiming(isFloating: true) => startDay,
    TimedTiming() => ZoneClock.localOf(startInstant, zone).day,
  };

  /// This placement as [zone]'s clock shows it: the same instants, the
  /// day and clock they fall on there, the wall-clock duration between
  /// them. An all-day placement and a floating clock are the same
  /// everywhere.
  Placement inZone(String zone) {
    final t = timing;
    if (t is! TimedTiming || t.isFloating || t.zone == zone) {
      return this;
    }
    final start = ZoneClock.localOf(startInstant, zone);
    final end = ZoneClock.localOf(endInstant, zone);
    final endTotal =
        AppDateUtils.daysBetween(start.day, end.day) * minutesPerDay +
        end.minutes;
    return Placement(
      startDay: start.day,
      timing: TimedTiming(
        startMinutes: start.minutes,
        durationMinutes: endTotal - start.minutes,
        zone: zone,
      ),
    );
  }

  /// The clock bounds of this placement on [day], for surfaces that draw
  /// one day at a time: the start clock on the first day, midnight after
  /// that; the end clock on the last day (1440 for an end at midnight),
  /// end of day before that. Null when all-day or when [day] is not
  /// covered.
  ({int startMinutes, int endMinutes})? segmentOn(DateTime day) {
    final t = timing;
    if (t is! TimedTiming) {
      return null;
    }
    final d = AppDateUtils.normalizeDate(day);
    if (d.isBefore(startDay) || d.isAfter(endDay)) {
      return null;
    }
    final start = d == startDay ? t.startMinutes : 0;
    final end = d == endDay ? t.endMinutes : minutesPerDay;
    return (startMinutes: start, endMinutes: end);
  }

  /// Whether any covered day lies in `[rangeStart, rangeEnd]`.
  bool intersects(DateTime rangeStart, DateTime rangeEnd) =>
      !endDay.isBefore(AppDateUtils.normalizeDate(rangeStart)) &&
      !startDay.isAfter(AppDateUtils.normalizeDate(rangeEnd));

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Placement &&
          startDay == other.startDay &&
          timing == other.timing;

  @override
  int get hashCode => Object.hash(startDay, timing);

  @override
  String toString() => 'Placement($startDay, $timing)';
}

/// A canonical logical occurrence: the one read model every consumer
/// uses. Surfaces apply their own documented filters on top; they never
/// re-derive existence, placement, visibility, or fields.
sealed class Occurrence {
  const Occurrence({
    required this.identity,
    required this.resolved,
    required this.placement,
    required this.visibility,
    required this.origin,
    required this.existenceSource,
    required this.reminders,
  });

  final OccurrenceIdentity identity;

  /// The occurrence in its definition's own days and clock: what records
  /// are keyed against, what an edit's intents are relative to, and what
  /// pauses, ends and the archive day are compared with.
  final ResolvedState resolved;

  /// Where the occurrence shows on the device: [resolved] rendered in the
  /// device zone. Every surface draws from here.
  final Placement placement;
  final OccurrenceVisibility visibility;
  final OccurrenceOrigin origin;
  final ExistenceSource existenceSource;

  /// The reminders in effect for this occurrence: the definition's relative and
  /// day-of reminders, or the list pinned on this occurrence, which may hold
  /// an absolute reminder of its own. The definition's own absolute reminders
  /// are planned once, at the definition level, and never appear here.
  final List<Reminder> reminders;

  DefinitionBase get definition;
  OccurrenceFields get fields;

  String get definitionId => identity.definitionId;
  DateTime get anchorDate => identity.anchorDate;
  bool get isCancelled => visibility == OccurrenceVisibility.cancelled;
  bool get isLive => visibility == OccurrenceVisibility.live;

  /// Viable for liveness: generated by a schedule and not cancelled.
  bool get isViable => isLive && existenceSource == ExistenceSource.schedule;

  /// Cancel applies to a pending occurrence: one not cancelled and, for a task,
  /// neither completed nor skipped.
  bool get isCancellable => isLive;

  String get title => fields.title;
  String? get description => fields.description;
  String? get labelId => fields.labelId;

  DateTime get startDay => placement.startDay;
  DateTime get endDay => placement.endDay;

  /// The title with a "Day X/Y" suffix when viewed inside a multi-day span.
  String displayTitle(DateTime viewingDate) {
    if (!placement.isMultiDay) {
      return title;
    }
    final day = AppDateUtils.daysBetween(placement.startDay, viewingDate) + 1;
    return '$title (Day $day/${placement.daysSpanned})';
  }
}

final class EventOccurrence extends Occurrence {
  const EventOccurrence({
    required super.identity,
    required super.resolved,
    required super.placement,
    required super.visibility,
    required super.origin,
    required super.existenceSource,
    required super.reminders,
    required this.definition,
    required this.fields,
  });

  @override
  final EventDefinition definition;

  @override
  final EventFields fields;

  String? get location => fields.location;
}

final class TaskOccurrence extends Occurrence {
  const TaskOccurrence({
    required super.identity,
    required super.resolved,
    required super.placement,
    required super.visibility,
    required super.origin,
    required super.existenceSource,
    required super.reminders,
    required this.definition,
    required this.fields,
    required this.facts,
  });

  @override
  final TaskDefinition definition;

  @override
  final TaskFields fields;

  /// The recorded day-facts; [TaskFacts.none] when nothing was recorded.
  final TaskFacts facts;

  TaskStatus get status => facts.status;
  bool get isCompleted => facts.isCompleted;
  bool get isSkipped => facts.isSkipped;
  bool get isPending => facts.isPending;
  bool get isHandled => facts.isHandled;
  String? get note => facts.note;

  @override
  bool get isCancellable => cancellable(status, isLive: isLive);

  /// The pending-only rule for Cancel on a task with [status]: live, neither
  /// completed nor skipped. [TaskActionHandler] judges it with its optimistic
  /// status.
  static bool cancellable(TaskStatus status, {required bool isLive}) =>
      isLive && status == TaskStatus.pending;

  /// The resolved checklist: the effective template with this
  /// occurrence's item state, then occurrence-only items.
  List<ResolvedChecklistItem> get resolvedChecklist => resolveChecklist(
    fields.checklist,
    facts.checklistState,
    facts.occurrenceChecklistItems,
  );

  /// Overdue at [now], as [overdue] judges it.
  bool isOverdue(DateTime now) =>
      overdue(status, placement, now, isLive: isLive);

  /// The overdue rule for a task with [status] at [placement]: pending, live,
  /// and past due at [now] (see [pastDue]). [TaskActionHandler] judges it with
  /// its optimistic status, a month cell with its compact info.
  static bool overdue(
    TaskStatus status,
    Placement placement,
    DateTime now, {
    required bool isLive,
  }) => isLive && status == TaskStatus.pending && pastDue(placement, now);

  /// Whether [placement] is past due at [now]: a date-only task from the
  /// midnight after its day; a timed task from its due instant, a floating one
  /// at its clock in the phone's zone.
  static bool pastDue(Placement placement, DateTime now) =>
      switch (placement.timing) {
        AllDayTiming() => placement.startDay.isBefore(
          AppDateUtils.normalizeDate(now),
        ),
        TimedTiming() => !placement.endInstant.isAfter(now.toUtc()),
      };
}
