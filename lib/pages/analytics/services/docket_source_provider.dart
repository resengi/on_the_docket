import 'package:analytics_toolkit/analytics_toolkit.dart';

import '../../../data/models/definition_base.dart';
import '../../../data/models/occurrence.dart';
import '../../../data/models/occurrence_records.dart';
import '../../../data/models/occurrence_state.dart';
import '../../../data/models/task_definition.dart';
import '../../../data/services/occurrence_loader.dart';
import '../../../data/services/storage_service.dart';
import '../../../domain/occurrence/occurrence_projector.dart';
import '../../../shared/utils/date_utils.dart';
import '../docket_source_catalog.dart';
import 'isolate_entry_points.dart';

/// Docket's analytics source. The instance side lists the sources,
/// fetches records for a date bound (all time up to today when none, and for
/// the completions source); it loads definitions, rows, and labels on the UI
/// isolate. The static side turns canonical occurrences into
/// `SourceRecord`s and runs off the UI isolate via `compute()`.
///
/// Field ids and value types match `DocketSourceCatalog`; the executor
/// verifies the types at the top of every pipeline.
///
/// - `isRecurring` / `isOneOff` come from the occurrence's origin, never
///   from the definition's current type, so attribution survives
///   conversion.
/// - A cancelled occurrence is emitted as a fact with `status == cancelled`
///   and `isCancelled == true`; queries that count expectations (streaks)
///   filter `isCancelled == false`.
/// - A task record's `scheduledDate` (the primary date) is the day the
///   occurrence lands on after every series and local movement, so a moved
///   occurrence counts on the day it moved to; `completedOn` is the day it
///   was marked done, the completions source's primary date.
/// - Events are expanded to one record per covered day, each carrying the
///   occurrence's total duration.
class DocketSourceProvider {
  DocketSourceProvider({required StorageService storage})
    : _storage = storage,
      _loader = OccurrenceLoader(storage: storage);

  final StorageService _storage;
  final OccurrenceLoader _loader;

  Future<List<SourceDef>> listSources() async => DocketSourceCatalog.catalog;

  /// Records for [sourceId]. [dateBound] is half-open `[start, end)`;
  /// null means every day from the earliest data to today. The completions
  /// source reads every day to today whatever the bound: its bound is a window
  /// on the completion day, which the query's range filter applies.
  Future<List<SourceRecord>> fetchRecords(
    String sourceId, {
    (DateTime, DateTime)? dateBound,
  }) async {
    if (sourceId != DocketSourceCatalog.tasksSourceId &&
        sourceId != DocketSourceCatalog.completionsSourceId &&
        sourceId != DocketSourceCatalog.eventsSourceId) {
      return const [];
    }
    final now = AppDateUtils.now();
    final today = AppDateUtils.normalizeDate(now);
    final definitions = await _definitions();
    final DateTime start;
    final DateTime end;
    if (dateBound != null &&
        sourceId != DocketSourceCatalog.completionsSourceId) {
      start = AppDateUtils.normalizeDate(dateBound.$1);
      end = AppDateUtils.addDays(AppDateUtils.normalizeDate(dateBound.$2), -1);
    } else {
      final earliest = await _earliestBound(definitions, today);
      if (earliest == null) {
        return const [];
      }
      start = earliest;
      end = today;
    }
    if (end.isBefore(start)) {
      return const [];
    }
    final records = await _loader.loadRecords(definitions, start, end);
    final labelsById = {
      for (final l in await _storage.getAllLabels()) l.id: l.name,
    };
    final liveIds = await _loader.liveDefinitionIds(definitions, today);
    return assembleRecordsOffIsolate((
      sourceId: sourceId,
      definitions: definitions,
      records: records,
      liveIds: liveIds,
      labelsById: labelsById,
      start: start,
      end: end,
      now: now,
      zone: AppDateUtils.deviceZone,
    ));
  }

  /// The definitions analytics read: every one not hidden from analytics.
  Future<List<DefinitionBase>> _definitions() async =>
      (await _loader.loadDefinitions())
          .where((d) => !(d.archive?.hideFromAnalytics ?? false))
          .toList();

  /// The earliest day [definitions] place an occurrence, the rows moved by hand
  /// included: the "all time" bound, from the one bounded query that returns
  /// every moved row.
  Future<DateTime?> _earliestBound(
    List<DefinitionBase> definitions,
    DateTime today,
  ) async => OccurrenceLoader.earliestPlacementBound(
    definitions,
    (await _storage.fetchRecords(
      start: today,
    )).where((r) => r.intents.hasMovement),
  );

  /// The earliest day the data analytics read begins, for the all-time
  /// ranges; the same bound [fetchRecords] reads from.
  Future<DateTime?> getEarliestDataDate() async =>
      _earliestBound(await _definitions(), AppDateUtils.today);

  // ── Record assembly (pure; runs in the analytics isolate) ──────────

