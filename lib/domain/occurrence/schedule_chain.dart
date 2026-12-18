/// Everything a recurring schedule's rule chain means: which cadence governs
/// which days, which anchors exist, what the series expresses at an
/// anchor, when it ends, and how a forward edit is written into the
/// chain. Anchors are walked on the recurrence's own lattice through
/// `RecurrenceEngine`; no day is ever scanned.
///
/// Pure Dart: no Flutter imports, no clock reads.
library;

import 'package:recurrence_kit/recurrence_kit.dart';

import '../../data/models/definition_base.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/schedule.dart';
import '../../data/models/series_rule.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/zone_clock.dart';
import 'resolution.dart';

/// A span of days governed by one cadence counted from one date: the base
/// recurrence counted from the schedule's start date, or a recurrence
/// rule's value counted from the rule's start date. [start] is where the
/// window begins producing; [cadenceOrigin] is where its cadence counts
/// from, which differs for a base window resumed after a closed rule
/// window and for a rule window dated before the start. [end] is
/// inclusive; null is open-ended.
final class ScheduleWindow {
  const ScheduleWindow({
    required this.start,
    required this.end,
    required this.cadenceOrigin,
    required this.rule,
    required this.isBase,
  });

  final DateTime start;
  final DateTime? end;
  final DateTime cadenceOrigin;
  final RecurrenceRule rule;
  final bool isBase;

  bool contains(DateTime day) =>
      !day.isBefore(start) && (end == null || !day.isAfter(end!));
}

/// The occurrence counts of one window and of a whole chain, for the
/// editor's "N total · M remaining" line and its per-window breakdown.
final class WindowCounts {
  const WindowCounts({
    required this.window,
    required this.total,
    required this.remaining,
  });

  final ScheduleWindow window;

  /// Anchors the window produces over its whole extent; null when it is
  /// unbounded.
  final int? total;

  /// Anchors on or after the reference day; null when unbounded.
  final int? remaining;
}

final class ChainCounts {
  const ChainCounts({
    required this.windows,
    required this.total,
    required this.remaining,
  });

  final List<WindowCounts> windows;
  final int? total;
  final int? remaining;
}

/// How far a definition's timing and a series' own rules can move an anchor
/// and how long a span they can produce, at most — a widening of a record
/// fetch large enough that every anchor whose resolved placement can touch a
/// range is inside the fetch.
final class SeriesDisplacementBounds {
  const SeriesDisplacementBounds({
    required this.forwardDays,
    required this.backwardDays,
    required this.spanDays,
  });

  static const none = SeriesDisplacementBounds(
    forwardDays: 0,
    backwardDays: 0,
    spanDays: 0,
  );

  final int forwardDays;
  final int backwardDays;
  final int spanDays;

  SeriesDisplacementBounds union(SeriesDisplacementBounds other) =>
      SeriesDisplacementBounds(
        forwardDays: forwardDays > other.forwardDays
            ? forwardDays
            : other.forwardDays,
        backwardDays: backwardDays > other.backwardDays
            ? backwardDays
            : other.backwardDays,
        spanDays: spanDays > other.spanDays ? spanDays : other.spanDays,
      );
}

abstract final class ScheduleChain {
  // ── Windows ─────────────────────────────────────────────────────────

  /// The chain as consecutive windows from the schedule's start date onward.
  /// Recurrence rules govern their own spans; the base cadence fills every
  /// gap, including the open tail after the last closed rule. A rule dated
  /// before the start (a start set after it) keeps its date as its cadence
  /// origin but governs nothing before the start.
  static List<ScheduleWindow> windowsOf(RecurringSchedule s) {
    final ruleWindows =
        s.rules.where((r) => r.field == RuleField.recurrence).toList()
          ..sort((a, b) => a.startDate.compareTo(b.startDate));
    final windows = <ScheduleWindow>[];
    var cursor = s.startDate;
    for (final r in ruleWindows) {
      if (r.endDate case final end? when end.isBefore(cursor)) {
        continue;
      }
      if (r.startDate.isAfter(cursor)) {
        windows.add(_base(s, cursor, AppDateUtils.addDays(r.startDate, -1)));
      }
      windows.add(
        ScheduleWindow(
          start: r.startDate.isBefore(cursor) ? cursor : r.startDate,
          end: r.endDate,
          cadenceOrigin: r.startDate,
          rule: r.value as RecurrenceRule,
          isBase: false,
        ),
      );
      if (r.endDate == null) {
        return windows;
      }
      cursor = AppDateUtils.addDays(r.endDate!, 1);
    }
    windows.add(_base(s, cursor, null));
    return windows;
  }

