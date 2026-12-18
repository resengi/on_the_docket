/// The derivation of "the definition as the edit leaves it": a definition
/// write — the editors' save, a range-import update, a policy change such as
/// archiving, an occurrence page's "this and future" — states its changes and
/// this turns them into the stored shape, relative to the values in force on
/// the day the change applies from. A field the edit does not set is
/// untouched, so a save that changes nothing leaves every value as it was and
/// an active shift or forward rule survives an unrelated edit. A forward
/// change that reaches a later dated change of the same field asks keep /
/// replace (plus combine for shifts and checklists): nothing stacks silently.
///
/// No Flutter imports of its own. The day a write is judged on is an input;
/// the clock is read for the write stamp and for a day text's year.
library;

import 'package:recurrence_kit/recurrence_kit.dart';

import '../data/models/archive_state.dart';
import '../data/models/checklist_item.dart';
import '../data/models/definition_base.dart';
import '../data/models/event_definition.dart';
import '../data/models/occurrence_state.dart';
import '../data/models/pause_window.dart';
import '../data/models/reminder.dart';
import '../data/models/schedule.dart';
import '../data/models/series_rule.dart';
import '../data/models/task_definition.dart';
import '../data/services/change_set.dart';
import '../shared/utils/date_utils.dart';
import 'definition_edit.dart';
import 'occurrence/edit_census.dart';
import 'occurrence/history_diff.dart';
import 'occurrence/in_force.dart';
import 'occurrence/occurrence_projector.dart';
import 'occurrence/resolution.dart';
import 'occurrence/schedule_chain.dart';

/// A derived definition and the overlap questions its dated changes
/// raised, answered or not; while one is unanswered, the change is
/// applied up to the later change it overlaps (its "keep" reading).
final class Derivation {
  const Derivation({required this.after, required this.questions});

  final DefinitionBase after;
  final List<ValueQuestion> questions;
}

abstract final class DefinitionWrite {
  /// [existing] with [edit] applied as of [today]. Schedule mechanics on a
  /// recurring definition apply forward from the pattern's own from-date
  /// (cadence) or today (timing, checklist); metadata applies per
  /// [scopes] (absent: forward); pause ranges and definition-level
  /// policies are taken as stated. A one-off's fields, timing and date
  /// are written directly; an edit giving a one-off a recurrence makes it
  /// recurring in place from its stated start date or its own day, forward.
  /// [countResolution] answers the count question a cadence change raises;
  /// while unanswered, the count starts over.
  /// [overlapAnswers] answer the questions of the previous derivation.
  /// [pauseArchivedSpan] false writes an un-archive without the pause
  /// over the archived span (a revive from a one-off).
  /// Throws [FormatException] when the edit cannot make a definition.
  static Derivation derive({
    required DefinitionBase existing,
    required DefinitionEdit edit,
    required DateTime today,
    Map<PinField, MetadataScope> scopes = const {},
    CountResolution? countResolution,
    Map<String, ValueAnswer> overlapAnswers = const {},
    bool pauseArchivedSpan = true,
    LabelName? labelName,
  }) {
    final day = AppDateUtils.normalizeDate(today);
    final questions = <ValueQuestion>[];
    final DefinitionBase out;
    try {
      switch (existing.schedule) {
        case final RecurringSchedule s:
          final (:schedule, :fields) = _seriesAfter(
            existing,
            s,
            edit,
            day,
            scopes,
            countResolution,
            overlapAnswers,
            questions,
            pauseArchivedSpan: pauseArchivedSpan,
            labelName: labelName,
          );
          out = existing.withFields(fields).withSchedule(schedule);
        case final OneOffSchedule o:
          out = edit.has(EditField.recurrence)
              ? _madeRecurring(existing, o, edit, day)
              : _oneOffAfter(existing, o, edit, day);
      }
    } on ArgumentError catch (e) {
      throw FormatException('${e.message}');
    }
    requireOccurrences(out);
    return Derivation(after: _withPolicies(out, edit), questions: questions);
  }

