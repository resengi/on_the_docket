import 'dart:collection';

import '../../domain/occurrence/occurrence_projector.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/day_order.dart';
import '../models/day_note.dart';
import '../models/definition_base.dart';
import '../models/occurrence.dart';
import '../models/occurrence_records.dart';
import '../models/task_definition.dart';
import '../models/task_label.dart';
import '../repositories/data_change_event.dart';
import '../repositories/view_models.dart';
import 'occurrence_loader.dart';
import 'storage_service.dart';

/// A small LRU cache: [get] promotes, [set] evicts the oldest past
/// [maxSize].
class _LruCache<K, V> {
  _LruCache(this.maxSize);

  final int maxSize;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();

  V? get(K key) {
    final value = _map.remove(key);
    if (value != null) {
      _map[key] = value;
    }
    return value;
  }

  bool containsKey(K key) => _map.containsKey(key);

  Iterable<K> get keys => _map.keys;

  void set(K key, V value) {
    _map.remove(key);
    _map[key] = value;
    while (_map.length > maxSize) {
      _map.remove(_map.keys.first);
    }
  }

  void clear() => _map.clear();
}

/// Whether a row of [definition] that shows [labelId], or no label when
/// null, is listed.
typedef RowTest = bool Function(DefinitionBase definition, String? labelId);

/// The calendar surfaces' adapter over canonical occurrences: day, agenda,
/// month summary, and overdue. It applies the calendar's policy, that an
/// archived definition whose archive hides it from the calendar does not
/// appear, and the overdue list's, that no archived task is overdue.
/// Cancelled occurrences are returned, marked as such: whether one is shown
/// is the Settings switch's, applied by the surface.
class DocketViewBuilder {
  DocketViewBuilder({required StorageService storage})
    : _storage = storage,
      _loader = OccurrenceLoader(storage: storage);

  final StorageService _storage;
  final OccurrenceLoader _loader;

  /// Sized for the longest animated month traversal plus slack: up to
  /// `UserSettings.maxAnimatedMonths` (at most 24, the Settings slider's
  /// bound) plus the target and the ±1 resting window.
  final _summaryCache = _LruCache<DateTime, Map<DateTime, DaySummary>>(30);

  /// Months whose summary a write has overtaken: still served until the next
  /// [loadMonthSummary] of the month lands.
  final _staleMonths = <DateTime>{};
  List<TaskOccurrence>? _overdueCache;

  /// The day [_overdueCache] was computed for; a read on another day
  /// recomputes it.
  DateTime? _overdueDay;

  /// Definitions read once per reload cycle. A read a write overtakes is not
  /// kept, as the overdue list's is not: the invalidation runs at the write,
  /// and a result from before it would outlive it.
  List<DefinitionBase>? _definitions;

  Future<List<DefinitionBase>> _visibleDefinitions() async {
    final generation = _storage.writeGeneration;
    final all = _definitions ?? await _loader.loadDefinitions();
    if (_storage.writeGeneration == generation) {
      _definitions = all;
    }
    return all.where((d) => !(d.archive?.hideFromCalendar ?? false)).toList();
  }

  /// Invalidates caches for [event]. Placement can move anywhere on an
  /// occurrence or definition change, so only note changes are targeted. A
  /// month's summary stays served until its reload lands; a bulk change drops
  /// every summary.
  void invalidateForEvent(DataChangeEvent event) {
    _definitions = null;
    final dates = event.affectedDates;
    if (event.type == DataChangeType.bulk) {
      _summaryCache.clear();
      _staleMonths.clear();
    }
    if (event.type != DataChangeType.note || dates == null) {
      _staleMonths.addAll(_summaryCache.keys);
      _overdueCache = null;
      _overdueInFlight = null;
      return;
    }
    for (final date in dates) {
      _staleMonths.add(DateTime(date.year, date.month, 1));
      if (date.day <= 6) {
        _staleMonths.add(DateTime(date.year, date.month - 1, 1));
      }
      final lastDay = DateTime(date.year, date.month + 1, 0).day;
      if (date.day >= lastDay - 6) {
        _staleMonths.add(DateTime(date.year, date.month + 1, 1));
      }
    }
  }

