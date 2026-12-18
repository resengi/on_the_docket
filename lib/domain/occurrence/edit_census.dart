/// The comparison census: a series write is judged by comparing, for every
/// recorded day, the occurrence as it resolves before and after the change. A
/// day the new schedule does not produce asks what to do with it; a day whose
/// own value differs from a new value the change gives the series there asks
/// which value stands; a hand-moved day now shown on a day the series also
/// produces asks how the two relate. Nothing else asks: a day the new schedule
/// still produces keeps what was recorded on it silently, and a day moved by
/// hand onto a day the new schedule produces, with nothing recorded there, is
/// recognised as already in place.
///
/// Answers turn the census into record writes — a kept occurrence, a move
/// to the next or previous occurrence with a field-by-field merge, an
/// erasure, a re-keying, a cancellation — that the repository persists
/// with the definition in one transaction.
///
/// No Flutter imports of its own; the clock is read only through the date
/// helper's year rule for a day's text.
library;

import 'package:recurrence_kit/recurrence_kit.dart';

import '../../core/constants/app_strings.dart';
import '../../data/models/definition_base.dart';
import '../../data/models/occurrence.dart';
import '../../data/models/occurrence_records.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/schedule.dart';
import '../../data/services/change_set.dart';
import '../../shared/utils/date_utils.dart';
import '../definition_edit.dart';
import 'history_diff.dart';
import 'occurrence_projector.dart';
import 'resolution.dart';
import 'schedule_chain.dart';

/// The count question a cadence divert asks when the rule in effect at
/// the boundary ends after a count: [consumed] anchors already produced
/// by that rule's window, so [remaining] are left of the [count].
final class CountChoice {
  const CountChoice({
    required this.count,
    required this.consumed,
    required this.boundary,
  });

  final int count;
  final int consumed;
  final DateTime boundary;

  int get remaining => count - consumed < 0 ? 0 : count - consumed;
}

enum CountResolution { remaining, fresh }

/// The answers a census is computed under, keyed by question key.
final class CensusAnswers {
  const CensusAnswers({
    this.values = const {},
    this.existence = const {},
    this.collisions = const {},
  });

  final Map<String, ValueAnswer> values;
  final Map<String, ExistenceAnswer> existence;
  final Map<String, CollisionAnswer> collisions;

  /// Whether both answer the given keys the same way.
  bool sameFor(CensusAnswers other, Iterable<String> keys) => keys.every(
    (k) =>
        values[k] == other.values[k] &&
        existence[k] == other.existence[k] &&
        collisions[k] == other.collisions[k],
  );
}

/// What a census concluded: every question it raised (answered or not,
/// so the review keeps showing each with its answer), and the record
/// writes the answers so far imply. [keptDays] become kept-occurrence rules
/// on the definition.
final class CensusOutcome {
  const CensusOutcome({
    this.questions = const [],
    this.recordsToWrite = const [],
    this.recordsToDelete = const {},
    this.keptDays = const [],
  });

  final List<Question> questions;
  final List<OccurrenceRecord> recordsToWrite;
  final Set<String> recordsToDelete;
  final List<DateTime> keptDays;
}

/// One census's working state: the definition's records by anchor, the writes
/// and deletes so far, the questions raised and the days to keep as members.
/// The look-up and the move-onto exist here once.
final class _Census {
  _Census({
    required this.definitionId,
    required Iterable<OccurrenceRecord> records,
    required this.subject,
    required this.answers,
    this.labelName,
  }) : byAnchor = {for (final r in records) r.anchorDate: r};

  final String definitionId;
  final Map<DateTime, OccurrenceRecord> byAnchor;
  final String subject;
  final CensusAnswers answers;

  /// Names a label in a question; a null one leaves the id.
  final LabelName? labelName;
  final questions = <Question>[];
  final writes = <String, OccurrenceRecord>{};
  final deletes = <String>{};
  final kept = <DateTime>[];

  /// The record on [day] as the census has it: a write keyed there,
  /// nothing when the day's key is deleted, else the stored record.
  OccurrenceRecord? at(DateTime day) =>
      writes.values.where((r) => r.anchorDate == day).firstOrNull ??
      (deletes.contains(OccurrenceRecord.buildCompositeKey(definitionId, day))
          ? null
          : byAnchor[day]);

