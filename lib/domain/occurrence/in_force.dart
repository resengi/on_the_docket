/// A definition as it stands on one day: the values in force that day (its
/// base values with every rule active that day applied), the cadence in
/// force, and for each field the dated rule that put its value there. A
/// one-off stands as its base values on every day.
///
/// Pure Dart: no Flutter imports, no clock reads.
library;

import 'package:recurrence_kit/recurrence_kit.dart';

import '../../data/models/checklist_item.dart';
import '../../data/models/definition_base.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/series_rule.dart';
import '../../shared/utils/date_utils.dart';
import 'resolution.dart';
import 'schedule_chain.dart';

/// A dated rule behind a value in force: the day it started, the value it
/// puts in force, and the value in force the day before it (the base, or
/// an earlier rule's).
final class RuleSince {
  const RuleSince({
    required this.since,
    required this.value,
    required this.previous,
  });

  final DateTime since;
  final Object? value;
  final Object? previous;
}

final class InForce {
  InForce._(this.definition, this.day, this.state, this.recurrence);

  /// [d] as it stands on [day].
  factory InForce.on(DefinitionBase d, DateTime day) {
    final t = AppDateUtils.normalizeDate(day);
    final s = d.recurring;
    return InForce._(
      d,
      t,
      ScheduleChain.seriesStateOn(d, t),
      s == null ? null : ScheduleChain.effectiveRecurrenceOn(s, t),
    );
  }

  final DefinitionBase definition;
  final DateTime day;
  final ResolvedState state;

  /// The cadence in force; null for a one-off.
  final RecurrenceRule? recurrence;

  OccurrenceFields get fields => state.fields;
  String get title => fields.title;
  String? get description => fields.description;
  String? get labelId => fields.labelId;
  OccurrenceTiming get timing => state.timing;

  List<ChecklistItem> get checklist => switch (fields) {
    TaskFields(:final checklist) => checklist,
    _ => const [],
  };

  String? get location => switch (fields) {
    EventFields(:final location) => location,
    _ => null,
  };

  /// The cumulative day displacement in force (a shift rule's value).
  int get shiftDays => (_active(RuleField.shiftDays)?.value as int?) ?? 0;

  /// The cumulative minute displacement in force.
  int get shiftMinutes => (_active(RuleField.shiftMinutes)?.value as int?) ?? 0;

  SeriesRule? _active(RuleField field) {
    final s = definition.recurring;
    if (s == null) {
      return null;
    }
    return ScheduleChain.activeRule(s.rules, day, field);
  }

  /// The dated rule that puts [field] in force on [day], or null when the
  /// base value holds. [RuleField.recurrence] answers for the cadence
  /// window; [RuleField.timing], the two length fields and
  /// [RuleField.shiftMinutes] each answer for the whole timing (mode, length
  /// and minute shift) with the latest of those rules' starts.
  /// [RuleField.keptOccurrence] answers null.
  RuleSince? since(RuleField field) {
    final s = definition.recurring;
    if (s == null) {
      return null;
    }
    switch (field) {
      case RuleField.recurrence:
        final w = ScheduleChain.windowContaining(s, day);
        if (w == null || w.isBase) {
          return null;
        }
        return RuleSince(
          since: w.start,
          value: w.rule,
          previous: ScheduleChain.effectiveRecurrenceOn(
            s,
            AppDateUtils.addDays(w.start, -1),
          ),
        );
      case RuleField.timing:
      case RuleField.timedDurationMinutes:
      case RuleField.allDaySpanDays:
      case RuleField.shiftMinutes:
        DateTime? latest;
        for (final f in const [
          RuleField.timing,
          RuleField.timedDurationMinutes,
          RuleField.allDaySpanDays,
          RuleField.shiftMinutes,
        ]) {
          final start = _active(f)?.startDate;
          if (start != null && (latest == null || start.isAfter(latest))) {
            latest = start;
          }
        }
        if (latest == null) {
          return null;
        }
        return RuleSince(
          since: latest,
          value: timing,
          previous: ScheduleChain.seriesStateOf(
            s,
            definition,
            AppDateUtils.addDays(latest, -1),
          ).timing,
        );
      case RuleField.shiftDays:
        final r = _active(field);
        if (r == null) {
          return null;
        }
        return RuleSince(
          since: r.startDate,
          value: r.value,
          previous:
              (ScheduleChain.activeRule(
                    s.rules,
                    AppDateUtils.addDays(r.startDate, -1),
                    field,
                  )?.value
                  as int?) ??
              0,
        );
      case RuleField.title:
      case RuleField.description:
      case RuleField.labelId:
      case RuleField.location:
      case RuleField.checklist:
        final r = _active(field);
        if (r == null) {
          return null;
        }
        return RuleSince(
          since: r.startDate,
          value: ScheduleChain.baseFieldValue(fields, field.pinField!),
          previous: ScheduleChain.baseFieldValue(
            ScheduleChain.seriesStateOf(
              s,
              definition,
              AppDateUtils.addDays(r.startDate, -1),
            ).fields,
            field.pinField!,
          ),
        );
      case RuleField.keptOccurrence:
        return null;
    }
  }
}
