import '../../data/models/definition_base.dart';
import '../../data/models/event_definition.dart';
import '../../data/models/occurrence.dart';
import '../../data/models/occurrence_records.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/schedule.dart';
import '../../data/models/task_definition.dart';
import '../../shared/utils/date_utils.dart';
import 'label_course.dart';
import 'resolution.dart';
import 'schedule_chain.dart';

/// What hides a series' day: its end, or one of its pauses.
enum SeriesHides { end, pause }

/// The existence and placement function: whether an occurrence exists,
/// where it lands, what fields it has, and whether it is live.
/// [occurrencesBetween] answers for a range, [occurrenceAt] for one
/// anchor, [walkFrom] for a lazy forward walk, [firstViableFrom] for
/// liveness and the nearest occurrence.
///
/// An occurrence exists for exactly two reasons: its schedule generates
/// the anchor (a recurring schedule's chain, or a one-off's single day),
/// or a record makes it exist (facts or a cancellation). An archived
/// definition's completed days are its only days. A record that places its
/// occurrence itself ([OccurrenceIntents.hasOwnPlacement]: a movement, or a
/// timing, a duration or a span of its own) is read where that lands it,
/// however far from its anchor. Candidates found by both paths deduplicate by
/// identity.
///
/// Pure Dart: no Flutter imports, no clock reads.
abstract final class OccurrenceProjector {
  // ── Fetch window ────────────────────────────────────────────────────

  /// The union of every definition's displacement bounds — how far its
  /// timing and its rules can place an occurrence from its anchor — across
  /// [definitions].
  static SeriesDisplacementBounds displacementUnion(
    Iterable<DefinitionBase> definitions,
  ) {
    var bounds = SeriesDisplacementBounds.none;
    for (final d in definitions) {
      bounds = bounds.union(_bounds(d));
    }
    return bounds;
  }

  /// The anchor window a storage fetch must cover so that every anchor
  /// whose placement can touch `[rangeStart, rangeEnd]` — placed by its
  /// definition's timing and series rules alone — is fetched. Rows that place
  /// their occurrence themselves are fetched whatever their anchor, in the same
  /// query, and projected here.
  static (DateTime start, DateTime end) anchorFetchWindow(
    Iterable<DefinitionBase> definitions,
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    final bounds = displacementUnion(definitions);
    final start = AppDateUtils.normalizeDate(rangeStart);
    final end = AppDateUtils.normalizeDate(rangeEnd);
    return (
      AppDateUtils.addDays(start, -(bounds.forwardDays + bounds.spanDays)),
      AppDateUtils.addDays(end, bounds.backwardDays),
    );
  }

  // ── Range projection ────────────────────────────────────────────────

  /// Every occurrence whose placement touches `[rangeStart, rangeEnd]`,
  /// sorted by start instant then title. [records] must include every
  /// row for the definitions that places its occurrence itself plus every
  /// row whose anchor lies in [anchorFetchWindow].
  static List<Occurrence> occurrencesBetween({
    required Iterable<DefinitionBase> definitions,
    required Iterable<OccurrenceRecord> records,
    required DateTime rangeStart,
    required DateTime rangeEnd,
    required String zone,
  }) {
    final start = AppDateUtils.normalizeDate(rangeStart);
    final end = AppDateUtils.normalizeDate(rangeEnd);
    final (fetchStart, fetchEnd) = anchorFetchWindow(definitions, start, end);

    final recordsByKey = {for (final r in records) r.compositeKey: r};
    final recordsByDefinition = <String, List<OccurrenceRecord>>{};
    for (final r in records) {
      (recordsByDefinition[r.definitionId] ??= []).add(r);
    }

    final out = <String, Occurrence>{};
    void emit(Occurrence? o) {
      if (o == null || !o.placement.intersects(start, end)) {
        return;
      }
      out.putIfAbsent(o.identity.key, () => o);
    }

    for (final definition in definitions) {
      // Scheduled candidates. An archived definition's schedule is not
      // walked: only its completed days exist, and those are record-backed.
      if (!definition.isArchived) {
        for (final anchor in _anchorsInRange(
          definition,
          fetchStart,
          fetchEnd,
        )) {
          final key = OccurrenceRecord.buildCompositeKey(definition.id, anchor);
          emit(_scheduledIfExists(definition, anchor, recordsByKey[key], zone));
        }
      }

      // Record-backed candidates: orphans with facts or a cancellation,
      // generated anchors outside the fetch window whose own placement
      // lands them in the range, and an archived definition's completed
      // days.
      for (final record
          in recordsByDefinition[definition.id] ?? const <OccurrenceRecord>[]) {
        if (out.containsKey(record.compositeKey)) {
          continue;
        }
        final generated = _generatesAnchor(definition, record.anchorDate);
        if (generated &&
            !record.intents.hasOwnPlacement &&
            !definition.isArchived) {
          continue; // handled above, or outside the range
        }
        emit(
          occurrenceAt(
            definition,
            anchor: record.anchorDate,
            record: record,
            zone: zone,
          ),
        );
      }
    }

    return out.values.toList()..sort(inOrder);
  }