  static ScheduleWindow _base(
    RecurringSchedule s,
    DateTime start,
    DateTime? end,
  ) => ScheduleWindow(
    start: start,
    end: end,
    cadenceOrigin: s.startDate,
    rule: s.recurrence,
    isBase: true,
  );

  static ScheduleWindow? windowContaining(RecurringSchedule s, DateTime day) {
    final d = AppDateUtils.normalizeDate(day);
    for (final w in windowsOf(s)) {
      if (w.contains(d)) {
        return w;
      }
    }
    return null;
  }

  /// The cadence in effect on [day] (the base when no window covers it,
  /// which is only the case before the start date).
  static RecurrenceRule effectiveRecurrenceOn(
    RecurringSchedule s,
    DateTime day,
  ) => windowContaining(s, day)?.rule ?? s.recurrence;

  // ── Anchors ─────────────────────────────────────────────────────────

  /// The days kept as members of the series by kept-occurrence rules, up to the
  /// series' end: a kept day past it is ended like any other day, its rule left
  /// in place.
  static Iterable<DateTime> keptDays(RecurringSchedule s) {
    final end = endOf(s);
    return s.rules
        .where(
          (r) =>
              r.field == RuleField.keptOccurrence &&
              (end == null || !r.startDate.isAfter(end)),
        )
        .map((r) => r.startDate);
  }

  /// Whether the schedule places an anchor on [day]: the pattern in force
  /// produces it, or a kept-occurrence rule keeps it, up to the series'
  /// end ([keptDays]). Pauses act on the shown day and are the existence
  /// function's business (`OccurrenceProjector`), not the schedule's.
  static bool generatesAnchor(RecurringSchedule s, DateTime day) {
    final d = AppDateUtils.normalizeDate(day);
    final w = windowContaining(s, d);
    return (w != null &&
            RecurrenceEngine.occursOnDate(w.rule, d, w.cadenceOrigin)) ||
        keptDays(s).contains(d);
  }

  /// Every anchor the schedule places in `[start, end]`, ascending: the
  /// windows' occurrences plus the kept days.
  static List<DateTime> generatedAnchorsInRange(
    RecurringSchedule s,
    DateTime start,
    DateTime end,
  ) {
    final from = AppDateUtils.normalizeDate(start);
    final to = AppDateUtils.normalizeDate(end);
    if (to.isBefore(from)) {
      return const [];
    }
    final out = <DateTime>{};
    for (final w in windowsOf(s)) {
      final ws = w.start.isAfter(from) ? w.start : from;
      final we = w.end == null || w.end!.isAfter(to) ? to : w.end!;
      if (we.isBefore(ws)) {
        continue;
      }
      out.addAll(
        RecurrenceEngine.occurrencesInRange(w.rule, w.cadenceOrigin, ws, we),
      );
    }
    for (final k in keptDays(s)) {
      if (!k.isBefore(from) && !k.isAfter(to)) {
        out.add(k);
      }
    }
    return out.toList()..sort();
  }

  /// The first anchor the schedule places on or after [day], or null when
  /// none can exist. Terminates without a horizon: each window is finite
  /// or the engine answers for its open tail; kept days are a finite set.
  static DateTime? nextGeneratedAnchorOnOrAfter(
    RecurringSchedule s,
    DateTime day,
  ) {
    final d = AppDateUtils.normalizeDate(day);
    DateTime? next;
    for (final w in windowsOf(s)) {
      if (w.end != null && w.end!.isBefore(d)) {
        continue;
      }
      final cursor = w.start.isAfter(d) ? w.start : d;
      final n = RecurrenceEngine.nextOccurrenceOnOrAfter(
        w.rule,
        w.cadenceOrigin,
        cursor,
      );
      if (n != null && (w.end == null || !n.isAfter(w.end!))) {
        next = n;
        break;
      }
    }
    for (final k in keptDays(s)) {
      if (!k.isBefore(d) && (next == null || k.isBefore(next))) {
        next = k;
      }
    }
    return next;
  }

