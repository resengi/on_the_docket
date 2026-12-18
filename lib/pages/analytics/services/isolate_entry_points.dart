import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:hand_drawn_analytics/hand_drawn_analytics.dart'
    show ExecuteQueryRequest;
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../../data/models/definition_base.dart';
import '../../../data/models/occurrence_records.dart';
import 'docket_source_provider.dart';

/// Top-level entry points for `compute()`. `compute()` requires a
/// top-level or static function whose single message and return value
/// are sendable between isolates; that is the only reason this file
/// exists. The logic lives in [DocketSourceProvider] and
/// [AnalyticsExecutor].

typedef AssembleRecordsMessage = ({
  String sourceId,
  List<DefinitionBase> definitions,
  List<OccurrenceRecord> records,
  Set<String> liveIds,
  Map<String, String> labelsById,
  DateTime start,
  DateTime end,
  DateTime now,
  String zone,
});

/// The isolate has its own zone database and local zone: the database is loaded
/// and the local zone set to the device's on every call, with no condition, so
/// placements, floating clocks and completion instants read the same as on the
/// UI isolate. The load resets the local zone to UTC, so the zone is set after
/// it.
List<SourceRecord> assembleRecordsEntry(AssembleRecordsMessage msg) {
  tzdata.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation(msg.zone));
  return DocketSourceProvider.assemble(
    sourceId: msg.sourceId,
    definitions: msg.definitions,
    records: msg.records,
    liveIds: msg.liveIds,
    labelsById: msg.labelsById,
    start: msg.start,
    end: msg.end,
    now: msg.now,
    zone: msg.zone,
  );
}

Future<List<SourceRecord>> assembleRecordsOffIsolate(
  AssembleRecordsMessage msg,
) => compute(assembleRecordsEntry, msg);

/// Runs [AnalyticsExecutor.execute] off the UI isolate. Kept separate from
/// assembly so records cached by `SourceSnapshotCache` are reused across
/// many query executions. Directly assignable as the runner's
/// `ExecuteQueryFn` seam.
Result<AnalyticsResult, AnalyticsError> executeQueryEntry(
  ExecuteQueryRequest msg,
) => AnalyticsExecutor.execute(
  query: msg.query,
  records: msg.records,
  sources: msg.sources,
  asOf: msg.asOf,
  dateRange: msg.dateRange,
);

Future<Result<AnalyticsResult, AnalyticsError>> executeQueryOffIsolate(
  ExecuteQueryRequest msg,
) => compute(executeQueryEntry, msg);