  Future<Map<DateTime, List<Occurrence>>> _byDay(
    DateTime start,
    DateTime end,
  ) async {
    final occurrences = await _loader.occurrencesBetween(
      start,
      end,
      definitions: await _visibleDefinitions(),
    );
    return OccurrenceProjector.byDay(occurrences, start, end);
  }

  static DayData _dayData(
    DateTime day,
    List<Occurrence> occurrences,
    List<DayNote> notes,
  ) => DayData(
    date: day,
    events: occurrences.whereType<EventOccurrence>().toList(),
    tasks: DayOrder.tasks(occurrences.whereType<TaskOccurrence>()),
    notes: notes,
  );

  // ── Day ─────────────────────────────────────────────────────────────

  Future<DayData> getDayData(DateTime date) async {
    final d = AppDateUtils.normalizeDate(date);
    final byDay = await _byDay(d, d);
    return _dayData(
      d,
      byDay[d] ?? const [],
      await _storage.getDayNotesForDateRange(d, d),
    );
  }

  // ── Agenda ──────────────────────────────────────────────────────────

  /// Days in `[start, end]` that have content — an existing occurrence of
  /// a visible definition that [lists] lists by the label it shows; a note
  /// is the cell marker's and the popup's — keyed by day. Each definition is
  /// walked for the occurrences listed, as the look-ahead that found the days
  /// walked it, so a range that is long because little in it is listed costs
  /// what it lists.
  Future<Map<DateTime, DayData>> loadAgendaRange(
    DateTime start,
    DateTime end, {
    required RowTest lists,
  }) async {
    final s = AppDateUtils.normalizeDate(start);
    final e = AppDateUtils.normalizeDate(end);
    final definitions = await _visibleDefinitions();
    final records = _byDefinition(await _loader.loadRecords(definitions, s, e));
    final byDay = OccurrenceProjector.byDay(
      [
        for (final definition in definitions)
          ...OccurrenceProjector.passingBetween(
            definition,
            rangeStart: s,
            rangeEnd: e,
            records: records[definition.id] ?? const {},
            zone: AppDateUtils.deviceZone,
            passes: (labelId) => lists(definition, labelId),
          ),
      ]..sort(OccurrenceProjector.inOrder),
      s,
      e,
    );
    final out = <DateTime, DayData>{};
    for (var d = s; !d.isAfter(e); d = AppDateUtils.addDays(d, 1)) {
      final day = _dayData(d, byDay[d] ?? const [], const []);
      if (!day.isEmpty) {
        out[d] = day;
      }
    }
    return out;
  }

  /// Up to [count] days strictly after [day] with content on the Agenda — an
  /// existing occurrence of a visible definition that [lists] lists by the
  /// label it shows — ascending; fewer when content ends. One fetch: the
  /// records from the day minus the largest forward displacement, plus every
  /// row that places its occurrence itself; then each definition's lazy walk,
  /// which a definition with no
  /// row listed is spared, so the days end where the listed content does.
  Future<List<DateTime>> nextAgendaDaysAfter(
    DateTime day,
    int count, {
    required RowTest lists,
  }) async {
    final d = AppDateUtils.normalizeDate(day);
    final definitions = await _visibleDefinitions();
    final (fetchStart, _) = OccurrenceProjector.anchorFetchWindow(
      definitions,
      d,
      d,
    );
    final records = _byDefinition(
      await _storage.fetchRecords(start: fetchStart),
    );
    return _mergeDays(
      [
        for (final definition in definitions)
          OccurrenceProjector.daysWithContentAfter(
            definition,
            day: d,
            count: count,
            records: records[definition.id] ?? const {},
            zone: AppDateUtils.deviceZone,
            passes: (labelId) => lists(definition, labelId),
          ),
      ],
      count,
      ascending: true,
    );
  }