  /// A series that would place no occurrence is never written.
  static void requireOccurrences(DefinitionBase definition) {
    if (OccurrenceProjector.emptySeriesProblem(definition)
        case final problem?) {
      throw FormatException(problem);
    }
  }

  /// [definition] with [delta] — an occurrence page's "this and future"
  /// edit, intents relative to the occurrence shown — written into its
  /// series from [from] forward. Null for a definition that is not
  /// recurring.
  static Derivation? forward({
    required DefinitionBase definition,
    required DateTime from,
    required DateTime today,
    required OccurrenceIntents delta,
    Map<String, ValueAnswer> overlapAnswers = const {},
    LabelName? labelName,
  }) {
    final series = definition.recurring;
    if (series == null) {
      return null;
    }
    final questions = <ValueQuestion>[];
    final rules = _applyForward(
      series: series,
      baseFields: definition.fields,
      rules: series.rules,
      from: AppDateUtils.normalizeDate(from),
      delta: delta,
      baseTiming: definition.timing,
      subject: InForce.on(definition, today).title,
      answers: overlapAnswers,
      questions: questions,
      labelName: labelName,
    );
    return Derivation(
      after: definition.withSchedule(
        series.withChain(recurrence: series.recurrence, rules: rules),
      ),
      questions: questions,
    );
  }

  /// [definition] with its series ended the day before [day], the own day of
  /// the first occurrence it ends before. Throws [FormatException] when the end
  /// cannot be written there or the series would then place no day.
  static DefinitionBase endedBefore(DefinitionBase definition, DateTime day) {
    final series = definition.recurring!;
    final ended = ScheduleChain.endSeriesBefore(series, day);
    final DefinitionBase out;
    try {
      out = definition.withSchedule(
        series.withChain(recurrence: ended.recurrence, rules: ended.rules),
      );
    } on ArgumentError catch (e) {
      throw FormatException('${e.message}');
    }
    requireOccurrences(out);
    return out;
  }

  // ── Series ──────────────────────────────────────────────────────────

