import 'package:drift/drift.dart';

import '../../shared/utils/date_utils.dart';
import '../database/app_database.dart';
import '../database/converters.dart';
import '../models/day_note.dart';
import '../models/definition_base.dart';
import '../models/event_definition.dart';
import '../models/occurrence_records.dart';
import '../models/task_definition.dart';
import '../models/task_label.dart';
import '../models/trash_item.dart';
import 'storage_exception.dart';

/// Drift persistence for the occurrence data domain, labels, day notes,
/// the Trash and analytics widgets. Definitions are read whole — every
/// consumer projects them in memory — so the only date-bounded reads are
/// the record fetches a projection needs and the day notes of a range.
class StorageService {
  StorageService({required AppDatabase db}) : _db = db;

  final AppDatabase _db;

  /// Runs [action] inside one database transaction.
  Future<T> transaction<T>(Future<T> Function() action) =>
      _db.transaction(action);

  Future<void> closeDatabase() => _db.close();

  /// Counts the writes that change what a reader could have read, so a
  /// computation can tell whether one landed while it ran.
  int get writeGeneration => _writeGeneration;
  int _writeGeneration = 0;

  /// Runs [op]; a failure is thrown as a [StorageException] naming [action].
  /// An `Error` is a programming error and propagates.
  Future<void> _write(
    String action,
    Future<void> Function() op, {
    bool counts = true,
  }) async {
    try {
      await op();
    } on Exception catch (e) {
      throw StorageException(action, e);
    }
    if (counts) {
      _writeGeneration++;
    }
  }

  // ── Definitions, base-typed (the one place task/event storage is chosen) ──

  Future<void> saveDefinition(DefinitionBase d) => switch (d) {
    TaskDefinition() => saveTaskDefinition(d),
    EventDefinition() => saveEvent(d),
    _ => throw ArgumentError('unknown definition kind: ${d.runtimeType}'),
  };

  /// Deletes the definition and its records.
  Future<void> deleteDefinition(DefinitionBase d) => switch (d) {
    TaskDefinition() => deleteTaskDefinition(d.id),
    EventDefinition() => deleteEvent(d.id),
    _ => throw ArgumentError('unknown definition kind: ${d.runtimeType}'),
  };

  // ── Events ──────────────────────────────────────────────────────────

  Future<void> saveEvent(EventDefinition event) => _write(
    'saving event',
    () => _db
        .into(_db.eventDefinitions)
        .insertOnConflictUpdate(eventDefinitionToCompanion(event)),
  );

