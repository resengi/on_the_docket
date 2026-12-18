/// The intent algebra. One resolution function serves both scopes: a
/// series' rules active at an anchor become an [OccurrenceIntents] and
/// resolve onto the definition's own timing, fields and reminders; the
/// anchor's own record intents then resolve onto that series-resolved
/// state. Movements are displacement deltas, lengths are mode-specific
/// pins, fields are value pins with explicit null; components that do not
/// apply in the resolved mode sleep, they are never dropped.
///
/// Pure Dart: no Flutter imports, no clock reads.
library;

import '../../data/models/occurrence_state.dart';
import '../../data/models/reminder.dart';
import '../../shared/utils/date_utils.dart';

/// The state of one occurrence at some stage of resolution: where it
/// starts, its timing, and its fields.
final class ResolvedState {
  ResolvedState({
    required DateTime startDay,
    required this.timing,
    required this.fields,
    required List<Reminder> reminders,
  }) : startDay = AppDateUtils.normalizeDate(startDay),
       reminders = List.unmodifiable(reminders);

  final DateTime startDay;
  final OccurrenceTiming timing;
  final OccurrenceFields fields;

  /// The occurrence's reminders: the definition's relative and day-of ones
  /// unless a reminders pin replaces the list. [resolveIntents] has them
  /// follow [timing] as [Reminder.following] does.
  final List<Reminder> reminders;
}

/// Resolves [intents] onto [base] in this order: mode pin, then
/// movements, then the length pin of the resolved mode, then value pins,
/// then the reminders pin, whose list (or the base's) follows the
/// resolved timing as [Reminder.following] does.
///
/// The day component of a movement always applies. The minute component
/// applies only while the occurrence is timed after the mode pin; a
/// clock that leaves the day carries whole days, so a Monday 23:00
/// occurrence moved +2h resolves to Tuesday 01:00, while the same move
/// under an all-day pin leaves it on Monday, the minute component
/// dormant. DST is a wall-clock matter: clocks are minutes of a day,
/// never elapsed instants.
ResolvedState resolveIntents(ResolvedState base, OccurrenceIntents intents) {
  var timing = intents.timingPin ?? base.timing;
  var day = AppDateUtils.addDays(base.startDay, intents.dayDelta);

  if (timing case final TimedTiming timed) {
    if (intents.minuteDelta != 0) {
      final total = timed.startMinutes + intents.minuteDelta;
      final carry = _floorDiv(total, minutesPerDay);
      day = AppDateUtils.addDays(day, carry);
      timing = timed.copyWith(startMinutes: total - carry * minutesPerDay);
    }
  }

  timing = switch (timing) {
    TimedTiming t when intents.timedDurationMinutes != null => t.copyWith(
      durationMinutes: intents.timedDurationMinutes,
    ),
    AllDayTiming() when intents.allDaySpanDays != null => AllDayTiming(
      spanDays: intents.allDaySpanDays!,
    ),
    _ => timing,
  };

  final fieldPins = intents.fieldPins;
  final fields = fieldPins.isEmpty
      ? base.fields
      : base.fields.withPins(fieldPins);
  return ResolvedState(
    startDay: day,
    timing: timing,
    fields: fields,
    reminders: Reminder.following(
      intents.remindersPin ?? base.reminders,
      timing,
    ),
  );
}

/// Composes a further edit, expressed as intents relative to the current
/// resolved state, onto the intents already stored: movements add, a mode
/// pin or length pin replaces, value pins merge key by key.
OccurrenceIntents composeIntents(
  OccurrenceIntents existing,
  OccurrenceIntents delta,
) => OccurrenceIntents(
  timingPin: delta.timingPin ?? existing.timingPin,
  dayDelta: existing.dayDelta + delta.dayDelta,
  minuteDelta: existing.minuteDelta + delta.minuteDelta,
  timedDurationMinutes:
      delta.timedDurationMinutes ?? existing.timedDurationMinutes,
  allDaySpanDays: delta.allDaySpanDays ?? existing.allDaySpanDays,
  pins: {...existing.pins, ...delta.pins},
);

/// Describes an edit as intents relative to [current], the resolved state
/// the user was looking at. A mode or zone change is a mode pin carrying
/// the draft's timing, plus the days crossed. Within one mode and zone, a
/// start change is a movement decomposed into days crossed and clock
/// change, and a length change is the mode's length pin. Every field that
/// differs becomes a value pin, null included. Returns
/// [OccurrenceIntents.none] when nothing changed.
OccurrenceIntents describeEdit({
  required ResolvedState current,
  required DateTime draftStartDay,
  required OccurrenceTiming draftTiming,
  required OccurrenceFields draftFields,
}) {
  final draftDay = AppDateUtils.normalizeDate(draftStartDay);
  final pins = <PinField, Object?>{};
  final currentFields = current.fields;
  if (draftFields.title != currentFields.title) {
    pins[PinField.title] = draftFields.title;
  }
  if (draftFields.description != currentFields.description) {
    pins[PinField.description] = draftFields.description;
  }
  if (draftFields.labelId != currentFields.labelId) {
    pins[PinField.labelId] = draftFields.labelId;
  }
  switch ((draftFields, currentFields)) {
    case (EventFields d, EventFields c) when d.location != c.location:
      pins[PinField.location] = d.location;
    case (TaskFields d, TaskFields c)
        when !TaskFields.checklistEquals(d.checklist, c.checklist):
      pins[PinField.checklist] = d.checklist;
    default:
      break;
  }

  final dayDelta = AppDateUtils.daysBetween(current.startDay, draftDay);

  switch ((current.timing, draftTiming)) {
    // A zone difference is a timing change, never a move.
    case (TimedTiming c, TimedTiming d) when c.zone == d.zone:
      return OccurrenceIntents(
        dayDelta: dayDelta,
        minuteDelta: d.startMinutes - c.startMinutes,
        timedDurationMinutes: d.durationMinutes == c.durationMinutes
            ? null
            : d.durationMinutes,
        pins: pins,
      );
    case (AllDayTiming c, AllDayTiming d):
      return OccurrenceIntents(
        dayDelta: dayDelta,
        allDaySpanDays: d.spanDays == c.spanDays ? null : d.spanDays,
        pins: pins,
      );
    default:
      return OccurrenceIntents(
        timingPin: draftTiming,
        dayDelta: dayDelta,
        pins: pins,
      );
  }
}

/// Integer floor division, so a clock moved below midnight carries a
/// negative day.
int _floorDiv(int a, int b) {
  final q = a ~/ b;
  return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q;
}