  /// The [stored] schedule with [edit] applied forward, and the base fields
  /// after it (metadata applied to all). A cadence change diverts from the
  /// edit's from-date (with [countResolution]); an end-only change edits the
  /// current window's end in place. Timing and checklist changes become forward
  /// intents from today; metadata applies per scope; pause ranges are taken as
  /// stated. A start date moves the anchor the base cadence counts from: rules
  /// keep their absolute dates, and the census settles the recorded days before
  /// the new start. The forward changes never move a day: the draft keeps the
  /// start day in force, so no day shift arises from them.
  static ({RecurringSchedule schedule, OccurrenceFields fields}) _seriesAfter(
    DefinitionBase definition,
    RecurringSchedule stored,
    DefinitionEdit edit,
    DateTime today,
    Map<PinField, MetadataScope> scopes,
    CountResolution? countResolution,
    Map<String, ValueAnswer> answers,
    List<ValueQuestion> questions, {
    required bool pauseArchivedSpan,
    LabelName? labelName,
  }) {
    final s = switch (edit.changes[EditField.startDate]) {
      null => stored,
      final c => stored.withStartDate(
        AppDateUtils.normalizeDate(c.value as DateTime),
      ),
    };
    // The base rule's start-as-occurrence flag: the edit's own field, written
    // onto the base rule alone; a pattern change below is a dated rule and
    // never carries it.
    var recurrence = switch (edit.changes[EditField.includeStartDate]) {
      null => s.recurrence,
      final c => s.recurrence.copyWith(includeStartDate: c.value as bool),
    };
    var rules = s.rules;
    // The pattern changes: the per-field one and any in the windowed list
    // (a restore states one per interval the backup differs on), applied
    // in date order.
    final patternChanges = [
      ?edit.changes[EditField.recurrence],
      ...edit.windowed.where(
        (c) =>
            c.field == EditField.recurrence &&
            !identical(c, edit.changes[EditField.recurrence]),
      ),
    ];
    final startDefault = appliesFrom(s, today);
    patternChanges.sort(
      (a, b) => (a.from ?? startDefault).compareTo(b.from ?? startDefault),
    );
    for (final c in patternChanges) {
      if ((c.from ?? startDefault).isBefore(s.startDate)) {
        throw const FormatException(
          'a pattern cannot apply from before the series started',
        );
      }
    }

    // Windowed changes are written over their own windows and raise no overlap
    // question: the window is explicit, rules outside it stay as they are.
    var pauses = s.pausedRanges;
    for (final change in edit.windowed) {
      if (change.field == EditField.recurrence) {
        continue;
      }
      final windowFrom = change.from ?? startDefault;
      if (change.field == EditField.paused) {
        pauses = _pausedOver(
          pauses,
          windowFrom,
          change.until,
          paused: change.value as bool,
        );
        continue;
      }
      if (change.field == EditField.kept) {
        final last = change.until ?? windowFrom;
        rules = rules
            .where(
              (r) =>
                  r.field != RuleField.keptOccurrence ||
                  r.startDate.isBefore(windowFrom) ||
                  r.startDate.isAfter(last),
            )
            .toList();
        if (change.value as bool) {
          for (
            var day = windowFrom;
            !day.isAfter(last);
            day = AppDateUtils.addDays(day, 1)
          ) {
            rules = [...rules, SeriesRule.keptOccurrence(day)];
          }
        }
        continue;
      }
      // A length field has no one base value: the rebuild reads the timing in
      // force from the base timing and the timing rules.
      final (field, baseValue) = switch (change.field) {
        EditField.title => (
          RuleField.title,
          ScheduleChain.baseFieldValue(definition.fields, PinField.title),
        ),
        EditField.description => (
          RuleField.description,
          ScheduleChain.baseFieldValue(definition.fields, PinField.description),
        ),
        EditField.labelId => (
          RuleField.labelId,
          ScheduleChain.baseFieldValue(definition.fields, PinField.labelId),
        ),
        EditField.location => (
          RuleField.location,
          ScheduleChain.baseFieldValue(definition.fields, PinField.location),
        ),
        EditField.checklist => (
          RuleField.checklist,
          ScheduleChain.baseFieldValue(definition.fields, PinField.checklist),
        ),
        EditField.timing => (RuleField.timing, definition.timing),
        EditField.shiftDays => (RuleField.shiftDays, 0),
        EditField.shiftMinutes => (RuleField.shiftMinutes, 0),
        EditField.timedDurationMinutes => (
          RuleField.timedDurationMinutes,
          null,
        ),
        EditField.allDaySpanDays => (RuleField.allDaySpanDays, null),
        _ => throw StateError('${change.field.name} cannot carry a window'),
      };
      rules = ScheduleChain.rebuildField(
        rules: rules,
        field: field,
        startDate: windowFrom,
        transform: (_) => change.value,
        baseValue: baseValue,
        baseTiming: field.isLength ? definition.timing : null,
        until: change.until,
      );
    }

    {
      for (final change in patternChanges) {
        final proposed = change.value as RecurrenceRule;
        final from = change.from ?? startDefault;
        final until = change.until;
        final chain = s.withChain(recurrence: recurrence, rules: rules);
        final window = ScheduleChain.windowContaining(chain, from);
        final governing = window?.rule ?? recurrence;
        if (until != null) {
          // A pattern over an explicit window: no divert, no overlap
          // question.
          final choice = EditCensus.countChoice(
            before: s,
            boundary: from,
            proposed: proposed,
          );
          final newRule = EditCensus.applyCountResolution(
            proposed,
            choice,
            countResolution ?? CountResolution.fresh,
          );
          rules = ScheduleChain.rebuildField(
            rules: rules,
            field: RuleField.recurrence,
            startDate: from,
            transform: (_) => newRule ?? proposed,
            baseValue: recurrence,
            until: until,
          );
        } else if (ScheduleChain.cadenceChanged(governing, proposed)) {
          final choice = EditCensus.countChoice(
            before: s,
            boundary: from,
            proposed: proposed,
          );
          final newRule = EditCensus.applyCountResolution(
            proposed,
            choice,
            countResolution ?? CountResolution.fresh,
          );
          if (newRule == null) {
            final ended = ScheduleChain.endSeriesBefore(chain, from);
            recurrence = ended.recurrence;
            rules = ended.rules;
          } else {
            rules = _divert(
              definition,
              chain,
              rules,
              from,
              newRule,
              answers,
              questions,
              InForce.on(definition, today).title,
            );
          }
        } else if (governing.end != proposed.end) {
          if (window == null || window.isBase) {
            recurrence = recurrence.copyWith(end: proposed.end);
          } else {
            rules = [
              for (final r in rules)
                if (r.field == RuleField.recurrence &&
                    r.startDate == window.start)
                  SeriesRule(
                    id: r.id,
                    startDate: r.startDate,
                    endDate: r.endDate,
                    field: r.field,
                    value: (r.value as RecurrenceRule).copyWith(
                      end: proposed.end,
                    ),
                  )
                else
                  r,
            ];
          }
        }
      }
    }

    // The values in force today; the edit's values apply forward where
    // they differ. The start day is the same on both sides: a definition
    // edit never moves days.
    final current = ScheduleChain.seriesStateOf(s, definition, today);
    final forward = edit.forwardOnly;
    final delta = describeEdit(
      current: current,
      draftStartDay: current.startDay,
      draftTiming: _timing(forward, current.timing),
      draftFields: _overlay(current.fields, forward),
    );
    final forwardPins = <PinField, Object?>{};
    var baseFields = definition.fields;
    for (final entry in delta.pins.entries) {
      final isMetadata = entry.key != PinField.checklist;
      if (isMetadata && scopes[entry.key] == MetadataScope.applyToAll) {
        baseFields = baseFields.withPins({entry.key: entry.value});
        final field = RuleField.values.firstWhere(
          (f) => f.pinField == entry.key,
        );
        rules = rules.where((r) => r.field != field).toList();
      } else {
        forwardPins[entry.key] = entry.value;
      }
    }
    rules = _applyForward(
      series: s.withChain(recurrence: recurrence, rules: rules),
      baseFields: baseFields,
      rules: rules,
      from: today,
      delta: delta.copyWith(pins: forwardPins),
      baseTiming: definition.timing,
      subject: InForce.on(definition, today).title,
      answers: answers,
      questions: questions,
      labelName: labelName,
    );

    return (
      schedule: s
          .withChain(recurrence: recurrence, rules: rules)
          .withPausedRanges(
            _pauses(
              edit,
              pauses,
              today,
              unarchiving: pauseArchivedSpan ? definition.archive : null,
            ),
          ),
      fields: baseFields,
    );
  }