  /// The order occurrences are listed in: by start instant, then title.
  static int inOrder(Occurrence a, Occurrence b) {
    final byStart = a.placement.startInstant.compareTo(
      b.placement.startInstant,
    );
    return byStart != 0 ? byStart : a.title.compareTo(b.title);
  }

  /// The occurrences of [occurrences] indexed by every day they cover
  /// inside `[rangeStart, rangeEnd]`.
  static Map<DateTime, List<Occurrence>> byDay(
    Iterable<Occurrence> occurrences,
    DateTime rangeStart,
    DateTime rangeEnd,
  ) {
    final start = AppDateUtils.normalizeDate(rangeStart);
    final end = AppDateUtils.normalizeDate(rangeEnd);
    final out = <DateTime, List<Occurrence>>{};
    for (final o in occurrences) {
      var day = o.placement.startDay.isBefore(start)
          ? start
          : o.placement.startDay;
      final last = o.placement.endDay.isAfter(end) ? end : o.placement.endDay;
      while (!day.isAfter(last)) {
        (out[day] ??= []).add(o);
        day = AppDateUtils.addDays(day, 1);
      }
    }
    return out;
  }

  // ── Single occurrences ──────────────────────────────────────────────

  /// The occurrences of [definition] that land on or after [from], walked
  /// forward lazily and yielded in placement order: series anchors from early
  /// enough that a forward series shift cannot hide one, records that place
  /// their occurrence on or after [from] themselves, whatever their anchor, and
  /// orphan records. A one-off's schedule is its single day. Pauses are jumped;
  /// cancelled occurrences are yielded (they exist; the caller decides). Ends
  /// when the schedule ends or pauses open-endedly; a record the walk would
  /// stop short of, its anchor at or past that horizon, is seeded like a moved
  /// one, so a completed day beyond an open pause is listed. An archived
  /// definition's schedule is not walked: its completed days are record-backed.
  ///
  /// With [within], the occurrences anchored where it holds alone: the walk
  /// passes over every other anchor, and ends with the last of them.
  ///
  /// Consumers filter: overdue takes while the placement is on or before
  /// today; liveness asks whether any is viable; reminders take the next few.
  static Iterable<Occurrence> walkFrom(
    DefinitionBase definition, {
    required DateTime from,
    required Map<DateTime, OccurrenceRecord> records,
    required String zone,
    LabelCourse? within,
  }) sync* {
    final start = AppDateUtils.normalizeDate(from);
    bool landsOnOrAfterStart(Occurrence o) => o.placement.landsOnOrAfter(start);

    // Record-backed occurrences the anchor walk does not place: orphans, every
    // row that places its occurrence itself (it is ordered by where that lands
    // it, not by its anchor), every row at or past the open-pause horizon the
    // walk stops at, and every row of an archived definition. Seeded into the
    // ordering buffer up front.
    final bounds = _bounds(definition);
    final horizon = _openEndedPauseStart(definition);
    final walkStart = AppDateUtils.addDays(
      start,
      -(bounds.forwardDays + bounds.spanDays),
    );
    final pending = <Occurrence>[];
    for (final record in records.values) {
      final reachedByWalk =
          !definition.isArchived &&
          _generatesAnchor(definition, record.anchorDate) &&
          !record.intents.hasOwnPlacement &&
          !record.anchorDate.isBefore(walkStart) &&
          !_pastHorizon(record.anchorDate, bounds, horizon);
      if (reachedByWalk || within != null && !within.holds(record.anchorDate)) {
        continue;
      }
      final o = occurrenceAt(
        definition,
        anchor: record.anchorDate,
        record: record,
        zone: zone,
      );
      if (o != null && landsOnOrAfterStart(o)) {
        pending.add(o);
      }
    }
    pending.sort(
      (a, b) => a.placement.startDay.compareTo(b.placement.startDay),
    );

    // A buffered occurrence is safe to yield once no later anchor can land
    // on or before it: later anchors land no earlier than anchor − backward.
    Iterable<Occurrence> flushBefore(DateTime day) sync* {
      while (pending.isNotEmpty &&
          pending.first.placement.startDay.isBefore(day)) {
        yield pending.removeAt(0);
      }
    }

    void insertSorted(Occurrence o) {
      var i = pending.length;
      while (i > 0 &&
          pending[i - 1].placement.startDay.isAfter(o.placement.startDay)) {
        i--;
      }
      pending.insert(i, o);
    }

    if (!definition.isArchived) {
      for (final anchor in _anchorsFrom(
        definition,
        walkStart,
        within: within,
      )) {
        final record = records[anchor];
        if (!(record?.intents.hasOwnPlacement ?? false)) {
          final o = occurrenceAt(
            definition,
            anchor: anchor,
            record: record,
            zone: zone,
          );
          if (o != null && landsOnOrAfterStart(o)) {
            insertSorted(o);
          }
        }
        yield* flushBefore(AppDateUtils.addDays(anchor, -bounds.backwardDays));
      }
    }
    yield* pending;
  }