  /// Up to [count] days strictly before [day] with content on the Agenda,
  /// descending: the backward twin.
  Future<List<DateTime>> previousAgendaDaysBefore(
    DateTime day,
    int count, {
    required RowTest lists,
  }) async {
    final d = AppDateUtils.normalizeDate(day);
    final definitions = await _visibleDefinitions();
    final (_, fetchEnd) = OccurrenceProjector.anchorFetchWindow(
      definitions,
      d,
      d,
    );
    final records = _byDefinition(await _storage.fetchRecords(end: fetchEnd));
    return _mergeDays(
      [
        for (final definition in definitions)
          OccurrenceProjector.daysWithContentBefore(
            definition,
            day: d,
            count: count,
            records: records[definition.id] ?? const {},
            zone: AppDateUtils.deviceZone,
            passes: (labelId) => lists(definition, labelId),
          ),
      ],
      count,
      ascending: false,
    );
  }

  /// The [count] nearest distinct days over every list, each already
  /// sorted the same way.
  static List<DateTime> _mergeDays(
    Iterable<List<DateTime>> lists,
    int count, {
    required bool ascending,
  }) {
    final all = {for (final l in lists) ...l}.toList()
      ..sort((a, b) => ascending ? a.compareTo(b) : b.compareTo(a));
    return all.take(count).toList();
  }

  static Map<String, Map<DateTime, OccurrenceRecord>> _byDefinition(
    Iterable<OccurrenceRecord> records,
  ) {
    final out = <String, Map<DateTime, OccurrenceRecord>>{};
    for (final r in records) {
      (out[r.definitionId] ??= {})[r.anchorDate] = r;
    }
    return out;
  }

  // ── Month summary ───────────────────────────────────────────────────

  Map<DateTime, DaySummary> getMonthSummary(DateTime month) =>
      _summaryCache.get(DateTime(month.year, month.month, 1)) ?? {};

  /// Whether [month] has a summary to show: fresh, or stale while it reloads.
  bool isMonthSummaryLoaded(DateTime month) =>
      _summaryCache.containsKey(DateTime(month.year, month.month, 1));

  /// Builds the month's summary, one entry per day with content, over
  /// every day a month page can show whatever the first day of the week:
  /// six days before the 1st to six days after the month's last day, the
  /// range [invalidateForEvent] marks stale for. A fresh month is kept.
  Future<void> loadMonthSummary(
    DateTime month,
    Map<String, TaskLabel> labels,
  ) async {
    final monthKey = DateTime(month.year, month.month, 1);
    if (_summaryCache.containsKey(monthKey) &&
        !_staleMonths.contains(monthKey)) {
      return;
    }
    final generation = _storage.writeGeneration;

    final start = AppDateUtils.addDays(monthKey, -6);
    final end = AppDateUtils.addDays(
      DateTime(month.year, month.month + 1, 0),
      6,
    );
    final byDay = await _byDay(start, end);
    final noteDays = {
      for (final n in await _storage.getDayNotesForDateRange(start, end))
        AppDateUtils.normalizeDate(n.date),
    };
    final result = <DateTime, DaySummary>{};
    for (var d = start; !d.isAfter(end); d = AppDateUtils.addDays(d, 1)) {
      final cellEvents = <CellEventInfo>[];
      final cellTasks = <CellTaskInfo>[];
      for (final o in byDay[d] ?? const <Occurrence>[]) {
        switch (o) {
          case EventOccurrence e:
            cellEvents.add(
              CellEventInfo(
                labelColor: labels[e.labelId]?.colorValue,
                isCancelled: e.isCancelled,
              ),
            );
          case TaskOccurrence t:
            cellTasks.add(
              CellTaskInfo(
                name: t.title,
                status: t.status,
                placement: t.placement,
                isCancelled: t.isCancelled,
                hasNote: t.facts.hasNote,
                isArchived: t.definition.isArchived,
              ),
            );
        }
      }
      final hasNotes = noteDays.contains(d);
      if (cellEvents.isNotEmpty || cellTasks.isNotEmpty || hasNotes) {
        result[d] = DaySummary(
          tasks: cellTasks,
          events: cellEvents,
          hasNotes: hasNotes,
        );
      }
    }
    // Kept only when no write landed while it was read; the write's own reload
    // fills it otherwise.
    if (_storage.writeGeneration == generation) {
      _summaryCache.set(monthKey, result);
      _staleMonths.remove(monthKey);
    }
  }