  /// [current] with `[from, until]` paused or not: a pause added over the
  /// window, or every pause cut back around it.
  static List<PauseWindow> _pausedOver(
    List<PauseWindow> current,
    DateTime from,
    DateTime? until, {
    required bool paused,
  }) {
    if (paused) {
      return [...current, PauseWindow(start: from, end: until)];
    }
    final out = <PauseWindow>[];
    for (final p in current) {
      final pEnd = p.end;
      // The part before the window.
      if (p.start.isBefore(from)) {
        out.add(
          PauseWindow(
            start: p.start,
            end: pEnd != null && pEnd.isBefore(from)
                ? pEnd
                : AppDateUtils.addDays(from, -1),
          ),
        );
      }
      // The part after the window.
      if (until != null && (pEnd == null || pEnd.isAfter(until))) {
        out.add(
          PauseWindow(
            start: p.start.isAfter(until)
                ? p.start
                : AppDateUtils.addDays(until, 1),
            end: pEnd,
          ),
        );
      }
    }
    return out;
  }

  /// A cadence divert from [from]: the new window, asking about every
  /// later dated change it reaches, in date order. A later pattern
  /// window asks keep / replace. A later shift asks whether the shifted
  /// occurrences from its date are kept as they are or replaced by the new
  /// pattern, and, once replaced, whether the shift itself is kept on the
  /// new pattern or erased. A kept later change ends the new window the
  /// day before it; unanswered reads as kept.
  static List<SeriesRule> _divert(
    DefinitionBase definition,
    RecurringSchedule s,
    List<SeriesRule> rules,
    DateTime from,
    RecurrenceRule newRule,
    Map<String, ValueAnswer> answers,
    List<ValueQuestion> questions,
    String subject,
  ) {
    var out = rules;
    DateTime? until;
    final later = [
      for (final field in const [
        RuleField.recurrence,
        RuleField.shiftDays,
        RuleField.shiftMinutes,
      ])
        ..._laterRules(rules, field, from),
    ]..sort((a, b) => a.startDate.compareTo(b.startDate));
    final replacement = s.withChain(recurrence: newRule, rules: const []);
    for (final rule in later) {
      if (rule.field == RuleField.recurrence) {
        final q = ValueQuestion(
          key: 'overlap:${rule.field.name}:${rule.id}',
          subject: subject,
          field: QuestionField.pattern,
          before:
              'Keep ${(rule.value as RecurrenceRule).displayText} from ${AppDateUtils.formatShortDate(rule.startDate)}',
          after: 'Replace it with ${newRule.displayText}',
          bothAllowed: false,
        );
        questions.add(q);
        if (answers[q.key] == ValueAnswer.after) {
          out = out.where((r) => r.id != rule.id).toList();
          continue;
        }
        until = AppDateUtils.addDays(rule.startDate, -1);
        break;
      }
      // The occurrences the shift governs, as they are or under the new
      // pattern; then the shift itself.
      final replaced = _firstShown(definition, replacement, rule.startDate);
      final occurrences = ValueQuestion(
        key: 'overlap:occurrences:${rule.id}',
        subject: subject,
        field: QuestionField.occurrences,
        before:
            'Keep them as they are (from ${_firstShown(definition, s, rule.startDate)})',
        after: 'Replace with ${newRule.displayText} (from $replaced)',
        bothAllowed: false,
      );
      questions.add(occurrences);
      if (answers[occurrences.key] != ValueAnswer.after) {
        until = AppDateUtils.addDays(rule.startDate, -1);
        break;
      }
      final shift = ValueQuestion(
        key: 'overlap:${rule.field.name}:${rule.id}',
        subject: subject,
        field: QuestionField.shift,
        before:
            'Keep the shift (${_firstShown(definition, replacement, rule.startDate, shift: rule)})',
        after: 'Erase it ($replaced)',
        bothAllowed: false,
      );
      questions.add(shift);
      if (answers[shift.key] == ValueAnswer.after) {
        out = out.where((r) => r.id != rule.id).toList();
      }
    }
    return ScheduleChain.rebuildField(
      rules: out,
      field: RuleField.recurrence,
      startDate: from,
      transform: (_) => newRule,
      baseValue: s.recurrence,
      until: until,
    );
  }