  /// The last anchor the schedule places on or before [day], or null when
  /// none exists: the backward twin of [nextGeneratedAnchorOnOrAfter].
  /// Terminates without a horizon: no window starts before the base
  /// anchor, and kept days are a finite set.
  static DateTime? previousGeneratedAnchorOnOrBefore(
    RecurringSchedule s,
    DateTime day,
  ) {
    final d = AppDateUtils.normalizeDate(day);
    DateTime? previous;
    for (final w in windowsOf(s).reversed) {
      if (w.start.isAfter(d)) {
        continue;
      }
      final cursor = w.end != null && w.end!.isBefore(d) ? w.end! : d;
      final n = RecurrenceEngine.previousOccurrenceOnOrBefore(
        w.rule,
        w.cadenceOrigin,
        cursor,
      );
      if (n != null && !n.isBefore(w.start)) {
        previous = n;
        break;
      }
    }
    for (final k in keptDays(s)) {
      if (!k.isAfter(d) && (previous == null || k.isAfter(previous))) {
        previous = k;
      }
    }
    return previous;
  }

  // ── Counts ──────────────────────────────────────────────────────────

  /// Per-window and whole-chain anchor counts, pause not consulted
  /// (paused anchors were scheduled and consume a count). Unbounded
  /// windows report null.
  static ChainCounts counts(RecurringSchedule s, DateTime today) {
    final t = AppDateUtils.normalizeDate(today);
    final perWindow = <WindowCounts>[];
    final kept = keptDays(s).toList();
    int? total = kept.length;
    int? remaining = kept.where((k) => !k.isBefore(t)).length;
    for (final w in windowsOf(s)) {
      final windowEnd =
          w.end ?? RecurrenceEngine.lastOccurrence(w.rule, w.cadenceOrigin);
      if (windowEnd == null) {
        perWindow.add(WindowCounts(window: w, total: null, remaining: null));
        total = null;
        remaining = null;
        continue;
      }
      final all = windowEnd.isBefore(w.start)
          ? 0
          : RecurrenceEngine.occurrencesInRange(
              w.rule,
              w.cadenceOrigin,
              w.start,
              windowEnd,
            ).length;
      final from = w.start.isAfter(t) ? w.start : t;
      final rem = windowEnd.isBefore(from)
          ? 0
          : RecurrenceEngine.occurrencesInRange(
              w.rule,
              w.cadenceOrigin,
              from,
              windowEnd,
            ).length;
      perWindow.add(WindowCounts(window: w, total: all, remaining: rem));
      if (total != null) {
        total += all;
      }
      if (remaining != null) {
        remaining += rem;
      }
    }
    return ChainCounts(windows: perWindow, total: total, remaining: remaining);
  }

  // ── Series intents ──────────────────────────────────────────────────

  /// The first rule of [field] active on [date], or null.
  static SeriesRule? activeRule(
    List<SeriesRule> rules,
    DateTime date,
    RuleField field,
  ) {
    for (final r in rules) {
      if (r.field == field && r.containsDate(date)) {
        return r;
      }
    }
    return null;
  }

  /// What the series expresses at [anchor] beyond the definition's own
  /// values: the active rules folded into one intent set.
  static OccurrenceIntents seriesIntentsAt(
    RecurringSchedule s,
    DateTime anchor,
  ) {
    final a = AppDateUtils.normalizeDate(anchor);
    final pins = <PinField, Object?>{};
    for (final field in RuleField.values) {
      final pin = field.pinField;
      if (pin == null) {
        continue;
      }
      final r = activeRule(s.rules, a, field);
      if (r != null) {
        pins[pin] = r.value;
      }
    }
    return OccurrenceIntents(
      timingPin:
          activeRule(s.rules, a, RuleField.timing)?.value as OccurrenceTiming?,
      dayDelta:
          (activeRule(s.rules, a, RuleField.shiftDays)?.value as int?) ?? 0,
      minuteDelta:
          (activeRule(s.rules, a, RuleField.shiftMinutes)?.value as int?) ?? 0,
      timedDurationMinutes:
          activeRule(s.rules, a, RuleField.timedDurationMinutes)?.value as int?,
      allDaySpanDays:
          activeRule(s.rules, a, RuleField.allDaySpanDays)?.value as int?,
      pins: pins,
    );
  }