  /// A series that would place no occurrence is never written: the problem
  /// naming it, or null when the series places a day. Asked of the schedule
  /// alone: the pattern must generate an anchor, and the schedule walk from the
  /// start day must place one; otherwise every day is paused or past the end.
  /// The archive and the phone's zone play no part: the question is the series'
  /// structure.
  static String? emptySeriesProblem(DefinitionBase definition) {
    final s = definition.recurring;
    if (s == null) {
      return null;
    }
    if (ScheduleChain.nextGeneratedAnchorOnOrAfter(s, s.startDate) == null) {
      return 'The series would have no occurrences.';
    }
    return _placedDaysFrom(definition, s.startDate).isEmpty
        ? 'The series would have no occurrences: every day is paused or '
              'past its end.'
        : null;
  }

  /// Whether [definition]'s schedule places a day before [day], pauses aside:
  /// an anchor from the start day on whose own day, after the rules and shifts,
  /// falls before [day]. With none, ending the series before [day] is deleting
  /// it. The schedule alone answers, as for [emptySeriesProblem]; false for a
  /// one-off.
  static bool placesDayBefore(DefinitionBase definition, DateTime day) {
    final s = definition.recurring;
    if (s == null) {
      return false;
    }
    final d = AppDateUtils.normalizeDate(day);
    // No anchor later than this can land before [day].
    final lastAnchor = AppDateUtils.addDays(
      d,
      _bounds(definition).backwardDays - 1,
    );
    var cursor = s.startDate;
    while (true) {
      final anchor = ScheduleChain.nextGeneratedAnchorOnOrAfter(s, cursor);
      if (anchor == null || anchor.isAfter(lastAnchor)) {
        return false;
      }
      if (_resolved(
        definition,
        anchor,
        OccurrenceIntents.none,
      ).startDay.isBefore(d)) {
        return true;
      }
      cursor = AppDateUtils.addDays(anchor, 1);
    }
  }