  /// The first occurrence of [chain] on or after [day], shown where the
  /// chain's own rules and [shift] (a rule the chain does not hold) place
  /// it, as a date (a day shift) or a date and time (a clock shift).
  static String _firstShown(
    DefinitionBase definition,
    RecurringSchedule chain,
    DateTime day, {
    SeriesRule? shift,
  }) {
    final anchor = ScheduleChain.nextGeneratedAnchorOnOrAfter(chain, day);
    if (anchor == null) {
      return 'none';
    }
    final state = ScheduleChain.seriesStateOf(chain, definition, anchor);
    final shown = resolveIntents(state, switch (shift?.field) {
      RuleField.shiftDays => OccurrenceIntents(dayDelta: shift!.value as int),
      RuleField.shiftMinutes => OccurrenceIntents(
        minuteDelta: shift!.value as int,
      ),
      _ => OccurrenceIntents.none,
    });
    final date = AppDateUtils.formatShortDate(shown.startDay);
    return switch (shown.timing) {
      TimedTiming(:final startMinutes)
          when shift?.field == RuleField.shiftMinutes =>
        '$date ${AppDateUtils.formatTime(startMinutes)}',
      _ => date,
    };
  }

  /// Writes [delta] into [rules] from [from] forward: a movement composes
  /// onto the shift in force at [from], everything else sets absolutely.
  /// A later dated change of the same field asks keep / replace, plus
  /// combine for a shift or a checklist; unanswered, the later change is
  /// kept and this one applies only up to it.
  static List<SeriesRule> _applyForward({
    required RecurringSchedule series,
    required OccurrenceFields baseFields,
    required List<SeriesRule> rules,
    required DateTime from,
    required OccurrenceIntents delta,
    required OccurrenceTiming baseTiming,
    required String subject,
    required Map<String, ValueAnswer> answers,
    required List<ValueQuestion> questions,
    LabelName? labelName,
  }) {
    var out = rules;
    final inForce = ScheduleChain.seriesIntentsAt(
      series.withChain(recurrence: series.recurrence, rules: rules),
      from,
    );

    void write({
      required RuleField field,
      required Object? newValue,
      required Object? baseValue,
      required QuestionField questionField,
      Object? Function(Object? later)? combine,
    }) {
      final history = HistoryField.values.firstWhere(
        (h) => h.ruleField == field,
      );
      final until = _until(
        field: field,
        rules: out,
        from: from,
        describeNew: history.describe(newValue, labelName: labelName),
        describeOld: (v) => history.describe(v, labelName: labelName),
        questionField: questionField,
        bothAllowed: combine != null,
        subject: subject,
        answers: answers,
        questions: questions,
        remove: (id) => out = out.where((r) => r.id != id).toList(),
      );
      out = ScheduleChain.rebuildField(
        rules: out,
        field: field,
        startDate: from,
        transform: (_) => newValue,
        baseValue: baseValue,
        baseTiming: field.isLength ? baseTiming : null,
        until: until,
        laterTransform: combine,
      );
    }

    if (delta.dayDelta != 0) {
      write(
        field: RuleField.shiftDays,
        newValue: inForce.dayDelta + delta.dayDelta,
        baseValue: 0,
        questionField: QuestionField.shift,
        combine: (later) => (later as int) + delta.dayDelta,
      );
    }
    if (delta.minuteDelta != 0) {
      write(
        field: RuleField.shiftMinutes,
        newValue: inForce.minuteDelta + delta.minuteDelta,
        baseValue: 0,
        questionField: QuestionField.shift,
        combine: (later) => (later as int) + delta.minuteDelta,
      );
    }
    if (delta.timingPin != null) {
      write(
        field: RuleField.timing,
        newValue: delta.timingPin,
        baseValue: baseTiming,
        questionField: QuestionField.timing,
      );
    }
    if (delta.timedDurationMinutes != null) {
      write(
        field: RuleField.timedDurationMinutes,
        newValue: delta.timedDurationMinutes,
        baseValue: null,
        questionField: QuestionField.duration,
      );
    }
    if (delta.allDaySpanDays != null) {
      write(
        field: RuleField.allDaySpanDays,
        newValue: delta.allDaySpanDays,
        baseValue: null,
        questionField: QuestionField.duration,
      );
    }
    for (final entry in delta.pins.entries) {
      if (entry.key == PinField.reminders) {
        // Never a dated rule: a reminders pin stays on its anchor.
        throw ArgumentError('reminders apply to one occurrence only');
      }
      final field = RuleField.values.firstWhere((f) => f.pinField == entry.key);
      final isChecklist = entry.key == PinField.checklist;
      write(
        field: field,
        newValue: entry.value,
        baseValue: ScheduleChain.baseFieldValue(baseFields, entry.key),
        questionField: QuestionField.ofPin(entry.key),
        combine: isChecklist
            ? (later) => _unionChecklist(
                entry.value as List<ChecklistItem>,
                later as List<ChecklistItem>,
              )
            : null,
      );
    }
    return out;
  }