  // ── Overdue ─────────────────────────────────────────────────────────

  Future<int> loadOverdueCount(DateTime now) async =>
      (await getOverdueTasks(now)).length;

  /// The tasks overdue at [now]: the candidates, filtered by the rule.
  Future<List<TaskOccurrence>> getOverdueTasks(DateTime now) async => [
    for (final t in await overdueCandidates(now))
      if (t.isOverdue(now)) t,
  ];

  /// Every pending live task occurrence placed on or before [now]'s day:
  /// the ones overdue at [now] and today's not yet due, so a reader at a
  /// later minute judges them in memory, without a walk. Cached for the
  /// day it was computed for; a write ([invalidateForEvent]) or a read on
  /// another day recomputes it.
  Future<List<TaskOccurrence>> overdueCandidates(DateTime now) {
    final today = AppDateUtils.normalizeDate(now);
    if (_overdueCache != null && _overdueDay == today) {
      return Future.value(_overdueCache!);
    }
    // Concurrent readers share one computation; a write drops it
    // ([invalidateForEvent]) and the next reader starts afresh. It caches
    // its own result when no write landed while it ran.
    if (_overdueInFlight case final shared?) {
      return shared;
    }
    late final Future<List<TaskOccurrence>> run;
    run = _computeOverdueCandidates(now).whenComplete(() {
      if (identical(_overdueInFlight, run)) {
        _overdueInFlight = null;
      }
    });
    return _overdueInFlight = run;
  }

  /// The computation readers share until it completes or a write drops it.
  Future<List<TaskOccurrence>>? _overdueInFlight;