  /// The backward twin of [walkFrom]: every existing occurrence of
  /// [definition] whose placement starts on or before [from], in
  /// descending order of the day it ends on, lazily and without a
  /// horizon. Anchors are walked backward from `from + backward`; a
  /// buffered occurrence is yielded once no earlier anchor can land on or
  /// after it (earlier anchors end no later than anchor + forward + span).
  /// With [within], the occurrences anchored where it holds alone, as for
  /// [walkFrom].
  static Iterable<Occurrence> walkBackFrom(
    DefinitionBase definition, {
    required DateTime from,
    required Map<DateTime, OccurrenceRecord> records,
    required String zone,
    LabelCourse? within,
  }) sync* {
    final start = AppDateUtils.normalizeDate(from);
    bool startsOnOrBeforeStart(Occurrence o) =>
        !o.placement.startDay.isAfter(start);

    final bounds = _bounds(definition);
    final walkStart = AppDateUtils.addDays(start, bounds.backwardDays);
    final pending = <Occurrence>[];
    for (final record in records.values) {
      final reachedByWalk =
          !definition.isArchived &&
          _generatesAnchor(definition, record.anchorDate) &&
          !record.intents.hasOwnPlacement &&
          !record.anchorDate.isAfter(walkStart);
      if (reachedByWalk || within != null && !within.holds(record.anchorDate)) {
        continue;
      }
      final o = occurrenceAt(
        definition,
        anchor: record.anchorDate,
        record: record,
        zone: zone,
      );
      if (o != null && startsOnOrBeforeStart(o)) {
        pending.add(o);
      }
    }
    pending.sort((a, b) => b.placement.endDay.compareTo(a.placement.endDay));

    Iterable<Occurrence> flushAfter(DateTime day) sync* {
      while (pending.isNotEmpty &&
          pending.first.placement.endDay.isAfter(day)) {
        yield pending.removeAt(0);
      }
    }

    void insertSorted(Occurrence o) {
      var i = pending.length;
      while (i > 0 &&
          pending[i - 1].placement.endDay.isBefore(o.placement.endDay)) {
        i--;
      }
      pending.insert(i, o);
    }

    if (!definition.isArchived) {
      var cursor = walkStart;
      while (true) {
        final anchor = _previousAnchorOnOrBefore(definition, cursor);
        if (anchor == null) {
          break;
        }
        final held = within == null ? anchor : within.onOrBefore(anchor);
        if (held == null) {
          break;
        }
        if (held.isBefore(anchor)) {
          cursor = held;
          continue;
        }
        final record = records[anchor];
        if (!(record?.intents.hasOwnPlacement ?? false)) {
          final o = occurrenceAt(
            definition,
            anchor: anchor,
            record: record,
            zone: zone,
          );
          if (o != null && startsOnOrBeforeStart(o)) {
            insertSorted(o);
          }
        }
        yield* flushAfter(
          AppDateUtils.addDays(
            anchor,
            bounds.forwardDays + bounds.spanDays - 1,
          ),
        );
        cursor = AppDateUtils.addDays(anchor, -1);
      }
    }
    yield* pending;
  }

  // ── By label ────────────────────────────────────────────────────────

  /// The occurrences of [definition] whose placement touches
  /// `[rangeStart, rangeEnd]` and whose label [passes], in placement order:
  /// the forward walk from [rangeStart], no further than the range and no
  /// longer than the label's course allows, so a range is read at the cost of
  /// what it lists. [records] must include every row of the definition that
  /// places its occurrence itself plus every row whose anchor lies in
  /// [anchorFetchWindow].
  static Iterable<Occurrence> passingBetween(
    DefinitionBase definition, {
    required DateTime rangeStart,
    required DateTime rangeEnd,
    required Map<DateTime, OccurrenceRecord> records,
    required String zone,
    required LabelTest passes,
  }) {
    final end = AppDateUtils.normalizeDate(rangeEnd);
    final walk = walkFrom(
      definition,
      from: rangeStart,
      records: records,
      zone: zone,
      within: LabelCourse.where(definition, records.values, passes),
    );
    return walk
        .takeWhile((o) => !o.placement.startDay.isAfter(end))
        .where((o) => passes(o.labelId));
  }

  // ── Days with content ────────────────────────────────────

  /// Up to [count] days strictly after [day] on which [definition] has an
  /// existing occurrence whose label [passes], ascending: the forward walk
  /// from the day after, each occurrence counted on every day it covers from
  /// then on, distinct days taken lazily.
  static List<DateTime> daysWithContentAfter(
    DefinitionBase definition, {
    required DateTime day,
    required int count,
    required Map<DateTime, OccurrenceRecord> records,
    required String zone,
    required LabelTest passes,
  }) {
    final from = AppDateUtils.addDays(AppDateUtils.normalizeDate(day), 1);
    final walk = walkFrom(
      definition,
      from: from,
      records: records,
      zone: zone,
      within: LabelCourse.where(definition, records.values, passes),
    );
    final days = <DateTime>[];
    for (final o in walk.where((o) => passes(o.labelId))) {
      // The walk is in order of start, so the days held up to the last are
      // every day covered that far: this occurrence adds the ones after it.
      var d = o.placement.startDay.isBefore(from) ? from : o.placement.startDay;
      if (days.isNotEmpty && !d.isAfter(days.last)) {
        d = AppDateUtils.addDays(days.last, 1);
      }
      for (; !d.isAfter(o.placement.endDay); d = AppDateUtils.addDays(d, 1)) {
        days.add(d);
        if (days.length == count) {
          return days;
        }
      }
    }
    return days;
  }