  /// Deletes the definition and its records.
  Future<void> deleteEvent(String id) => _write('deleting event', () async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.occurrenceRecords,
      )..where((t) => t.definitionId.equals(id))).go();
      await (_db.delete(
        _db.eventDefinitions,
      )..where((t) => t.id.equals(id))).go();
    });
  });

  Future<EventDefinition?> getEvent(String id) async {
    final row = await (_db.select(
      _db.eventDefinitions,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : eventDefinitionFromRow(row);
  }

  Future<List<EventDefinition>> getAllEvents() async =>
      (await _db.select(_db.eventDefinitions).get())
          .map(eventDefinitionFromRow)
          .toList();

  // ── Tasks ───────────────────────────────────────────────────────────

  Future<void> saveTaskDefinition(TaskDefinition task) => _write(
    'saving task',
    () => _db
        .into(_db.taskDefinitions)
        .insertOnConflictUpdate(taskDefinitionToCompanion(task)),
  );

  /// Deletes the definition and its records.
  Future<void> deleteTaskDefinition(String id) =>
      _write('deleting task', () async {
        await _db.transaction(() async {
          await (_db.delete(
            _db.occurrenceRecords,
          )..where((t) => t.definitionId.equals(id))).go();
          await (_db.delete(
            _db.taskDefinitions,
          )..where((t) => t.id.equals(id))).go();
        });
      });

  Future<TaskDefinition?> getTaskDefinition(String id) async {
    final row = await (_db.select(
      _db.taskDefinitions,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : taskDefinitionFromRow(row);
  }

  Future<List<TaskDefinition>> getAllTaskDefinitions() async =>
      (await _db.select(_db.taskDefinitions).get())
          .map(taskDefinitionFromRow)
          .toList();

  // ── Occurrence records (both kinds, one table) ──────────────────────

  /// Writes the record and, in the same transaction, unsettles its owner.
  Future<void> saveRecord(OccurrenceRecord r) => _write(
    'saveRecord',
    () => _db.transaction(() async {
      await _db
          .into(_db.occurrenceRecords)
          .insertOnConflictUpdate(occurrenceRecordToCompanion(r));
      await _unsettle(r.definitionId);
    }),
  );

  /// Deletes the record and, in the same transaction, unsettles the owner its
  /// row names; a key with no row deletes and unsettles nothing.
  Future<void> deleteRecordByKey(String compositeKey) => _write(
    'deleteRecordByKey',
    () => _db.transaction(() async {
      final deleted = await (_db.delete(
        _db.occurrenceRecords,
      )..where((t) => t.compositeKey.equals(compositeKey))).goAndReturn();
      for (final row in deleted) {
        await _unsettle(row.definitionId);
      }
    }),
  );

  /// Nulls a task's settled-through day because one of its records
  /// changed; a no-op for an event's record or a day already null.
  Future<void> _unsettle(String definitionId) =>
      (_db.update(_db.taskDefinitions)..where(
            (t) => t.id.equals(definitionId) & t.settledThrough.isNotNull(),
          ))
          .write(const TaskDefinitionsCompanion(settledThrough: Value(null)));

  /// Every task's settled-through day, where one is stored.
  Future<Map<String, DateTime>> settledThroughDays() async {
    final rows = await (_db.select(
      _db.taskDefinitions,
    )..where((t) => t.settledThrough.isNotNull())).get();
    return {for (final r in rows) r.id: r.settledThrough!};
  }

  /// Stores a task's settled-through day. Derived state: no change event
  /// follows and the write generation does not move.
  Future<void> setSettledThrough(String taskId, DateTime day) => _write(
    'setSettledThrough',
    () => (_db.update(_db.taskDefinitions)..where((t) => t.id.equals(taskId)))
        .write(TaskDefinitionsCompanion(settledThrough: Value(day))),
    counts: false,
  );

  Future<OccurrenceRecord?> getRecord(
    String definitionId,
    DateTime anchor,
  ) async {
    final key = OccurrenceRecord.buildCompositeKey(definitionId, anchor);
    final row = await (_db.select(
      _db.occurrenceRecords,
    )..where((t) => t.compositeKey.equals(key))).getSingleOrNull();
    return row == null ? null : occurrenceRecordFromRow(row);
  }

  Future<List<OccurrenceRecord>> getRecordsForDefinition(
    String definitionId,
  ) async =>
      (await (_db.select(
            _db.occurrenceRecords,
          )..where((t) => t.definitionId.equals(definitionId))).get())
          .map(occurrenceRecordFromRow)
          .toList();

  /// Records whose anchor lies in `[start, end]` (either bound optional),
  /// plus every row that places its occurrence itself, whatever its anchor:
  /// the fetch policy of the loader.
  Future<List<OccurrenceRecord>> fetchRecords({
    DateTime? start,
    DateTime? end,
    OccurrenceKind? kind,
  }) async {
    final query = _db.select(_db.occurrenceRecords)
      ..where(
        (t) =>
            t.hasMovement.equals(true) |
            Expression.and([
              if (start != null)
                t.anchorDate.isBiggerOrEqualValue(
                  AppDateUtils.formatDay(start),
                ),
              if (end != null)
                t.anchorDate.isSmallerOrEqualValue(AppDateUtils.formatDay(end)),
            ]),
      );
    if (kind != null) {
      query.where((t) => t.kind.equals(kind.name));
    }
    return (await query.get()).map(occurrenceRecordFromRow).toList();
  }

  /// The records with these composite keys, in one query.
  Future<List<OccurrenceRecord>> getRecordsByKeys(Iterable<String> keys) async {
    final list = keys.toList();
    if (list.isEmpty) {
      return const [];
    }
    final query = _db.select(_db.occurrenceRecords)
      ..where((t) => t.compositeKey.isIn(list));
    return (await query.get()).map(occurrenceRecordFromRow).toList();
  }

  Future<List<OccurrenceRecord>> getAllRecords({OccurrenceKind? kind}) async {
    final query = _db.select(_db.occurrenceRecords);
    if (kind != null) {
      query.where((t) => t.kind.equals(kind.name));
    }
    return (await query.get()).map(occurrenceRecordFromRow).toList();
  }

  // ── Labels ──────────────────────────────────────────────────────────

  Future<void> saveLabel(TaskLabel label) => _write(
    'saving label',
    () => _db
        .into(_db.taskLabels)
        .insertOnConflictUpdate(taskLabelToCompanion(label)),
  );

  /// Deletes the label row only. Clearing the label's identity from every
  /// definition, rule and pin is the repository's cascade, run in the same
  /// transaction.
  Future<void> deleteLabelRow(String id) => _write(
    'deleting label',
    () => (_db.delete(_db.taskLabels)..where((t) => t.id.equals(id))).go(),
  );

  Future<void> updateLabelSortOrders(Map<String, int> idToSortOrder) => _write(
    'reordering labels',
    () => _db.batch((batch) {
      for (final entry in idToSortOrder.entries) {
        batch.update(
          _db.taskLabels,
          TaskLabelsCompanion(sortOrder: Value(entry.value)),
          where: (t) => t.id.equals(entry.key),
        );
      }
    }),
  );

  Future<List<TaskLabel>> getAllLabels() async {
    final query = _db.select(_db.taskLabels)
      ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
    return (await query.get()).map(taskLabelFromRow).toList();
  }

  Future<TaskLabel?> getLabel(String id) async {
    final row = await (_db.select(
      _db.taskLabels,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : taskLabelFromRow(row);
  }

  // ── Day notes ───────────────────────────────────────────────────────

  Future<void> saveDayNote(DayNote note) => _write(
    'saving day note',
    () =>
        _db.into(_db.dayNotes).insertOnConflictUpdate(dayNoteToCompanion(note)),
  );

  Future<void> deleteDayNote(String id) => _write(
    'deleting day note',
    () => (_db.delete(_db.dayNotes)..where((t) => t.id.equals(id))).go(),
  );

  Future<DayNote?> getDayNote(String id) async {
    final row = await (_db.select(
      _db.dayNotes,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : dayNoteFromRow(row);
  }

  Future<List<DayNote>> getDayNotesForDateRange(
    DateTime start,
    DateTime end,
  ) async {
    final query = _db.select(_db.dayNotes)
      ..where(
        (t) =>
            t.date.isBiggerOrEqualValue(AppDateUtils.formatDay(start)) &
            t.date.isSmallerOrEqualValue(AppDateUtils.formatDay(end)),
      )
      ..orderBy([
        (t) => OrderingTerm.asc(t.date),
        (t) => OrderingTerm.asc(t.timestamp),
      ]);
    return (await query.get()).map(dayNoteFromRow).toList();
  }

  Future<List<DayNote>> getAllDayNotes() async =>
      (await _db.select(_db.dayNotes).get()).map(dayNoteFromRow).toList();

  // ── Analytics widgets ───────────────────────────────────────────────

  Future<List<AnalyticsWidgetData>> getAllAnalyticsWidgets() async {
    final query = _db.select(_db.analyticsWidgets)
      ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]);
    return query.get();
  }

  Future<void> saveAnalyticsWidget(AnalyticsWidgetsCompanion companion) =>
      _write(
        'saving analytics widget',
        () => _db.into(_db.analyticsWidgets).insertOnConflictUpdate(companion),
        counts: false,
      );

  /// Saves the widget and renumbers the list by [sortOrders] in one
  /// transaction: a restore lands the widget in its place or not at all.
  Future<void> saveAnalyticsWidgetAt(
    AnalyticsWidgetsCompanion companion,
    Map<String, int> sortOrders,
  ) => _write(
    'saving analytics widget',
    () => _db.transaction(() async {
      await _db.into(_db.analyticsWidgets).insertOnConflictUpdate(companion);
      await _setAnalyticsWidgetSortOrders(sortOrders);
    }),
    counts: false,
  );

  /// Deletes the widget and renumbers the rest by [remainingSortOrders] in
  /// one transaction.
  Future<void> deleteAnalyticsWidget(
    String id,
    Map<String, int> remainingSortOrders,
  ) => _write(
    'deleting analytics widget',
    () => _db.transaction(() async {
      await (_db.delete(
        _db.analyticsWidgets,
      )..where((t) => t.id.equals(id))).go();
      await _setAnalyticsWidgetSortOrders(remainingSortOrders);
    }),
    counts: false,
  );

  Future<void> updateAnalyticsWidgetSortOrders(
    Map<String, int> idToSortOrder,
  ) => _write(
    'reordering analytics widgets',
    () => _setAnalyticsWidgetSortOrders(idToSortOrder),
    counts: false,
  );

  Future<void> _setAnalyticsWidgetSortOrders(Map<String, int> idToSortOrder) =>
      _db.batch((batch) {
        for (final entry in idToSortOrder.entries) {
          batch.update(
            _db.analyticsWidgets,
            AnalyticsWidgetsCompanion(sortOrder: Value(entry.value)),
            where: (t) => t.id.equals(entry.key),
          );
        }
      });

  // ── Trash ───────────────────────────────────────────────────────────

  Future<void> saveTrashItem(TrashItem item) => _write(
    'saving trash item',
    () =>
        _db.into(_db.trash).insertOnConflictUpdate(trashItemToCompanion(item)),
  );

  Future<TrashItem?> getTrashItem(String id) async {
    final row = await (_db.select(
      _db.trash,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : trashItemFromRow(row);
  }

  /// Newest deleted first.
  Future<List<TrashItem>> getTrashItems() async {
    final query = _db.select(_db.trash)
      ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]);
    return (await query.get()).map(trashItemFromRow).toList();
  }

  Future<void> deleteTrashItem(String id) => _write(
    'deleting trash item',
    () => (_db.delete(_db.trash)..where((t) => t.id.equals(id))).go(),
  );

  Future<void> clearTrash() =>
      _write('emptying the trash', () => _db.delete(_db.trash).go());

  // ── Whole-domain reset ──────────────────────────────────────────────

  Future<void> clearOccurrenceDomain() => _write('clearing data', () async {
    await _db.transaction(() async {
      await _db.delete(_db.eventDefinitions).go();
      await _db.delete(_db.taskDefinitions).go();
      await _db.delete(_db.occurrenceRecords).go();
      await _db.delete(_db.taskLabels).go();
      await _db.delete(_db.dayNotes).go();
      await _db.delete(_db.trash).go();
    });
  });
}