  /// Moves [moving] onto [target]: re-keyed there when the day is empty, merged
  /// into the record there otherwise. The moving record's hand move is spent;
  /// the record already there keeps its own. [keepMovement] carries the moving
  /// record's move onto the result instead (the shift question's "Keep").
  void moveOnto(
    OccurrenceRecord moving,
    DateTime target,
    String scope, {
    bool keepMovement = false,
  }) {
    final there = at(target);
    var merged = there == null
        ? moving.rekeyed(target).withIntents(EditCensus._landed(moving.intents))
        : EditCensus._merge(
            target: there,
            moving: moving,
            scope: scope,
            subject: subject,
            answers: answers.values,
            questions: questions,
            labelName: labelName,
          );
    if (merged != null) {
      if (keepMovement) {
        merged = merged.withIntents(
          merged.intents.copyWith(
            dayDelta: moving.intents.dayDelta,
            minuteDelta: moving.intents.minuteDelta,
          ),
        );
      }
      writes[merged.compositeKey] = merged;
    }
    deletes.add(moving.compositeKey);
  }

  CensusOutcome outcome() => CensusOutcome(
    questions: questions,
    recordsToWrite: writes.values
        .where((r) => !deletes.contains(r.compositeKey))
        .toList(),
    recordsToDelete: deletes,
    keptDays: kept,
  );
}

abstract final class EditCensus {
  // ── Counts at a divert ──────────────────────────────────────────────

  /// The count choice a cadence change at [boundary] must offer, or null
  /// when the rule in effect there does not end after a count or the
  /// cadence is unchanged.
  static CountChoice? countChoice({
    required RecurringSchedule before,
    required DateTime boundary,
    required RecurrenceRule proposed,
  }) {
    final b = AppDateUtils.normalizeDate(boundary);
    final window = ScheduleChain.windowContaining(before, b);
    if (window == null) {
      return null;
    }
    if (!ScheduleChain.cadenceChanged(window.rule, proposed)) {
      return null;
    }
    if (window.rule.end case EndsAfterCount(:final count)) {
      final consumed = b.isAfter(window.start)
          ? RecurrenceEngine.occurrencesInRange(
              window.rule,
              window.cadenceOrigin,
              window.start,
              AppDateUtils.addDays(b, -1),
            ).length
          : 0;
      return CountChoice(count: count, consumed: consumed, boundary: b);
    }
    return null;
  }

  /// [proposed] with its count set per [resolution]; unchanged when there
  /// is no choice to make. A "remaining" of zero yields null: the caller
  /// ends the series before the boundary instead of diverting.
  static RecurrenceRule? applyCountResolution(
    RecurrenceRule proposed,
    CountChoice? choice,
    CountResolution resolution,
  ) {
    if (choice == null) {
      return proposed;
    }
    return switch (resolution) {
      CountResolution.fresh => proposed.copyWith(
        end: EndsAfterCount(choice.count),
      ),
      CountResolution.remaining =>
        choice.remaining == 0
            ? null
            : proposed.copyWith(end: EndsAfterCount(choice.remaining)),
    };
  }

  // ── The comparison ──────────────────────────────────────────────────

