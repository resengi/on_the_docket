import '../../domain/occurrence/occurrence_projector.dart';
import '../../shared/utils/date_utils.dart';
import '../models/definition_base.dart';
import '../models/occurrence.dart';
import '../models/occurrence_records.dart';
import 'storage_service.dart';

/// A definition's occurrence nearest to today: when it starts, and whether it
/// is the first viable one on or after today (the definition is live) or the
/// last existing one before it.
typedef NearestOccurrence = ({DateTime start, bool isLive});

/// Loads what a projection needs and projects it: definitions arrive
/// whole, records by the projector's exact anchor window plus every row
/// that places its occurrence itself (`OccurrenceIntents.hasOwnPlacement`).
class OccurrenceLoader {
  OccurrenceLoader({required StorageService storage}) : _storage = storage;

  final StorageService _storage;

  Future<List<DefinitionBase>> loadDefinitions() async => [
    ...await _storage.getAllTaskDefinitions(),
    ...await _storage.getAllEvents(),
  ];

  /// The records a projection of `[start, end]` over [definitions] needs:
  /// those in the projector's exact anchor window plus every row that places
  /// its occurrence itself.
  Future<List<OccurrenceRecord>> loadRecords(
    List<DefinitionBase> definitions,
    DateTime start,
    DateTime end,
  ) async {
    final (fetchStart, fetchEnd) = OccurrenceProjector.anchorFetchWindow(
      definitions,
      start,
      end,
    );
    return _storage.fetchRecords(start: fetchStart, end: fetchEnd);
  }

  /// Canonical occurrences touching `[start, end]` for [definitions] (all
  /// definitions when null). No surface policy is applied here.
  Future<List<Occurrence>> occurrencesBetween(
    DateTime start,
    DateTime end, {
    List<DefinitionBase>? definitions,
  }) async {
    final defs = definitions ?? await loadDefinitions();
    return OccurrenceProjector.occurrencesBetween(
      definitions: defs,
      records: await loadRecords(defs, start, end),
      rangeStart: start,
      rangeEnd: end,
      zone: AppDateUtils.deviceZone,
    );
  }

  /// The own occurrence of each one-off in [definitions] that has one, by
  /// definition id: its record read by key and projected.
  Future<Map<String, Occurrence>> oneOffOccurrences(
    Iterable<DefinitionBase> definitions,
  ) async {
    final dated = [
      for (final d in definitions)
        if (d.oneOff case final o?) (definition: d, date: o.date),
    ];
    final records = {
      for (final r in await _storage.getRecordsByKeys([
        for (final (:definition, :date) in dated)
          OccurrenceRecord.buildCompositeKey(definition.id, date),
      ]))
        r.compositeKey: r,
    };
    return {
      for (final (:definition, :date) in dated)
        definition.id: ?OccurrenceProjector.occurrenceAt(
          definition,
          anchor: date,
          record:
              records[OccurrenceRecord.buildCompositeKey(definition.id, date)],
          zone: AppDateUtils.deviceZone,
        ),
    };
  }

  /// Per definition id, the occurrence nearest to [today]: the first viable one
  /// — live and generated — landing on or after it, which makes the definition
  /// live, else the last existing one starting on or before it; absent when it
  /// has neither. The forward walk's records are fetched from today minus the
  /// largest forward displacement (an earlier anchor can land at or after
  /// today) plus every row that places its occurrence itself; a definition
  /// with no forward
  /// occurrence has its own records fetched for the backward walk.
  Future<Map<String, NearestOccurrence>> nearestOccurrences(
    Iterable<DefinitionBase> definitions,
    DateTime today,
  ) async {
    final t = AppDateUtils.normalizeDate(today);
    final (windowStart, _) = OccurrenceProjector.anchorFetchWindow(
      definitions,
      t,
      t,
    );
    final recordsByDefinition = <String, Map<DateTime, OccurrenceRecord>>{};
    for (final r in await _storage.fetchRecords(start: windowStart)) {
      (recordsByDefinition[r.definitionId] ??= {})[r.anchorDate] = r;
    }
    final zone = AppDateUtils.deviceZone;
    final nearest = <String, NearestOccurrence>{};
    for (final d in definitions) {
      final next = OccurrenceProjector.firstViableFrom(
        d,
        from: t,
        records: recordsByDefinition[d.id] ?? const {},
        zone: zone,
      );
      if (next != null) {
        nearest[d.id] = (start: next.placement.startInstant, isLive: true);
        continue;
      }
      final last = OccurrenceProjector.lastExistingOnOrBefore(
        d,
        from: t,
        records: {
          for (final r in await _storage.getRecordsForDefinition(d.id))
            r.anchorDate: r,
        },
        zone: zone,
      );
      if (last != null) {
        nearest[d.id] = (start: last.placement.startInstant, isLive: false);
      }
    }
    return nearest;
  }

  /// The ids of [definitions] that still have a viable occurrence landing
  /// on or after [today]: the live ones of [nearestOccurrences], the one
  /// liveness rule.
  Future<Set<String>> liveDefinitionIds(
    Iterable<DefinitionBase> definitions,
    DateTime today,
  ) async => {
    for (final e in (await nearestOccurrences(definitions, today)).entries)
      if (e.value.isLive) e.key,
  };

  /// The earliest day any of [definitions] can place an occurrence: the
  /// earliest anchor or one-off date, widened by the largest backward
  /// series displacement, and the earliest placement of any row with a
  /// local movement (those rows are fetched regardless of range, but an
  /// all-time range must still start early enough to include them).
  /// Null when there is nothing.
  static DateTime? earliestPlacementBound(
    Iterable<DefinitionBase> definitions,
    Iterable<OccurrenceRecord> movedRecords,
  ) {
    DateTime? earliest;
    void consider(DateTime? d) {
      if (d != null && (earliest == null || d.isBefore(earliest!))) {
        earliest = d;
      }
    }

    for (final d in definitions) {
      consider(d.recurring?.startDate);
      consider(d.oneOff?.date);
    }
    if (earliest == null) {
      return null;
    }
    final bounds = OccurrenceProjector.displacementUnion(definitions);
    var bound = AppDateUtils.addDays(earliest!, -bounds.backwardDays);
    for (final r in movedRecords) {
      final placed = AppDateUtils.addDays(
        r.anchorDate,
        r.intents.dayDelta - bounds.backwardDays,
      );
      if (placed.isBefore(bound)) {
        bound = placed;
      }
    }
    return bound;
  }

  /// Every record, for the full backup.
  Future<List<OccurrenceRecord>> loadAllRecords() => _storage.getAllRecords();
}