  /// The day before the first later rule of [field] the user chose to keep —
  /// the last day the new change applies to — after asking about every later
  /// rule of the field and removing those answered replace. An unanswered
  /// overlap counts as keep until answered.
  static DateTime? _until({
    required RuleField field,
    required List<SeriesRule> rules,
    required DateTime from,
    required String describeNew,
    required String Function(Object?) describeOld,
    required QuestionField questionField,
    required bool bothAllowed,
    required String subject,
    required Map<String, ValueAnswer> answers,
    required List<ValueQuestion> questions,
    required void Function(String id) remove,
  }) {
    DateTime? until;
    for (final later in _laterRules(rules, field, from)) {
      final key = 'overlap:${field.name}:${later.id}';
      final q = ValueQuestion(
        key: key,
        subject: subject,
        field: questionField,
        before:
            'Keep ${describeOld(later.value)} from ${AppDateUtils.formatShortDate(later.startDate)}',
        after: 'Replace it with $describeNew',
        bothAllowed: bothAllowed,
      );
      questions.add(q);
      switch (answers[key]) {
        case null:
        case ValueAnswer.before:
          until ??= AppDateUtils.addDays(later.startDate, -1);
        case ValueAnswer.after:
          remove(later.id);
        case ValueAnswer.both:
          // Combined by the write's later-segment transform; without one,
          // the answer reads as replace.
          if (!bothAllowed) {
            remove(later.id);
          }
      }
    }
    return until;
  }