  /// Compares [before] and [after] at every recorded day of the definition on
  /// or after [boundary] and applies [answers]. [records] is every record of
  /// the definition. A pinned value asks which stands when the change gives
  /// the series a new value there that the pin differs from. A day the new
  /// pattern dropped asks keep / next / previous / erase, next and previous
  /// being the nearest occurrences that exist under the new pattern around the
  /// day it is shown on, an option with none left off; when a hand move placed
  /// it and it moves on, a second question asks whether the move is kept
  /// relative to its new occurrence or erased. A day merely hidden
  /// (paused, or past an earlier end) is remembered as it is. A hand move onto
  /// a day the series now produces asks keep both / make it that day's / move
  /// back; on a dropped anchor, keep both and move back keep the day as a
  /// member.
  static CensusOutcome compare({
    required DefinitionBase before,
    required DefinitionBase after,
    required Iterable<OccurrenceRecord> records,
    required DateTime boundary,
    required String subject,
    required String zone,
    CensusAnswers answers = const CensusAnswers(),
    LabelName? labelName,
  }) {
    final b = AppDateUtils.normalizeDate(boundary);
    // A moved start: the days before it are settled without a question.
    final movedStart = switch ((before.recurring, after.recurring)) {
      (final x?, final y?) when x.startDate != y.startDate => y.startDate,
      _ => null,
    };
    final c = _Census(
      definitionId: before.id,
      records: records,
      subject: subject,
      answers: answers,
      labelName: labelName,
    );

    for (final record
        in records.toList()
          ..sort((x, y) => x.anchorDate.compareTo(y.anchorDate))) {
      final anchor = record.anchorDate;
      if (anchor.isBefore(b)) {
        continue;
      }
      final customized =
          record.hasFacts || record.isCancelled || !record.intents.isEmpty;
      if (!customized) {
        continue;
      }
      final was = OccurrenceProjector.occurrenceAt(
        before,
        anchor: anchor,
        record: record,
        zone: zone,
      );
      final now = OccurrenceProjector.occurrenceAt(
        after,
        anchor: anchor,
        record: record,
        zone: zone,
      );
      if (was == null) {
        continue;
      }
      final key = record.compositeKey;

      // Its pinned values against what the series now says, asked on every
      // recorded day, dropped or not. A reminders pin is kept without a
      // question.
      var stripped = record;
      for (final entry in record.intents.fieldPins.entries) {
        final field = entry.key;
        final seriesBefore = _seriesValue(before, anchor, field);
        final seriesAfter = _seriesValue(after, anchor, field);
        if (_same(field, seriesBefore, seriesAfter) ||
            _same(field, entry.value, seriesAfter)) {
          continue;
        }
        final q = ValueQuestion(
          key: 'value:$key:${field.name}',
          subject: subject,
          field: QuestionField.ofPin(field),
          before: FieldEdit.describe(
            EditField.ofPin(field),
            entry.value,
            labelName: labelName,
          ),
          after: FieldEdit.describe(
            EditField.ofPin(field),
            seriesAfter,
            labelName: labelName,
          ),
          bothAllowed: false,
          definitionId: record.definitionId,
          day: anchor,
        );
        c.questions.add(q);
        switch (answers.values[q.key]) {
          case null:
          case ValueAnswer.before:
            break;
          case ValueAnswer.after:
          case ValueAnswer.both:
            final pins = Map.of(stripped.intents.pins)..remove(field);
            stripped = stripped.withIntents(
              stripped.intents.copyWith(pins: pins),
            );
        }
      }
      if (!identical(stripped, record)) {
        c.writes[key] = stripped;
      }

      if (movedStart != null && was.resolved.startDay.isBefore(movedStart)) {
        // Before the new start: a completed day stays as a kept day; a pending
        // or skipped one, or an event's, is erased.
        if (record is TaskOccurrenceRecord && record.facts.isCompleted) {
          c.kept.add(anchor);
        } else {
          c.deletes.add(key);
        }
        continue;
      }

      if (_dropped(after, anchor)) {
        // The new pattern does not place this day.
        final shown = was.resolved.startDay;
        if (record.intents.hasMovement && shown != anchor) {
          final ownThere = OccurrenceProjector.occurrenceAt(
            after,
            anchor: shown,
            record: c.at(shown),
            zone: zone,
          );
          if (ownThere != null) {
            if (c.at(shown) == null) {
              // Already in place — re-keyed, the hand move dropped.
              c.writes[OccurrenceRecord.buildCompositeKey(before.id, shown)] =
                  stripped.rekeyed(shown).withIntents(_landed(record.intents));
              c.deletes.add(key);
            } else {
              _collision(
                c,
                key: 'collide:$key',
                moved: was,
                own: ownThere,
                record: stripped,
                dropped: true,
              );
            }
            continue;
          }
        }
        // Next and previous: the nearest occurrences that exist under the new
        // pattern around the day this one is shown on.
        final next = OccurrenceProjector.nextExistingAnchorAfter(
          after,
          day: shown,
          recordAt: c.at,
          zone: zone,
        );
        final previous = OccurrenceProjector.previousExistingAnchorBefore(
          after,
          day: shown,
          recordAt: c.at,
          zone: zone,
        );
        final q = ExistenceQuestion(
          key: 'exist:$key',
          subject: subject,
          occurrence: was,
          shownDay: shown,
          nextDay: next,
          previousDay: previous,
          definitionId: record.definitionId,
          day: shown,
        );
        c.questions.add(q);
        final target = switch (answers.existence[q.key]) {
          ExistenceAnswer.next => next,
          ExistenceAnswer.previous => previous,
          _ => null,
        };
        switch (answers.existence[q.key]) {
          case null:
            break;
          case ExistenceAnswer.keep:
            c.kept.add(anchor);
          case ExistenceAnswer.erase:
            c.deletes.add(key);
          case ExistenceAnswer.next:
          case ExistenceAnswer.previous:
            if (target == null) {
              break;
            }
            if (!record.intents.hasMovement) {
              c.moveOnto(stripped, target, 'exist:$key');
              break;
            }
            // A hand-moved occurrence: keep the move relative to its new
            // occurrence, or erase it.
            final shift = ValueQuestion(
              key: 'shift:$key',
              subject: subject,
              field: QuestionField.move,
              before: 'Keep (${_landing(after, target, stripped.intents)})',
              after:
                  'Erase (${_landing(after, target, _landed(stripped.intents))})',
              bothAllowed: false,
              definitionId: record.definitionId,
              day: target,
            );
            c.questions.add(shift);
            switch (answers.values[shift.key]) {
              case null:
                break;
              case ValueAnswer.before:
                c.moveOnto(stripped, target, 'exist:$key', keepMovement: true);
              case ValueAnswer.after:
              case ValueAnswer.both:
                c.moveOnto(stripped, target, 'exist:$key');
            }
        }
        continue;
      }

      // A hand-moved day now shown on a day the series also produces, where it
      // did not before. A hidden occurrence (paused or past an end date on its
      // shown day) is remembered as it is.
      if (now == null) {
        continue;
      }
      final shownNow = now.resolved.startDay;
      if (record.intents.hasMovement && shownNow != anchor) {
        final ownNow = OccurrenceProjector.occurrenceAt(
          after,
          anchor: shownNow,
          record: c.at(shownNow),
          zone: zone,
        );
        final ownBefore = OccurrenceProjector.occurrenceAt(
          before,
          anchor: was.resolved.startDay,
          record: c.byAnchor[was.resolved.startDay],
          zone: zone,
        );
        final collidedBefore =
            ownBefore != null && was.resolved.startDay != anchor;
        if (ownNow != null && !collidedBefore) {
          _collision(
            c,
            key: 'collide:$key',
            moved: now,
            own: ownNow,
            record: c.writes[key] ?? record,
            dropped: false,
          );
        }
      }
    }

    return c.outcome();
  }