  static List<SourceRecord> taskRecords({
    required Iterable<Occurrence> occurrences,
    required Map<String, String> labelsById,
    required Map<String, bool> seriesActiveById,
    required DateTime now,
    required String zone,
  }) => [
    for (final o in occurrences.whereType<TaskOccurrence>())
      _taskRecord(
        o,
        labelsById,
        seriesActiveById[o.definitionId] ?? false,
        now,
        zone,
      ),
  ];

  static SourceRecord _taskRecord(
    TaskOccurrence o,
    Map<String, String> labelsById,
    bool seriesActive,
    DateTime now,
    String zone,
  ) {
    final status = o.isCancelled
        ? 'cancelled'
        : o.isCompleted
        ? 'completed'
        : o.isSkipped
        ? 'skipped'
        : o.isOverdue(now)
        ? 'overdue'
        : 'pending';
    final isRecurring = o.origin == OccurrenceOrigin.recurring;
    final labelId = o.labelId;
    return SourceRecord(
      fields: {
        'taskId': StringValue(o.definitionId),
        'taskTitle': StringValue(o.title),
        'scheduledDate': DateTimeValue(o.placement.startDay),
        // An instant (a timed task's completion) counts on its day in the
        // phone's zone; a calendar day is the day. The value tells which.
        'completedOn': switch (o.facts.completedOn) {
          null => const NullValue(FieldType.dateTime),
          final c => DateTimeValue(TaskFacts.completionIn(c, zone).day),
        },
        'status': EnumValue(status),
        'labelId': labelId == null
            ? const NullValue(FieldType.string)
            : StringValue(labelId),
        'labelName': labelId != null && labelsById[labelId] != null
            ? StringValue(labelsById[labelId]!)
            : const NullValue(FieldType.string),
        'isRecurring': BoolValue(isRecurring),
        'isOneOff': BoolValue(!isRecurring),
        'isCancelled': BoolValue(o.isCancelled),
        'seriesActive': BoolValue(seriesActive),
      },
    );
  }

  static List<SourceRecord> eventRecords({
    required Iterable<Occurrence> occurrences,
    required Map<String, String> labelsById,
    required DateTime start,
    required DateTime end,
  }) {
    final s = AppDateUtils.normalizeDate(start);
    final e = AppDateUtils.normalizeDate(end);
    final out = <SourceRecord>[];
    for (final o in occurrences.whereType<EventOccurrence>()) {
      final labelId = o.labelId;
      final isRecurring = o.origin == OccurrenceOrigin.recurring;
      final duration = switch (o.placement.timing) {
        TimedTiming(:final durationMinutes) => durationMinutes,
        AllDayTiming() => 0,
      };
      var day = o.placement.startDay.isBefore(s) ? s : o.placement.startDay;
      final last = o.placement.endDay.isAfter(e) ? e : o.placement.endDay;
      while (!day.isAfter(last)) {
        out.add(
          SourceRecord(
            fields: {
              'eventId': StringValue(o.definitionId),
              'eventTitle': StringValue(o.title),
              'startDate': DateTimeValue(day),
              'endDate': DateTimeValue(o.placement.endDay),
              'labelId': labelId == null
                  ? const NullValue(FieldType.string)
                  : StringValue(labelId),
              'labelName': labelId != null && labelsById[labelId] != null
                  ? StringValue(labelsById[labelId]!)
                  : const NullValue(FieldType.string),
              'isRecurring': BoolValue(isRecurring),
              'isCancelled': BoolValue(o.isCancelled),
              'durationMinutes': DurationValue(Duration(minutes: duration)),
            },
          ),
        );
        day = AppDateUtils.addDays(day, 1);
      }
    }
    return out;
  }

  /// Per task definition: unarchived and live by the one liveness rule
  /// ([liveIds], from `OccurrenceLoader.liveDefinitionIds`).
  static Map<String, bool> seriesActiveById({
    required Iterable<DefinitionBase> definitions,
    required Set<String> liveIds,
  }) => {
    for (final d in definitions.whereType<TaskDefinition>())
      d.id: !d.isArchived && liveIds.contains(d.id),
  };

  /// [sourceId]'s records, assembled in the isolate from what it is sent.
  static List<SourceRecord> assemble({
    required String sourceId,
    required List<DefinitionBase> definitions,
    required List<OccurrenceRecord> records,
    required Set<String> liveIds,
    required Map<String, String> labelsById,
    required DateTime start,
    required DateTime end,
    required DateTime now,
    required String zone,
  }) {
    final occurrences = OccurrenceProjector.occurrencesBetween(
      definitions: definitions,
      records: records,
      rangeStart: start,
      rangeEnd: end,
      zone: zone,
    );
    return switch (sourceId) {
      'tasks' || 'completions' => taskRecords(
        occurrences: occurrences,
        labelsById: labelsById,
        seriesActiveById: seriesActiveById(
          definitions: definitions,
          liveIds: liveIds,
        ),
        now: now,
        zone: zone,
      ),
      'events' => eventRecords(
        occurrences: occurrences,
        labelsById: labelsById,
        start: start,
        end: end,
      ),
      _ => const [],
    };
  }
}