  /// The series-resolved state of [d] on [day]: its base fields and
  /// timing with every rule active that day applied — what an editor
  /// shows for "today" and what a forward edit diverges from. A one-off
  /// is its fields on its day.
  static ResolvedState seriesStateOn(DefinitionBase d, DateTime day) =>
      switch (d.schedule) {
        final RecurringSchedule s => seriesStateOf(s, d, day),
        OneOffSchedule(:final date) => ResolvedState(
          startDay: date,
          timing: d.timing,
          fields: d.fields,
          reminders: d.occurrenceReminders,
        ),
      };

  /// The state schedule [s] resolves to on [day] — [base]'s fields,
  /// timing and occurrence reminders with every rule active that day
  /// applied. [s] need not be [base]'s stored schedule: a chain being
  /// built is resolved against the definition it will belong to.
  static ResolvedState seriesStateOf(
    RecurringSchedule s,
    DefinitionBase base,
    DateTime day,
  ) {
    final t = AppDateUtils.normalizeDate(day);
    return resolveIntents(
      ResolvedState(
        startDay: t,
        timing: base.timing,
        fields: base.fields,
        reminders: base.occurrenceReminders,
      ),
      seriesIntentsAt(s, t),
    );
  }

  // ── Displacement bounds ─────────────────────────────────────────────

  /// Upper bounds on how far a definition's anchor can be placed from its day
  /// and how long a span it can have, from the base timing and every value in
  /// [rules], a series' chain; a one-off has none, and its timing alone
  /// answers. A timed occurrence is placed in the device zone, which moves a
  /// shown day by up to [ZoneClock.maxDayShift] either way: that many days are
  /// added to both directions when any timing is timed.
  static SeriesDisplacementBounds displacementBounds(
    List<SeriesRule> rules,
    OccurrenceTiming baseTiming,
  ) {
    var forward = 0;
    var backward = 0;
    var span = baseTiming.endDayOffset;
    var minutesForward = 0;
    var minutesBackward = 0;
    var timed = baseTiming is TimedTiming;
    for (final r in rules) {
      switch (r.field) {
        case RuleField.shiftDays:
          final v = r.value as int;
          if (v > forward) {
            forward = v;
          }
          if (-v > backward) {
            backward = -v;
          }
        case RuleField.shiftMinutes:
          final v = r.value as int;
          if (v > minutesForward) {
            minutesForward = v;
          }
          if (-v > minutesBackward) {
            minutesBackward = -v;
          }
        case RuleField.timing:
          final timing = r.value as OccurrenceTiming;
          timed = timed || timing is TimedTiming;
          final t = timing.endDayOffset;
          if (t > span) {
            span = t;
          }
        case RuleField.timedDurationMinutes:
          final t = (r.value as int) ~/ minutesPerDay + 1;
          if (t > span) {
            span = t;
          }
        case RuleField.allDaySpanDays:
          final t = r.value as int;
          if (t > span) {
            span = t;
          }
        default:
          break;
      }
    }
    final zoneDays = timed ? ZoneClock.maxDayShift : 0;
    return SeriesDisplacementBounds(
      forwardDays:
          forward +
          (minutesForward + minutesPerDay - 1) ~/ minutesPerDay +
          zoneDays,
      backwardDays:
          backward +
          (minutesBackward + minutesPerDay - 1) ~/ minutesPerDay +
          zoneDays,
      spanDays: span,
    );
  }

  // ── Writing the chain ───────────────────────────────────────────────