  /// Every pending live task occurrence on an unarchived task placed on or
  /// before [now]'s day: the ones overdue at [now] (a date-only task from the
  /// midnight after its day, a timed task from its due instant) and today's not
  /// yet due. No horizon: each task is walked with the pause-jumping primitive
  /// from the day after its settled-through day — stored on its row, null after
  /// any change to the task or its records, when the walk starts from its first
  /// anchor again. Rows moved locally are fetched regardless of anchor, and the
  /// settled day never passes a pending occurrence's placement, so a day moved
  /// earlier than its anchor stays in the walk. Today's occurrences are looked
  /// at every time; the settled day never passes yesterday, and is written back
  /// when it moved — unless a write landed while this ran, when neither the
  /// days nor the cache are written and the next read computes afresh.
  Future<List<TaskOccurrence>> _computeOverdueCandidates(DateTime now) async {
    final today = AppDateUtils.normalizeDate(now);
    final generation = _storage.writeGeneration;
    final tasks = (await _visibleDefinitions())
        .whereType<TaskDefinition>()
        .where((t) => !t.isArchived)
        .toList();
    final settledDays = await _storage.settledThroughDays();
    // The records that can matter: for every settled task, one query from the
    // earliest settled-through day forward (plus every row that places its
    // occurrence itself); for
    // a task with no stored day — new, or changed since — its own rows alone. A
    // write to one task re-reads that task's history, not every task's.
    var earliestSettled = today;
    final unsettled = <TaskDefinition>[];
    for (final t in tasks) {
      final settled = settledDays[t.id];
      if (settled == null) {
        unsettled.add(t);
      } else if (settled.isBefore(earliestSettled)) {
        earliestSettled = settled;
      }
    }
    final recordsByDefinition = <String, Map<DateTime, TaskOccurrenceRecord>>{};
    void take(Iterable<OccurrenceRecord> rows) {
      for (final r in rows) {
        if (r is TaskOccurrenceRecord) {
          (recordsByDefinition[r.definitionId] ??= {})[r.anchorDate] = r;
        }
      }
    }

    // The walks start the day after the earliest settled day; an anchor
    // before that can land on or after it by its series' forward
    // displacement, so the fetch starts where the loader's would.
    final (fetchStart, _) = OccurrenceProjector.anchorFetchWindow(
      tasks,
      AppDateUtils.addDays(earliestSettled, 1),
      today,
    );
    take(
      await _storage.fetchRecords(start: fetchStart, kind: OccurrenceKind.task),
    );
    for (final t in unsettled) {
      take(await _storage.getRecordsForDefinition(t.id));
    }
    final candidates = <TaskOccurrence>[];
    for (final t in tasks) {
      final records =
          recordsByDefinition[t.id] ?? const <DateTime, TaskOccurrenceRecord>{};
      final settled = settledDays[t.id];
      final from = settled == null
          ? _earliestPlacement(t, records.values)
          : AppDateUtils.addDays(settled, 1);
      // The earliest day a pending occurrence of this task is anchored on
      // or placed on, whichever is earlier: the walk's lower bound is the
      // placement.
      DateTime? earliestPending;
      for (final o in OccurrenceProjector.walkFrom(
        t,
        from: from,
        records: records,
        zone: AppDateUtils.deviceZone,
      ).takeWhile((o) => !o.placement.startDay.isAfter(today))) {
        if (o is TaskOccurrence && o.isPending && o.isLive) {
          candidates.add(o);
          final placed = o.placement.startDay;
          final day = placed.isBefore(o.anchorDate) ? placed : o.anchorDate;
          if (earliestPending == null || day.isBefore(earliestPending)) {
            earliestPending = day;
          }
        }
      }
      final point = earliestPending == null
          ? AppDateUtils.addDays(today, -1)
          : AppDateUtils.addDays(earliestPending, -1);
      if (settled != point && _storage.writeGeneration == generation) {
        await _storage.setSettledThrough(t.id, point);
      }
    }
    candidates.sort(
      (a, b) => a.placement.startDay.compareTo(b.placement.startDay),
    );
    if (_storage.writeGeneration == generation) {
      _overdueDay = today;
      _overdueCache = candidates;
    }
    return candidates;
  }

  /// Where a task's first walk starts: its first anchor or one-off date,
  /// or earlier when a locally moved row lands before that (a bound, as
  /// [OccurrenceLoader.earliestPlacementBound] computes it).
  static DateTime _earliestPlacement(
    TaskDefinition t,
    Iterable<OccurrenceRecord> records,
  ) {
    final moved = records.where((r) => r.intents.hasMovement);
    return OccurrenceLoader.earliestPlacementBound([t], moved)!;
  }

  // ── Plans order and liveness ────────────────────────────────────────

  /// See [OccurrenceLoader.oneOffOccurrences].
  Future<Map<String, Occurrence>> oneOffOccurrences(
    Iterable<DefinitionBase> definitions,
  ) => _loader.oneOffOccurrences(definitions);

  /// Each visible definition's occurrence nearest to today: the Plans list's
  /// sort key, and its liveness by the loader's one rule. Archived definitions
  /// still shown take part for their sort key; the partitions never read them.
  Future<Map<String, NearestOccurrence>> nearestOccurrences() async => _loader
      .nearestOccurrences(await _visibleDefinitions(), AppDateUtils.today);
}
