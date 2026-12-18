import 'package:recurrence_kit/recurrence_kit.dart';

import '../../core/constants/app_strings.dart';
import '../../data/models/checklist_item.dart';
import '../../data/models/definition_base.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/schedule.dart';
import '../../data/models/series_rule.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/editor_text.dart';
import 'in_force.dart';
import 'schedule_chain.dart';

/// A label's name for its id, or the id when the caller cannot name it.
typedef LabelName = String Function(String id);

/// One of the dated histories a series keeps: a value per day, from the
/// definition's fields and the rule windows over it, or a pause.
enum HistoryField {
  title,
  description,
  labelId,
  location,
  checklist,
  timing,
  pattern,
  shiftDays,
  shiftMinutes,
  timedDurationMinutes,
  allDaySpanDays,
  kept,
  paused;

  RuleField? get ruleField => switch (this) {
    HistoryField.title => RuleField.title,
    HistoryField.description => RuleField.description,
    HistoryField.labelId => RuleField.labelId,
    HistoryField.location => RuleField.location,
    HistoryField.checklist => RuleField.checklist,
    HistoryField.timing => RuleField.timing,
    HistoryField.pattern => RuleField.recurrence,
    HistoryField.shiftDays => RuleField.shiftDays,
    HistoryField.shiftMinutes => RuleField.shiftMinutes,
    HistoryField.timedDurationMinutes => RuleField.timedDurationMinutes,
    HistoryField.allDaySpanDays => RuleField.allDaySpanDays,
    HistoryField.kept => RuleField.keptOccurrence,
    HistoryField.paused => null,
  };

  /// [v], a value of this history, for people; a label by its name when
  /// [labelName] can give one, else by its id.
  String describe(Object? v, {LabelName? labelName}) => switch (this) {
    HistoryField.labelId => switch (v) {
      null => '(none)',
      final String id => labelName?.call(id) ?? id,
      final x => '$x',
    },
    HistoryField.checklist =>
      (v as List<ChecklistItem>).isEmpty
          ? '(no items)'
          : v.map((i) => i.text).join(', '),
    HistoryField.timing => EditorText.describeTiming(v as OccurrenceTiming),
    HistoryField.pattern => (v as RecurrenceRule).displayText,
    HistoryField.shiftDays =>
      v == 0 ? 'no shift' : AppStrings.plural(v as int, 'day'),
    HistoryField.shiftMinutes =>
      v == 0 ? 'no shift' : AppStrings.plural(v as int, 'minute'),
    HistoryField.timedDurationMinutes => v == null ? '(base)' : '$v min',
    HistoryField.allDaySpanDays =>
      v == null ? '(base)' : AppStrings.plural(v as int, 'extra day'),
    HistoryField.kept => (v as bool) ? 'kept' : 'not kept',
    HistoryField.paused => (v as bool) ? 'paused' : 'not paused',
    _ => switch (v) {
      null => '(none)',
      String s when s.isEmpty => '(none)',
      final x => '$x',
    },
  };
}

/// A maximal run of days on which two histories of one series disagree about
/// one field with the same pair of values: the device's value and the
/// backup's over `[from, until]`, [until] null for an open run.
final class HistoryConflict {
  const HistoryConflict({
    required this.field,
    required this.from,
    required this.until,
    required this.device,
    required this.backup,
  });

  final HistoryField field;
  final DateTime from;
  final DateTime? until;
  final Object? device;
  final Object? backup;
}