  /// Up to [count] days strictly before [day] on which [definition] has an
  /// existing occurrence whose label [passes], descending: the backward twin,
  /// walked over the same anchors in order of the day an occurrence ends on.
  static List<DateTime> daysWithContentBefore(
    DefinitionBase definition, {
    required DateTime day,
    required int count,
    required Map<DateTime, OccurrenceRecord> records,
    required String zone,
    required LabelTest passes,
  }) {
    final from = AppDateUtils.addDays(AppDateUtils.normalizeDate(day), -1);
    final days = <DateTime>[];
    for (final o in walkBackFrom(
      definition,
      from: from,
      records: records,
      zone: zone,
      within: LabelCourse.where(definition, records.values, passes),
    ).where((o) => passes(o.labelId))) {
      var d = o.placement.endDay.isAfter(from) ? from : o.placement.endDay;
      if (days.isNotEmpty && !d.isBefore(days.last)) {
        d = AppDateUtils.addDays(days.last, -1);
      }
      for (
        ;
        !d.isBefore(o.placement.startDay);
        d = AppDateUtils.addDays(d, -1)
      ) {
        days.add(d);
        if (days.length == count) {
          return days;
        }
      }
    }
    return days;
  }

  /// The occurrence of [definition] at [anchor], or null when none exists
  /// there: the anchor is neither generated nor backed by an
  /// existence-worthy record, a pause or the series' end hides a day that
  /// is not completed, or the definition is archived and the day is not
  /// completed.
  static Occurrence? occurrenceAt(
    DefinitionBase definition, {
    required DateTime anchor,
    required OccurrenceRecord? record,
    required String zone,
  }) {
    final a = AppDateUtils.normalizeDate(anchor);
    if (_generatesAnchor(definition, a)) {
      return _scheduledIfExists(definition, a, record, zone);
    }
    return record == null ? null : _orphan(definition, record, zone);
  }

  /// The first viable occurrence — live and generated — of [definition] landing
  /// on or after [from], or null: the one liveness rule (Plans, analytics) and
  /// a live item's nearest occurrence.
  static Occurrence? firstViableFrom(
    DefinitionBase definition, {
    required DateTime from,
    required Map<DateTime, OccurrenceRecord> records,
    required String zone,
  }) => walkFrom(
    definition,
    from: from,
    records: records,
    zone: zone,
  ).where((o) => o.isViable).firstOrNull;

  /// The last existing occurrence of [definition] starting on or before [from],
  /// any status, or null: an ended item's nearest occurrence, the backward
  /// walk's first yield.
  static Occurrence? lastExistingOnOrBefore(
    DefinitionBase definition, {
    required DateTime from,
    required Map<DateTime, OccurrenceRecord> records,
    required String zone,
  }) => walkBackFrom(
    definition,
    from: from,
    records: records,
    zone: zone,
  ).firstOrNull;

  /// The timing the occurrence of [definition] at [anchor] has as placed,
  /// [record]'s pin included, or null when none exists there: what a
  /// completion's stamp follows.
  static OccurrenceTiming? placedTiming(
    DefinitionBase definition, {
    required DateTime anchor,
    required OccurrenceRecord? record,
    required String zone,
  }) => occurrenceAt(
    definition,
    anchor: anchor,
    record: record,
    zone: zone,
  )?.placement.timing;

  // ── The nearest existing anchors ───────────────────────────