  /// A local move onto a day the series produces, as a single-day edit
  /// makes it. [moved] is the occurrence as it will land; [own] the day's
  /// own.
  static CensusOutcome collision({
    required DefinitionBase definition,
    required OccurrenceRecord record,
    required Occurrence moved,
    required Occurrence own,
    required Iterable<OccurrenceRecord> records,
    required String subject,
    CensusAnswers answers = const CensusAnswers(),
    LabelName? labelName,
  }) {
    final c = _Census(
      definitionId: definition.id,
      records: records,
      subject: subject,
      answers: answers,
      labelName: labelName,
    );
    c.writes[record.compositeKey] = record;
    _collision(
      c,
      key: 'collide:${record.compositeKey}',
      moved: moved,
      own: own,
      record: record,
      dropped: false,
    );
    return c.outcome();
  }

  /// The collision question and its answer. [dropped] says the new pattern does
  /// not place the record's anchor (the pattern-change path): keep both and
  /// move back then keep the day as a member of the series, the record and its
  /// move left as they are, or the move spent.
  static void _collision(
    _Census c, {
    required String key,
    required Occurrence moved,
    required Occurrence own,
    required OccurrenceRecord record,
    required bool dropped,
  }) {
    final q = CollisionQuestion(
      key: key,
      subject: c.subject,
      moved: moved,
      own: own,
      definitionId: moved.definitionId,
      day: own.anchorDate,
    );
    c.questions.add(q);
    switch (c.answers.collisions[key]) {
      case null:
        break;
      case CollisionAnswer.keepBoth:
        if (dropped) {
          c.kept.add(record.anchorDate);
        }
      case CollisionAnswer.moveBack:
        if (dropped) {
          c.kept.add(record.anchorDate);
        }
        c.writes[record.compositeKey] = record.withIntents(
          _landed(record.intents),
        );
      case CollisionAnswer.makeThatDays:
        // The original day stays as a cancelled member; what was recorded
        // on the moved occurrence merges into that day's own.
        c.moveOnto(record, own.anchorDate, key);
        c.writes[record.compositeKey] = _cancelledShell(record);
        c.deletes.remove(record.compositeKey);
    }
  }

  // ── The merge ───────────────────────────────────────────────────────

  /// [moving]'s facts and pins onto [target] as two records landing on one day
  /// are merged, under [answers] keyed `merge:<scope>:<what>`; the record is
  /// null while a question is unanswered. The revive of a series from its
  /// one-off merges this way.
  static ({OccurrenceRecord? record, List<Question> questions}) merge({
    required OccurrenceRecord target,
    required OccurrenceRecord moving,
    required String scope,
    required String subject,
    Map<String, ValueAnswer> answers = const {},
    LabelName? labelName,
  }) {
    final questions = <Question>[];
    final record = _merge(
      target: target,
      moving: moving,
      scope: scope,
      subject: subject,
      answers: answers,
      questions: questions,
      labelName: labelName,
    );
    return (record: record, questions: questions);
  }