/// The runs of days on which two series of one item disagree, per field.
/// Both series are read from the later of the two start dates: before it,
/// only one side exists, which the start-day difference reports on its
/// own. Pure: no clock, no storage.
abstract final class HistoryDiff {
  static List<HistoryConflict> of(
    DefinitionBase device,
    DefinitionBase backup,
  ) {
    final a = device.recurring;
    final b = backup.recurring;
    if (a == null || b == null) {
      return const [];
    }
    final start = a.startDate.isAfter(b.startDate) ? a.startDate : b.startDate;
    final points = <DateTime>{start};
    for (final s in [a, b]) {
      for (final r in s.rules) {
        points.add(r.startDate);
        if (r.endDate != null) {
          points.add(AppDateUtils.addDays(r.endDate!, 1));
        }
      }
      for (final p in s.pausedRanges) {
        points.add(p.start);
        if (p.end != null) {
          points.add(AppDateUtils.addDays(p.end!, 1));
        }
      }
    }
    final breaks = points.where((d) => !d.isBefore(start)).toList()..sort();
    final out = <HistoryConflict>[];
    final open = <HistoryField, HistoryConflict>{};
    final fields = [
      for (final f in HistoryField.values)
        if (_applies(f, device)) f,
    ];
    for (var i = 0; i < breaks.length; i++) {
      final day = breaks[i];
      final segmentEnd = i + 1 < breaks.length
          ? AppDateUtils.addDays(breaks[i + 1], -1)
          : null;
      for (final f in fields) {
        final dv = _valueOn(f, a, device.fields, device.timing, day);
        final bv = _valueOn(f, b, backup.fields, backup.timing, day);
        final differ = !_same(f, dv, bv);
        final run = open[f];
        if (run != null) {
          if (differ && _same(f, run.device, dv) && _same(f, run.backup, bv)) {
            open[f] = HistoryConflict(
              field: f,
              from: run.from,
              until: segmentEnd,
              device: run.device,
              backup: run.backup,
            );
            continue;
          }
          out.add(run);
          open.remove(f);
        }
        if (differ) {
          open[f] = HistoryConflict(
            field: f,
            from: day,
            until: segmentEnd,
            device: dv,
            backup: bv,
          );
        }
      }
    }
    out.addAll(open.values);
    out.sort((x, y) {
      final byField = x.field.index.compareTo(y.field.index);
      return byField != 0 ? byField : x.from.compareTo(y.from);
    });
    return out;
  }

  /// [d]'s value for [f] on [day]: the rule in force over the base — its
  /// value as it stands, a null one included, since a rule that clears a
  /// field from a day on is a value in force, as `InForce` and
  /// `seriesIntentsAt` read it — or the item's own value for one without a
  /// series (the fields a one-off has; null for the histories only a series
  /// keeps).
  static Object? valueOn(HistoryField f, DefinitionBase d, DateTime day) {
    if (d.recurring case final s?) {
      return _valueOn(f, s, d.fields, d.timing, day);
    }
    final inForce = InForce.on(d, day);
    return switch (f) {
      HistoryField.title => inForce.title,
      HistoryField.description => inForce.description,
      HistoryField.labelId => inForce.labelId,
      HistoryField.location => inForce.location,
      HistoryField.checklist => inForce.checklist,
      HistoryField.timing => inForce.timing,
      _ => null,
    };
  }

  static bool _applies(HistoryField f, DefinitionBase d) => switch (f) {
    HistoryField.location => d.fields is EventFields,
    HistoryField.checklist => d.fields is TaskFields,
    _ => true,
  };

  static Object? _valueOn(
    HistoryField f,
    RecurringSchedule s,
    OccurrenceFields baseFields,
    OccurrenceTiming baseTiming,
    DateTime day,
  ) {
    if (f == HistoryField.paused) {
      return s.pausedRanges.any((p) => p.containsDate(day));
    }
    final rule = ScheduleChain.activeRule(s.rules, day, f.ruleField!);
    return switch (f) {
      HistoryField.kept => rule != null,
      HistoryField.pattern => ScheduleChain.effectiveRecurrenceOn(s, day),
      HistoryField.timing => rule?.value ?? baseTiming,
      HistoryField.shiftDays || HistoryField.shiftMinutes => rule?.value ?? 0,
      HistoryField.timedDurationMinutes || HistoryField.allDaySpanDays =>
        rule?.value ??
            ScheduleChain.lengthInForce(s.rules, baseTiming, day, f.ruleField!),
      HistoryField.title => rule == null ? baseFields.title : rule.value,
      HistoryField.description =>
        rule == null ? baseFields.description : rule.value,
      HistoryField.labelId => rule == null ? baseFields.labelId : rule.value,
      HistoryField.location =>
        rule == null
            ? ScheduleChain.baseFieldValue(baseFields, PinField.location)
            : rule.value,
      HistoryField.checklist =>
        rule == null
            ? ScheduleChain.baseFieldValue(baseFields, PinField.checklist)
            : rule.value,
      HistoryField.paused => throw StateError('handled above'),
    };
  }

  static bool _same(HistoryField f, Object? x, Object? y) {
    if (x == null || y == null) {
      return x == null && y == null;
    }
    return switch (f) {
      HistoryField.kept || HistoryField.paused => x == y,
      _ => SeriesRule.valuesEqual(f.ruleField!, x, y),
    };
  }
}