  /// The first anchor after [day] whose occurrence exists: the generated
  /// anchors stepped forward, each judged by the one existence function with
  /// the record [recordAt] gives it, until the schedule ends or an open-ended
  /// pause hides every later day. An archived definition's schedule places
  /// nothing.
  static DateTime? nextExistingAnchorAfter(
    DefinitionBase definition, {
    required DateTime day,
    required OccurrenceRecord? Function(DateTime anchor) recordAt,
    required String zone,
  }) {
    if (definition.isArchived) {
      return null;
    }
    final bounds = _bounds(definition);
    final horizon = _openEndedPauseStart(definition);
    var cursor = AppDateUtils.addDays(AppDateUtils.normalizeDate(day), 1);
    while (true) {
      final anchor = _nextAnchorOnOrAfter(definition, cursor);
      if (anchor == null || _pastHorizon(anchor, bounds, horizon)) {
        return null;
      }
      final o = occurrenceAt(
        definition,
        anchor: anchor,
        record: recordAt(anchor),
        zone: zone,
      );
      if (o != null) {
        return anchor;
      }
      cursor = AppDateUtils.addDays(anchor, 1);
    }
  }

  /// The backward twin of [nextExistingAnchorAfter]: the last anchor
  /// before [day] whose occurrence exists. No horizon is needed: no
  /// anchor lies before the schedule's first.
  static DateTime? previousExistingAnchorBefore(
    DefinitionBase definition, {
    required DateTime day,
    required OccurrenceRecord? Function(DateTime anchor) recordAt,
    required String zone,
  }) {
    if (definition.isArchived) {
      return null;
    }
    var cursor = AppDateUtils.addDays(AppDateUtils.normalizeDate(day), -1);
    while (true) {
      final anchor = _previousAnchorOnOrBefore(definition, cursor);
      if (anchor == null) {
        return null;
      }
      final o = occurrenceAt(
        definition,
        anchor: anchor,
        record: recordAt(anchor),
        zone: zone,
      );
      if (o != null) {
        return anchor;
      }
      cursor = AppDateUtils.addDays(anchor, -1);
    }
  }

  // ── Schedule shape ──────────────────────────────────────────────────

  /// How far [d]'s occurrences can be placed from their anchors: by a
  /// series' rules, and by the timing of a series and a one-off alike (a span
  /// of days, a timed day shown in the device zone). A record that places its
  /// occurrence itself is not counted: it is read whatever its anchor.
  static SeriesDisplacementBounds _bounds(DefinitionBase d) =>
      ScheduleChain.displacementBounds(
        d.recurring?.rules ?? const [],
        d.timing,
      );

  /// Whether [d]'s schedule places an anchor on [day]: the chain
  /// generates it, or it is the one-off's day.
  static bool _generatesAnchor(DefinitionBase d, DateTime day) =>
      switch (d.schedule) {
        final RecurringSchedule s => ScheduleChain.generatesAnchor(s, day),
        OneOffSchedule(:final date) => date == AppDateUtils.normalizeDate(day),
      };

  static List<DateTime> _anchorsInRange(
    DefinitionBase d,
    DateTime from,
    DateTime to,
  ) => switch (d.schedule) {
    final RecurringSchedule s => ScheduleChain.generatedAnchorsInRange(
      s,
      from,
      to,
    ),
    OneOffSchedule(:final date) =>
      !date.isBefore(from) && !date.isAfter(to) ? [date] : const [],
  };

  static DateTime? _nextAnchorOnOrAfter(DefinitionBase d, DateTime day) =>
      switch (d.schedule) {
        final RecurringSchedule s => ScheduleChain.nextGeneratedAnchorOnOrAfter(
          s,
          day,
        ),
        OneOffSchedule(:final date) =>
          date.isBefore(AppDateUtils.normalizeDate(day)) ? null : date,
      };

  static DateTime? _previousAnchorOnOrBefore(DefinitionBase d, DateTime day) =>
      switch (d.schedule) {
        final RecurringSchedule s =>
          ScheduleChain.previousGeneratedAnchorOnOrBefore(s, day),
        OneOffSchedule(:final date) =>
          date.isAfter(AppDateUtils.normalizeDate(day)) ? null : date,
      };

  /// Whether no occurrence anchored on or after [anchor] can be shown
  /// before [horizon], the earliest open-ended pause's start: where a
  /// forward walk ends.
  static bool _pastHorizon(
    DateTime anchor,
    SeriesDisplacementBounds bounds,
    DateTime? horizon,
  ) =>
      horizon != null &&
      !AppDateUtils.addDays(anchor, -bounds.backwardDays).isBefore(horizon);