  /// Re-encodes the [field] portion of [rules] by applying [transform] to the
  /// per-day value from [startDate] forward, up to [until] when given (rules
  /// starting after it are untouched: a later dated change the user chose to
  /// keep). Days before [startDate] are preserved; segments that come from a
  /// rule already in the chain use [laterTransform] when given (a later dated
  /// change combined with this one), else [transform]; segments whose new value
  /// equals [baseValue] fall through to the base and adjacent equal windows
  /// merge, except for a recurrence, whose windows stay as written.
  /// The piece of a rule that [until] cuts resumes after it with its own value:
  /// a recurrence on the first day its own pattern, counted from its own start,
  /// produces after [until]; any other field the day after; up to the rule's
  /// own end or the day before the first rule kept, and not at all when no such
  /// day is left. Rules for other fields pass through unchanged.
  /// A length field takes [baseTiming] in place of [baseValue]: the value a
  /// segment is dropped for equalling is then the length in force day by day,
  /// and a segment is judged piece by piece between the days a timing rule
  /// starts or ends.
  static List<SeriesRule> rebuildField({
    required List<SeriesRule> rules,
    required RuleField field,
    required DateTime startDate,
    required Object? Function(Object? oldValue) transform,
    required Object? baseValue,
    OccurrenceTiming? baseTiming,
    DateTime? until,
    Object? Function(Object? laterValue)? laterTransform,
  }) {
    assert(
      field.isLength == (baseTiming != null),
      'a length field takes baseTiming, every other field baseValue',
    );
    final start = AppDateUtils.normalizeDate(startDate);
    final others = <SeriesRule>[];
    final same = <SeriesRule>[];
    for (final r in rules) {
      (r.field == field ? same : others).add(r);
    }
    same.sort((a, b) => a.startDate.compareTo(b.startDate));

    final historical = <SeriesRule>[];
    final post = <SeriesRule>[];
    final beyond = <SeriesRule>[];
    final cut = <SeriesRule>[];
    final dayBefore = AppDateUtils.addDays(start, -1);
    for (final r in same) {
      if (r.endDate != null && r.endDate!.isBefore(start)) {
        historical.add(r);
        continue;
      }
      if (until != null && r.startDate.isAfter(until)) {
        beyond.add(r);
        continue;
      }
      if (until != null && (r.endDate == null || r.endDate!.isAfter(until))) {
        cut.add(r);
      }
      if (!r.startDate.isBefore(start)) {
        post.add(r);
      } else {
        historical.add(r.copyWith(endDate: dayBefore));
        post.add(
          SeriesRule.create(
            startDate: start,
            endDate: r.endDate,
            field: field,
            value: r.value,
          ),
        );
      }
    }

    final segments = <(DateTime, DateTime?, Object?, bool)>[];
    DateTime? cursor = start;
    for (final r in post) {
      if (cursor != null && cursor.isBefore(r.startDate)) {
        segments.add((
          cursor,
          AppDateUtils.addDays(r.startDate, -1),
          baseValue,
          false,
        ));
      }
      final end =
          until != null && (r.endDate == null || r.endDate!.isAfter(until))
          ? until
          : r.endDate;
      segments.add((r.startDate, end, r.value, true));
      cursor = end == null ? null : AppDateUtils.addDays(end, 1);
    }
    if (cursor != null && (until == null || !cursor.isAfter(until))) {
      segments.add((cursor, until, baseValue, false));
    }

    // The value a day has with no rule of [field]: for a length field the
    // length of the timing in force, which changes where a timing rule starts
    // or ends, so a segment is judged piece by piece between those days.
    Object? baseOn(DateTime day) => field.isLength
        ? lengthInForce(others, baseTiming!, day, field)
        : baseValue;
    final timingCuts = <DateTime>{
      if (field.isLength)
        for (final r in others)
          if (r.field == RuleField.timing) ...[
            r.startDate,
            if (r.endDate != null) AppDateUtils.addDays(r.endDate!, 1),
          ],
    }.toList()..sort();

    final emitted = <SeriesRule>[];
    for (final (segStart, segEnd, oldValue, fromRule) in segments) {
      final newValue = fromRule && laterTransform != null
          ? laterTransform(oldValue)
          : transform(oldValue);
      final pieceEnds = <DateTime?>[
        for (final cut in timingCuts)
          if (cut.isAfter(segStart) && (segEnd == null || !cut.isAfter(segEnd)))
            AppDateUtils.addDays(cut, -1),
        segEnd,
      ];
      var pieceStart = segStart;
      for (final pieceEnd in pieceEnds) {
        // A recurrence window counts from its start date, and that origin
        // sets the phase of any interval greater than one, so a window is
        // never dropped for equalling the base cadence nor merged into a
        // neighbour.
        if (field == RuleField.recurrence ||
            !_sameValue(field, newValue, baseOn(pieceStart))) {
          emitted.add(
            SeriesRule.create(
              startDate: pieceStart,
              endDate: pieceEnd,
              field: field,
              value: newValue,
            ),
          );
        }
        if (pieceEnd == null) {
          break;
        }
        pieceStart = AppDateUtils.addDays(pieceEnd, 1);
      }
    }

    final resumed = <SeriesRule>[];
    if (until != null) {
      final firstKept = beyond.isEmpty
          ? null
          : AppDateUtils.addDays(beyond.first.startDate, -1);
      final dayAfter = AppDateUtils.addDays(until, 1);
      for (final r in cut) {
        final resume = field == RuleField.recurrence
            ? RecurrenceEngine.nextOccurrenceOnOrAfter(
                r.value as RecurrenceRule,
                r.startDate,
                dayAfter,
              )
            : dayAfter;
        final end = switch ((r.endDate, firstKept)) {
          (null, null) => null,
          (final e?, null) => e,
          (null, final k?) => k,
          (final e?, final k?) => e.isBefore(k) ? e : k,
        };
        if (resume == null || (end != null && resume.isAfter(end))) {
          continue;
        }
        resumed.add(
          SeriesRule.create(
            startDate: resume,
            endDate: end,
            field: field,
            value: r.value,
          ),
        );
      }
    }

    final merged = <SeriesRule>[];
    for (final r in [...historical, ...emitted, ...resumed, ...beyond]) {
      if (merged.isNotEmpty) {
        final prev = merged.last;
        final adjacent =
            prev.endDate != null &&
            r.startDate == AppDateUtils.addDays(prev.endDate!, 1);
        if (field != RuleField.recurrence &&
            adjacent &&
            _sameValue(field, prev.value, r.value)) {
          merged[merged.length - 1] = r.endDate == null
              ? prev.copyWith(clearEndDate: true)
              : prev.copyWith(endDate: r.endDate);
          continue;
        }
      }
      merged.add(r);
    }
    return [...others, ...merged];
  }