  static List<SeriesRule> _laterRules(
    List<SeriesRule> rules,
    RuleField field,
    DateTime from,
  ) =>
      rules.where((r) => r.field == field && r.startDate.isAfter(from)).toList()
        ..sort((a, b) => a.startDate.compareTo(b.startDate));

  /// Both checklists from the later date: the new template plus the later
  /// rule's items it does not carry, by id.
  static List<ChecklistItem> _unionChecklist(
    List<ChecklistItem> newItems,
    List<ChecklistItem> later,
  ) {
    final ids = {for (final i in newItems) i.id};
    return [
      ...newItems,
      for (final i in later)
        if (!ids.contains(i.id)) i,
    ];
  }

  /// A one-off made recurring in place: the edit's recurrence counted from its
  /// stated start date or the one-off's own day, with the edit's fields and
  /// timing overlaid; the series starts there and backfills to today as
  /// overdue.
  static DefinitionBase _madeRecurring(
    DefinitionBase existing,
    OneOffSchedule o,
    DefinitionEdit edit,
    DateTime today,
  ) {
    final proposed = edit.valueOf(EditField.recurrence) as RecurrenceRule?;
    if (proposed == null) {
      throw FormatException(
        existing is TaskDefinition
            ? 'a recurring task needs a recurrence'
            : 'a recurring event needs a recurrence',
      );
    }
    _noWindows(edit);
    final start = edit.valueOf(EditField.startDate) as DateTime? ?? o.date;
    // The start is the first occurrence; when it misses the chosen pattern
    // the base rule says so, unless the edit states the flag itself.
    final includeStart = edit.has(EditField.includeStartDate)
        ? edit.valueOf(EditField.includeStartDate) as bool
        : !ScheduleChain.startOnPattern(proposed, start);
    return existing
        .withFields(_overlay(existing.fields, edit))
        .withTiming(_timing(edit, existing.timing))
        .withSchedule(
          RecurringSchedule(
            startDate: start,
            recurrence: proposed.copyWith(includeStartDate: includeStart),
            rules: const [],
            pausedRanges: _pauses(edit, const [], today),
          ),
        );
  }