  /// The earliest start of an open-ended pause, or null.
  static DateTime? _openEndedPauseStart(DefinitionBase d) =>
      switch (d.schedule) {
        final RecurringSchedule s =>
          s.pausedRanges
              .where((p) => p.isOpenEnded)
              .map((p) => p.start)
              .fold<DateTime?>(
                null,
                (m, x) => m == null || x.isBefore(m) ? x : m,
              ),
        OneOffSchedule() => null,
      };

  /// [d]'s generated anchors on or after [from], ascending, up to the
  /// open-ended-pause horizon: once no anchor from there on can land before the
  /// earliest open pause's start, nothing later is placed and the walk is over.
  /// With [within], the anchors where it holds alone, ended with the last of
  /// them.
  static Iterable<DateTime> _anchorsFrom(
    DefinitionBase d,
    DateTime from, {
    LabelCourse? within,
  }) sync* {
    final bounds = _bounds(d);
    final horizon = _openEndedPauseStart(d);
    var cursor = from;
    while (true) {
      final anchor = _nextAnchorOnOrAfter(d, cursor);
      if (anchor == null || _pastHorizon(anchor, bounds, horizon)) {
        return;
      }
      final held = within == null ? anchor : within.onOrAfter(anchor);
      if (held == null) {
        return;
      }
      if (held.isAfter(anchor)) {
        cursor = held;
        continue;
      }
      yield anchor;
      cursor = AppDateUtils.addDays(anchor, 1);
    }
  }

  /// The days [d]'s schedule places from [from] on, lazily: each generated
  /// anchor's own placed day, after the rules and shifts, when it is not paused
  /// or past the end. The schedule alone answers: no records, no archive, no
  /// zone.
  static Iterable<DateTime> _placedDaysFrom(
    DefinitionBase d,
    DateTime from,
  ) sync* {
    for (final anchor in _anchorsFrom(d, from)) {
      if (_placed(d, anchor, null) case final state?) {
        yield state.startDay;
      }
    }
  }

  // ── Paths ───────────────────────────────────────────────────────────

  /// A generated anchor: as scheduled, when the schedule places it (the pause
  /// and the end judged on the occurrence's own day, completion excepted); on
  /// an archived definition only when completed.
  static Occurrence? _scheduledIfExists(
    DefinitionBase d,
    DateTime anchor,
    OccurrenceRecord? record,
    String zone,
  ) {
    if (_archiveHides(d, record)) {
      return null;
    }
    final state = _placed(d, anchor, record);
    if (state == null) {
      return null;
    }
    return _build(
      d,
      identity: OccurrenceIdentity(definitionId: d.id, anchorDate: anchor),
      state: state,
      visibility: _visibility(record?.isCancelled ?? false),
      origin:
          record?.origin ??
          (d.isRecurring
              ? OccurrenceOrigin.recurring
              : OccurrenceOrigin.oneOff),
      source: ExistenceSource.schedule,
      record: record,
      zone: zone,
    );
  }

  /// An archived definition's completed days are its only days; every other
  /// day, past or future, is hidden and remembered in its record.
  static bool _archiveHides(DefinitionBase d, OccurrenceRecord? record) =>
      d.isArchived && !_isCompleted(record);

  /// The one placement step: [d]'s anchor [anchor] resolved through the rules
  /// active that day and [record]'s intents, in the definition's own days and
  /// clock, or null when the schedule hides it ([hiddenBy]).
  static ResolvedState? _placed(
    DefinitionBase d,
    DateTime anchor,
    OccurrenceRecord? record,
  ) {
    final state = _resolved(
      d,
      anchor,
      record?.intents ?? OccurrenceIntents.none,
    );
    if (_isCompleted(record)) {
      return state;
    }
    final hidden = switch (d.schedule) {
      final RecurringSchedule s => _hides(s, state.startDay) != null,
      OneOffSchedule() => false,
    };
    return hidden ? null : state;
  }