  /// Field-typed equality that tolerates a null on either side (a length
  /// pin whose base mode has no such length has a null base value).
  static bool _sameValue(RuleField field, Object? a, Object? b) {
    if (a == null || b == null) {
      return a == null && b == null;
    }
    return SeriesRule.valuesEqual(field, a, b);
  }

  /// The length a length rule overrides in [timing]: a timed timing's
  /// duration for [RuleField.timedDurationMinutes], an all-day one's span for
  /// [RuleField.allDaySpanDays], null when the mode has no such length; throws
  /// [ArgumentError] for any other field.
  static int? baseLength(OccurrenceTiming timing, RuleField field) =>
      switch ((field, timing)) {
        (RuleField.timedDurationMinutes, TimedTiming(:final durationMinutes)) =>
          durationMinutes,
        (RuleField.allDaySpanDays, AllDayTiming(:final spanDays)) => spanDays,
        (RuleField.timedDurationMinutes || RuleField.allDaySpanDays, _) => null,
        _ => throw ArgumentError.value(field, 'field', 'not a length rule'),
      };

  /// The length a length rule overrides on [day] where none is in force: the
  /// length of the timing in force that day, the timing rule covering it or
  /// [baseTiming].
  static int? lengthInForce(
    List<SeriesRule> rules,
    OccurrenceTiming baseTiming,
    DateTime day,
    RuleField field,
  ) => baseLength(
    activeRule(rules, day, RuleField.timing)?.value as OccurrenceTiming? ??
        baseTiming,
    field,
  );

