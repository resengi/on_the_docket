import 'dart:convert';

import '../../domain/occurrence/occurrence_projector.dart';
import '../../shared/utils/date_utils.dart';
import '../models/event_definition.dart';
import '../models/occurrence.dart';
import '../models/occurrence_records.dart';
import '../models/task_definition.dart';
import 'occurrence_loader.dart';
import 'storage_exception.dart';
import 'storage_service.dart';

/// Export of the occurrence data domain, and the clear a reset makes.
///
/// The full backup is raw and lossless: every occurrence-domain table as
/// its rows' own JSON, never reconstructed from a projection. The range
/// export ships canonically resolved occurrences for a date range —
/// selected by the projector, so a far-moved or orphaned occurrence that
/// lands in the range is included — alongside the raw definitions and
/// records needed to understand or edit that range. Validation and
/// execution of imports and restores live with the repository, which
/// owns the write semantics; this service writes nothing but the clear.
class DocketImportExportService {
  DocketImportExportService({required StorageService storage})
    : _storage = storage,
      _loader = OccurrenceLoader(storage: storage);

  final StorageService _storage;
  final OccurrenceLoader _loader;

  static const String exportVersion = '1.0';

  /// Every Docket JSON document starts with the same envelope: `app`
  /// guards against foreign JSON, `kind` says which shape follows.
  static const String appId = 'docket';
  static const String kindBackup = 'backup';
  static const String kindRangeExport = 'rangeExport';
  static const String kindRangeImport = 'rangeImport';

  /// The `kind` of [document] when its envelope says it is a Docket
  /// document, otherwise null.
  static Object? kindOf(Map<String, dynamic> document) =>
      document['app'] == appId ? document['kind'] : null;

  // ── Full backup ─────────────────────────────────────────────────────

  Future<String> exportAsJson() async {
    final tasks = await _storage.getAllTaskDefinitions();
    final events = await _storage.getAllEvents();
    final records = await _loader.loadAllRecords();
    final data = <String, dynamic>{
      'app': appId,
      'version': exportVersion,
      'kind': kindBackup,
      'exportedAt': AppDateUtils.now().toIso8601String(),
      'labels': [for (final l in await _storage.getAllLabels()) l.toJson()],
      'tasks': [for (final t in tasks) t.toJson()],
      'events': [for (final e in events) e.toJson()],
      'taskOccurrences': [
        for (final r in records.whereType<TaskOccurrenceRecord>()) r.toJson(),
      ],
      'eventOccurrences': [
        for (final r in records.whereType<EventOccurrenceRecord>()) r.toJson(),
      ],
      'dayNotes': [for (final n in await _storage.getAllDayNotes()) n.toJson()],
      'trash': [for (final t in await _storage.getTrashItems()) t.toJson()],
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// Clears the occurrence domain, definitions, records, labels, day notes
  /// and the Trash, in one transaction; false when the write fails.
  Future<bool> clearAllData() async {
    try {
      await _storage.clearOccurrenceDomain();
      return true;
    } on StorageException catch (_) {
      return false;
    }
  }

  // ── Range export ────────────────────────────────────────────────────

  /// Resolved occurrences in `[start, end]` plus the raw context for the
  /// definitions they belong to.
  Future<String> exportDateRangeAsJson(DateTime start, DateTime end) async {
    final s = AppDateUtils.normalizeDate(start);
    final e = AppDateUtils.normalizeDate(end);
    final definitions = await _loader.loadDefinitions();
    final records = await _loader.loadRecords(definitions, s, e);
    final occurrences = OccurrenceProjector.occurrencesBetween(
      definitions: definitions,
      records: records,
      rangeStart: s,
      rangeEnd: e,
      zone: AppDateUtils.deviceZone,
    );
    final involved = {for (final o in occurrences) o.definitionId};
    final involvedDefinitions = definitions
        .where((d) => involved.contains(d.id))
        .toList();
    final keys = {for (final o in occurrences) o.identity.key};
    final labels = await _storage.getAllLabels();
    final usedLabels = {
      for (final o in occurrences)
        if (o.labelId != null) o.labelId!,
    };

    final data = <String, dynamic>{
      'app': appId,
      'version': exportVersion,
      'kind': kindRangeExport,
      'exportedAt': AppDateUtils.now().toIso8601String(),
      'range': {
        'start': AppDateUtils.formatDay(s),
        'end': AppDateUtils.formatDay(e),
      },
      'occurrences': [for (final o in occurrences) _occurrenceJson(o)],
      'labels': [
        for (final l in labels)
          if (usedLabels.contains(l.id)) l.toJson(),
      ],
      'tasks': [
        for (final d in involvedDefinitions.whereType<TaskDefinition>())
          d.toJson(),
      ],
      'events': [
        for (final d in involvedDefinitions.whereType<EventDefinition>())
          d.toJson(),
      ],
      'taskOccurrences': [
        for (final r in records.whereType<TaskOccurrenceRecord>())
          if (keys.contains(r.compositeKey)) r.toJson(),
      ],
      'eventOccurrences': [
        for (final r in records.whereType<EventOccurrenceRecord>())
          if (keys.contains(r.compositeKey)) r.toJson(),
      ],
      'dayNotes': [
        for (final n in await _storage.getDayNotesForDateRange(s, e))
          n.toJson(),
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// One resolved occurrence: identity, placement, visibility, origin,
  /// existence source, resolved fields, and (tasks) recorded facts.
  static Map<String, dynamic> _occurrenceJson(Occurrence o) {
    final base = <String, dynamic>{
      'identity': {
        'definitionId': o.definitionId,
        'anchorDate': AppDateUtils.formatDay(o.anchorDate),
      },
      'type': o is TaskOccurrence ? 'task' : 'event',
      'title': o.title,
      'description': o.description,
      'labelId': o.labelId,
      // In the definition's own days and clock: an export is data, not a
      // view, so it does not depend on the exporting device's zone.
      'startDay': AppDateUtils.formatDay(o.resolved.startDay),
      'endDay': AppDateUtils.formatDay(
        AppDateUtils.addDays(
          o.resolved.startDay,
          o.resolved.timing.endDayOffset,
        ),
      ),
      'timing': o.resolved.timing.toJson(),
      'visibility': o.visibility.name,
      'origin': o.origin.name,
      'existenceSource': o.existenceSource.name,
    };
    return switch (o) {
      EventOccurrence(:final fields) => {...base, 'location': fields.location},
      TaskOccurrence(:final fields, :final facts) => {
        ...base,
        'checklist': [
          for (final item in o.resolvedChecklist)
            {
              'id': item.id,
              'text': item.text,
              'status': item.occurrenceStatus.name,
            },
        ],
        'templateItemCount': fields.checklist.length,
        'status': facts.status.name,
        'completedOn': facts.completedOnText,
        'note': facts.note,
      },
    };
  }
}