  /// What hides [d]'s day at [anchor] as [record] places it, or null when it
  /// shows. A pause is a window of calendar days and the series' end (the
  /// chain's one reading of it) is the last placed day; both are judged on the
  /// occurrence's own placed day, after every shift and rollover and before
  /// any zone conversion, so a zoned item's pause is attached to its zone and
  /// a floating item's floats with it. A completed day stays visible. A
  /// one-off has neither.
  static SeriesHides? hiddenBy(
    DefinitionBase d,
    DateTime anchor,
    OccurrenceRecord? record,
  ) {
    if (_isCompleted(record) || d.schedule is! RecurringSchedule) {
      return null;
    }
    final state = _resolved(
      d,
      anchor,
      record?.intents ?? OccurrenceIntents.none,
    );
    return _hides(d.schedule as RecurringSchedule, state.startDay);
  }

  static SeriesHides? _hides(RecurringSchedule s, DateTime startDay) {
    if (s.isPausedOn(startDay)) {
      return SeriesHides.pause;
    }
    if (ScheduleChain.endOf(s) case final end? when startDay.isAfter(end)) {
      return SeriesHides.end;
    }
    return null;
  }

  /// An orphan: a record whose anchor the schedule does not generate. It
  /// exists through its facts or cancellation, resolves through the dated
  /// chain and its own intents, and is hidden while its own day is paused
  /// or past the schedule's end: completion is the sole exception.
  /// Returns null when nothing here makes it exist.
  static Occurrence? _orphan(
    DefinitionBase d,
    OccurrenceRecord record,
    String zone,
  ) {
    if (!record.isExistenceWorthy || _archiveHides(d, record)) {
      return null;
    }
    final state = _placed(d, record.anchorDate, record);
    if (state == null) {
      return null;
    }
    return _build(
      d,
      identity: OccurrenceIdentity(
        definitionId: d.id,
        anchorDate: record.anchorDate,
      ),
      state: state,
      visibility: _visibility(record.isCancelled),
      origin: record.origin,
      source: ExistenceSource.fact,
      record: record,
      zone: zone,
    );
  }

  /// [d]'s base fields and timing on [anchor], with the rules active that
  /// day (a recurring schedule) and then the anchor-local [local] intents
  /// applied.
  static ResolvedState _resolved(
    DefinitionBase d,
    DateTime anchor,
    OccurrenceIntents local,
  ) {
    final base = ResolvedState(
      startDay: anchor,
      timing: d.timing,
      fields: d.fields,
      reminders: d.occurrenceReminders,
    );
    final seriesState = switch (d.schedule) {
      final RecurringSchedule s => resolveIntents(
        base,
        ScheduleChain.seriesIntentsAt(s, anchor),
      ),
      OneOffSchedule() => base,
    };
    return resolveIntents(seriesState, local);
  }

  static OccurrenceVisibility _visibility(bool cancelled) =>
      cancelled ? OccurrenceVisibility.cancelled : OccurrenceVisibility.live;

  static bool _isCompleted(OccurrenceRecord? record) =>
      record is TaskOccurrenceRecord && record.facts.isCompleted;

  /// The kind's occurrence type built from resolved state.
  static Occurrence _build(
    DefinitionBase d, {
    required OccurrenceIdentity identity,
    required ResolvedState state,
    required OccurrenceVisibility visibility,
    required OccurrenceOrigin origin,
    required ExistenceSource source,
    required OccurrenceRecord? record,
    required String zone,
  }) {
    // Resolved in the definition's own days and clock; shown in the device
    // zone.
    final placement = Placement(
      startDay: state.startDay,
      timing: state.timing,
    ).inZone(zone);
    return switch (d) {
      EventDefinition e => EventOccurrence(
        identity: identity,
        resolved: state,
        placement: placement,
        visibility: visibility,
        origin: origin,
        existenceSource: source,
        reminders: state.reminders,
        definition: e,
        fields: state.fields as EventFields,
      ),
      TaskDefinition t => TaskOccurrence(
        identity: identity,
        resolved: state,
        placement: placement,
        visibility: visibility,
        origin: origin,
        existenceSource: source,
        reminders: state.reminders,
        definition: t,
        fields: state.fields as TaskFields,
        facts: (record as TaskOccurrenceRecord?)?.facts ?? TaskFacts.none,
      ),
      _ => throw ArgumentError('unknown definition kind: ${d.runtimeType}'),
    };
  }
}