  /// [field]'s value in [fields]; throws [ArgumentError] for a field the
  /// kind does not hold, as [OccurrenceFields.withPins] does.
  static Object? baseFieldValue(OccurrenceFields fields, PinField field) =>
      switch ((field, fields)) {
        (PinField.title, _) => fields.title,
        (PinField.description, _) => fields.description,
        (PinField.labelId, _) => fields.labelId,
        (PinField.location, EventFields(:final location)) => location,
        (PinField.checklist, TaskFields(:final checklist)) => checklist,
        (PinField.reminders, _) => throw ArgumentError(
          'reminders are resolved beside the fields',
        ),
        _ => throw ArgumentError.value(
          field,
          'field',
          'not a field of this kind',
        ),
      };

  /// The series ended the day before [day]: the window that holds the cap keeps
  /// its place with its value ending no later than the cap and its own end date
  /// cleared, the windows after it go, and the base cadence is capped only when
  /// it is that window. The end lives in a window's value and nowhere else,
  /// which is where [endOf] reads it; a window's end date means only that the
  /// next window begins the day after it. Rules of other fields are untouched.
  static ({RecurrenceRule recurrence, List<SeriesRule> rules}) endSeriesBefore(
    RecurringSchedule s,
    DateTime day,
  ) {
    final cap = AppDateUtils.addDays(AppDateUtils.normalizeDate(day), -1);
    final rules = <SeriesRule>[];
    var baseHoldsCap = true;
    for (final r in s.rules) {
      if (r.field != RuleField.recurrence) {
        rules.add(r);
        continue;
      }
      if (r.startDate.isAfter(cap)) {
        continue;
      }
      if (r.endDate case final end? when end.isBefore(cap)) {
        rules.add(r);
        continue;
      }
      baseHoldsCap = false;
      rules.add(
        SeriesRule(
          id: r.id,
          startDate: r.startDate,
          endDate: null,
          field: r.field,
          value: capRecurrence(r.value as RecurrenceRule, r.startDate, cap),
        ),
      );
    }
    return (
      recurrence: baseHoldsCap
          ? capRecurrence(s.recurrence, s.startDate, cap)
          : s.recurrence,
      rules: rules,
    );
  }

  /// The series' end, read here and nowhere else: the last window's value end —
  /// a date, or a count's last day — or null when the series is open.
  static DateTime? endOf(RecurringSchedule s) {
    final last = windowsOf(s).last;
    return _lastDay(last.rule, last.cadenceOrigin);
  }

  /// [rule]'s last day, its cadence counted from [origin]: its end date or
  /// its count's last day; null when it never ends.
  static DateTime? _lastDay(RecurrenceRule rule, DateTime origin) =>
      switch (rule.end) {
        EndsOnDate(:final date) => AppDateUtils.normalizeDate(date),
        EndsAfterCount() => RecurrenceEngine.lastOccurrence(rule, origin),
        NeverEnds() => null,
      };

  /// [rule], its cadence counted from [origin], ending no later than
  /// [cap]; unchanged when its date or count already ends by then, so an
  /// end never moves later.
  static RecurrenceRule capRecurrence(
    RecurrenceRule rule,
    DateTime origin,
    DateTime cap,
  ) {
    final c = AppDateUtils.normalizeDate(cap);
    if (_lastDay(rule, origin) case final last? when !last.isAfter(c)) {
      return rule;
    }
    return rule.copyWith(end: EndsOnDate(c));
  }

  /// Whether [a] and [b] differ in cadence — the pattern, including its
  /// missing-day policy — as opposed to end condition only. A window's
  /// cadence origin is never edited in place; a new window carries its own.
  static bool cadenceChanged(RecurrenceRule a, RecurrenceRule b) =>
      a.pattern != b.pattern;

  /// Whether [start] falls on [rule]'s pattern by itself, the
  /// start-as-occurrence flag set aside.
  static bool startOnPattern(RecurrenceRule rule, DateTime start) {
    final day = AppDateUtils.normalizeDate(start);
    return RecurrenceEngine.occursOnDate(
      rule.copyWith(includeStartDate: false),
      day,
      day,
    );
  }

  /// The first day [rule]'s pattern places on or after [start], the flag
  /// set aside; null when it places none.
  static DateTime? patternFirstDay(RecurrenceRule rule, DateTime start) {
    final day = AppDateUtils.normalizeDate(start);
    return RecurrenceEngine.nextOccurrenceOnOrAfter(
      rule.copyWith(includeStartDate: false),
      day,
      day,
    );
  }
}