  /// [moving]'s facts and pins onto [target]: status and ticks ask when both
  /// have them and they differ; two completions ask which day; a note asks
  /// when both are present and different, else the one present is carried; the
  /// completed-on stamp follows the kept status; pins union, a pin both set
  /// differently asks. Null while a merge question is unanswered.
  static OccurrenceRecord? _merge({
    required OccurrenceRecord target,
    required OccurrenceRecord moving,
    required String scope,
    required String subject,
    required Map<String, ValueAnswer> answers,
    required List<Question> questions,
    LabelName? labelName,
  }) {
    var complete = true;
    ValueAnswer? ask(
      String what,
      QuestionField field,
      String before,
      String after,
    ) {
      final key = 'merge:$scope:$what';
      final a = answers[key];
      questions.add(
        ValueQuestion(
          key: key,
          subject: subject,
          field: field,
          before: before,
          after: after,
          bothAllowed: false,
          definitionId: target.definitionId,
          day: target.anchorDate,
          joinedDays: [moving.anchorDate, target.anchorDate],
        ),
      );
      if (a == null) {
        complete = false;
      }
      return a;
    }

    final pins = Map<PinField, Object?>.of(target.intents.pins);
    for (final entry in moving.intents.pins.entries) {
      final field = entry.key;
      if (!pins.containsKey(field)) {
        pins[field] = entry.value;
        continue;
      }
      if (_same(field, pins[field], entry.value)) {
        continue;
      }
      final a = ask(
        field.name,
        QuestionField.ofPin(field),
        FieldEdit.describe(
          EditField.ofPin(field),
          pins[field],
          labelName: labelName,
        ),
        FieldEdit.describe(
          EditField.ofPin(field),
          entry.value,
          labelName: labelName,
        ),
      );
      if (a == ValueAnswer.after) {
        pins[field] = entry.value;
      }
    }
    final intents = target.intents.copyWith(pins: pins);

    if (target is! TaskOccurrenceRecord || moving is! TaskOccurrenceRecord) {
      if (!complete) {
        return null;
      }
      return target
          .withIntents(intents)
          .withCancelled(target.isCancelled && moving.isCancelled);
    }
    final t = target.facts;
    final m = moving.facts;

    var status = t.status;
    var completedOn = t.completedOn;
    if (m.status != TaskStatus.pending) {
      if (t.status == TaskStatus.pending) {
        status = m.status;
        completedOn = m.completedOn;
      } else if (t.status != m.status) {
        final a = ask(
          'status',
          QuestionField.status,
          describeStatus(t),
          describeStatus(m),
        );
        if (a == ValueAnswer.after) {
          status = m.status;
          completedOn = m.completedOn;
        }
      } else if (status == TaskStatus.completed &&
          t.completedOn != m.completedOn) {
        final a = ask(
          'completedOn',
          QuestionField.completion,
          describeDay(t.completedOn),
          describeDay(m.completedOn),
        );
        if (a == ValueAnswer.after) {
          completedOn = m.completedOn;
        }
      }
    }

    var note = t.note;
    if (m.hasNote) {
      if (!t.hasNote) {
        note = m.note;
      } else if (t.note != m.note) {
        final a = ask('note', QuestionField.note, t.note!, m.note!);
        if (a == ValueAnswer.after) {
          note = m.note;
        }
      }
    }

    var checklistState = t.checklistState;
    var custom = t.occurrenceChecklistItems;
    final targetTicks =
        t.hasChecklistState || t.occurrenceChecklistItems.isNotEmpty;
    final movingTicks =
        m.hasChecklistState || m.occurrenceChecklistItems.isNotEmpty;
    if (movingTicks) {
      if (!targetTicks) {
        checklistState = m.checklistState;
        custom = m.occurrenceChecklistItems;
      } else if (!_sameTicks(t, m)) {
        final a = ask(
          'ticks',
          QuestionField.checklistState,
          describeTicks(t),
          describeTicks(m),
        );
        if (a == ValueAnswer.after) {
          checklistState = m.checklistState;
          custom = m.occurrenceChecklistItems;
        }
      }
    }
    if (!complete) {
      return null;
    }
    return target
        .copyWith(
          intents: intents,
          facts: TaskFacts(
            status: status,
            completedOn: status == TaskStatus.completed ? completedOn : null,
            note: note,
            checklistState: checklistState,
            occurrenceChecklistItems: custom,
          ),
        )
        .withCancelled(target.isCancelled && moving.isCancelled);
  }