  // ── One-off ─────────────────────────────────────────────────────────

  /// The one-off with the edit's fields, timing and date written
  /// directly: a single day keeps no dated history.
  static DefinitionBase _oneOffAfter(
    DefinitionBase existing,
    OneOffSchedule o,
    DefinitionEdit edit,
    DateTime today,
  ) {
    _noWindows(edit);
    final date = edit.has(EditField.date)
        ? (edit.valueOf(EditField.date) as DateTime? ??
              (throw FormatException(
                existing is TaskDefinition
                    ? 'a one-off task needs a date'
                    : 'a one-off event needs a date',
              )))
        : o.date;
    return existing
        .withFields(_overlay(existing.fields, edit))
        .withTiming(_timing(edit, existing.timing))
        .withSchedule(o.withDate(date));
  }

  // ── Shared ──────────────────────────────────────────────────────────

  /// The day an undated pattern change, or a windowed change stating only
  /// an end, applies from: today, or the start date while the series has
  /// not started.
  static DateTime appliesFrom(RecurringSchedule s, DateTime today) =>
      today.isBefore(s.startDate) ? s.startDate : today;

  /// A one-off has no dated history for a windowed change to land in.
  static void _noWindows(DefinitionEdit edit) {
    final first = edit.windowed.firstOrNull;
    if (first != null) {
      throw FormatException(
        '${first.field.name}.from: only an existing series has a dated history',
      );
    }
  }

  /// [fields] with every field the edit sets overlaid; the rest as is.
  static OccurrenceFields _overlay(
    OccurrenceFields fields,
    DefinitionEdit edit,
  ) {
    final pins = <PinField, Object?>{};
    for (final field in const [
      EditField.title,
      EditField.description,
      EditField.labelId,
      EditField.location,
      EditField.checklist,
    ]) {
      if (!edit.has(field)) {
        continue;
      }
      final pin = switch (field) {
        EditField.checklist => PinField.checklist,
        _ => field.pinField!,
      };
      pins[pin] = edit.valueOf(field);
    }
    return pins.isEmpty ? fields : fields.withPins(pins);
  }

  static OccurrenceTiming _timing(
    DefinitionEdit edit,
    OccurrenceTiming current,
  ) => edit.has(EditField.timing)
      ? edit.valueOf(EditField.timing) as OccurrenceTiming
      : current;

  /// The pauses the edit states, or the current ones; plus the archived
  /// span, up to [today], as one window when the edit un-archives a series
  /// whose archive is [unarchiving] (un-archive turns the archived span into
  /// an editable, deletable paused window).
  static List<PauseWindow> _pauses(
    DefinitionEdit edit,
    List<PauseWindow> current,
    DateTime today, {
    ArchiveState? unarchiving,
  }) {
    final stated = edit.has(EditField.pausedRanges)
        ? edit.valueOf(EditField.pausedRanges) as List<PauseWindow>
        : current;
    if (unarchiving != null &&
        edit.has(EditField.archive) &&
        edit.valueOf(EditField.archive) == null) {
      return [
        ...stated,
        PauseWindow(start: unarchiving.archivedOn, end: today),
      ];
    }
    return stated;
  }

  /// Definition-level policies the edit states: reminders and the archive.
  static DefinitionBase _withPolicies(DefinitionBase d, DefinitionEdit edit) {
    final reminders = edit.has(EditField.reminders)
        ? edit.valueOf(EditField.reminders) as List<Reminder>
        : d.reminders;
    final archive = edit.has(EditField.archive)
        ? edit.valueOf(EditField.archive) as ArchiveState?
        : d.archive;
    return switch (d) {
      TaskDefinition t => t.copyWith(
        reminders: reminders,
        archive: archive,
        clearArchive: archive == null,
      ),
      EventDefinition e => e.copyWith(
        reminders: reminders,
        archive: archive,
        clearArchive: archive == null,
      ),
      _ => throw ArgumentError('unknown definition kind: ${d.runtimeType}'),
    };
  }
}