  // ── Helpers ─────────────────────────────────────────────────────────

  /// [on], a completion's day, for people: a UTC instant on the device
  /// zone's day, a day as it is, "(none)" for no completion. The census's
  /// merge and the restore's record rows describe it with this.
  static String describeDay(DateTime? on) => switch (on) {
    null => '(none)',
    final d => AppDateUtils.formatShortDate(
      TaskFacts.completionIn(d, AppDateUtils.deviceZone).day,
    ),
  };

  /// A task occurrence's status for a question, a completion with its day:
  /// "completed on Oct 3", "skipped". The census's merge and the restore's
  /// record rows describe it with this.
  static String describeStatus(TaskFacts f) => switch (f.status) {
    TaskStatus.completed => 'completed on ${describeDay(f.completedOn)}',
    TaskStatus.skipped => 'skipped',
    TaskStatus.pending => 'pending',
  };

  /// The intents of a record that has landed where it is keyed: the hand
  /// move is spent, the rest stays.
  static OccurrenceIntents _landed(OccurrenceIntents intents) =>
      intents.copyWith(dayDelta: 0, minuteDelta: 0);

  /// The record left on a day whose occurrence became another day's: a
  /// cancelled member with nothing else recorded.
  static OccurrenceRecord _cancelledShell(OccurrenceRecord r) => switch (r) {
    TaskOccurrenceRecord t => t.copyWith(
      intents: OccurrenceIntents.none,
      facts: TaskFacts.none,
      isCancelled: true,
    ),
    EventOccurrenceRecord e => e.copyWith(
      intents: OccurrenceIntents.none,
      isCancelled: true,
    ),
  };

  /// Whether [after]'s pattern dropped [anchor] as a member of the series:
  /// still recurring, producing later anchors, but not placing this one. A
  /// series that ended before the anchor (an earlier end date, an exhausted
  /// count, a conversion to one-off) and a pause hide the occurrence and
  /// remember it, without a question.
  static bool _dropped(DefinitionBase after, DateTime anchor) {
    final s = after.recurring;
    if (s == null) {
      return false;
    }
    if (ScheduleChain.generatesAnchor(s, anchor)) {
      return false;
    }
    return ScheduleChain.nextGeneratedAnchorOnOrAfter(s, anchor) != null;
  }

  /// Where a record keyed to [anchor] with [intents] would be shown, as
  /// a date (a day move), a time (a clock move) or both.
  static String _landing(
    DefinitionBase d,
    DateTime anchor,
    OccurrenceIntents intents,
  ) {
    final state = ScheduleChain.seriesStateOn(d, anchor);
    final resolved = resolveIntents(state, intents);
    final day = AppDateUtils.formatShortDate(resolved.startDay);
    final minutes = switch (resolved.timing) {
      TimedTiming(:final startMinutes) => AppDateUtils.formatTime(startMinutes),
      _ => null,
    };
    if (minutes != null && intents.minuteDelta != 0) {
      return intents.dayDelta == 0 ? minutes : '$day $minutes';
    }
    return day;
  }

  static Object? _seriesValue(
    DefinitionBase d,
    DateTime anchor,
    PinField field,
  ) {
    return ScheduleChain.baseFieldValue(
      ScheduleChain.seriesStateOn(d, anchor).fields,
      field,
    );
  }

  static bool _same(PinField field, Object? a, Object? b) =>
      OccurrenceIntents.pinValueEqual(field, a, b);

  static bool _sameTicks(TaskFacts a, TaskFacts b) =>
      _tickSignature(a) == _tickSignature(b);

  static String _tickSignature(TaskFacts f) =>
      '${f.checklistState.map((s) => '${s.itemId}=${s.status.name}').join(',')}|'
      '${f.occurrenceChecklistItems.map((i) => '${i.text}=${i.status.name}').join(',')}';

  /// A task occurrence's ticks for a question: "2 ticks, 1 own item".
  static String describeTicks(TaskFacts f) {
    final done = f.checklistState.length;
    final own = f.occurrenceChecklistItems.length;
    return '${AppStrings.plural(done, 'tick')}'
        '${own == 0 ? '' : ', ${AppStrings.plural(own, 'own item')}'}';
  }
}
