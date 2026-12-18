import 'dart:async';
import 'dart:convert';

import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:recurrence_kit/recurrence_kit.dart';
import 'package:uuid/uuid.dart';

import '../../domain/definition_edit.dart';
import '../../domain/definition_write.dart';
import '../../domain/occurrence/edit_census.dart';
import '../../domain/occurrence/history_diff.dart';
import '../../domain/occurrence/in_force.dart';
import '../../domain/occurrence/label_lifecycle.dart';
import '../../domain/occurrence/occurrence_projector.dart';
import '../../domain/occurrence/resolution.dart';
import '../../domain/occurrence/schedule_chain.dart';
import '../../shared/utils/date_utils.dart';
import '../database/converters.dart';
import '../models/archive_state.dart';
import '../models/day_note.dart';
import '../models/definition_base.dart';
import '../models/event_definition.dart';
import '../models/occurrence.dart';
import '../models/occurrence_checklist_custom_item.dart';
import '../models/occurrence_checklist_state.dart';
import '../models/occurrence_records.dart';
import '../models/occurrence_state.dart';
import '../models/reminder.dart';
import '../models/schedule.dart';
import '../models/series_rule.dart';
import '../models/task_definition.dart';
import '../models/task_label.dart';
import '../models/trash_item.dart';
import '../models/user_settings.dart';
import '../services/change_set.dart';
import '../services/docket_import_export_service.dart';
import '../services/docket_view_builder.dart';
import '../services/import_validator.dart';
import '../services/notification_service.dart';
import '../services/occurrence_loader.dart';
import '../services/reminder_scheduler.dart';
import '../services/restore_validator.dart';
import '../services/storage_exception.dart';
import '../services/storage_service.dart';
import 'data_change_event.dart';
import 'view_models.dart';

export 'data_change_event.dart';
export 'view_models.dart';

/// The reach of an occurrence-page edit.
enum EditScope { thisOccurrence, thisAndFuture }

/// A write of an existing definition after the repository has worked out
/// what it means: the definition as it will be stored, the comparison
/// census's record writes, and every question the derivation and the
/// census raised.
final class SavePlan {
  const SavePlan({
    required this.before,
    required this.after,
    required this.census,
    this.overlaps = const [],
  });

  final DefinitionBase before;
  final DefinitionBase after;
  final CensusOutcome census;

  /// Questions the derivation raised: a dated change over a later dated
  /// change of the same field.
  final List<ValueQuestion> overlaps;

  List<Question> get questions => [...overlaps, ...census.questions];
}

/// What a restore from the Trash came to: an outcome, or a conflict for the
/// caller to resolve.
sealed class TrashRestore {
  const TrashRestore();
}

/// A restore that ran: restored, or failed with its reason. Replace and
/// copy produce only these.
sealed class TrashRestoreOutcome extends TrashRestore {
  const TrashRestoreOutcome();
}

final class TrashRestored extends TrashRestoreOutcome {
  const TrashRestored();
}

/// A live item has the id of an item in the row: the user chooses replace,
/// keep, keep both, or merge.
final class TrashConflict extends TrashRestore {
  const TrashConflict({required this.live, required this.item});

  final DefinitionBase live;
  final TrashItem item;
}

final class TrashRestoreFailed extends TrashRestoreOutcome {
  const TrashRestoreFailed(this.reason);

  final String reason;
}

/// A Trash row's payload read on its way out: its bundles, or the reason it
/// cannot be read.
sealed class _TrashRead {
  const _TrashRead();
}

final class _TrashBundles extends _TrashRead {
  const _TrashBundles(this.bundles);

  final List<TrashBundle> bundles;
}

final class _TrashUnreadable extends _TrashRead {
  const _TrashUnreadable(this.reason);

  final String reason;
}

/// What ending a series before an occurrence comes to: the occurrence page's
/// bottom link and its action, from one check.
sealed class EndingBefore {
  const EndingBefore();
}

/// The end can be written: [plan] ends the series the day before the
/// occurrence's own day.
final class EndingPlanned extends EndingBefore {
  const EndingPlanned(this.plan);

  final SeriesEnd plan;
}

/// Nothing of the series lies before the occurrence, or it is a one-off's:
/// ending before it is deleting the definition.
final class EndingDeletesDefinition extends EndingBefore {
  const EndingDeletesDefinition();
}

/// No end can be written before the occurrence: it lies past the series'
/// end, or the days before it are all paused or before the series' start.
final class EndingUnavailable extends EndingBefore {
  const EndingUnavailable();
}

/// Thrown inside a batch when an approved action cannot be applied; the
/// batch rolls back and [reason] is shown.
class BatchAbort implements Exception {
  const BatchAbort(this.reason);

  final String reason;
}

/// App-facing façade over storage. Writes of the planner's data go through
/// the domain's semantics; the day, Agenda, month and overdue views are
/// built by [DocketViewBuilder].
class DocketRepository {
  DocketRepository({
    required StorageService storageService,
    required NotificationService notificationService,
    required UserSettings Function() getSettings,
  }) : _storage = storageService,
       _importExport = DocketImportExportService(storage: storageService),
       _viewBuilder = DocketViewBuilder(storage: storageService) {
    _validator = ImportValidator(repository: this, storage: storageService);
    _reminderScheduler = ReminderScheduler(
      notificationService: notificationService,
      storageService: storageService,
      getSettings: getSettings,
      overdueCount: _viewBuilder.loadOverdueCount,
    );
  }

  final StorageService _storage;
  final DocketImportExportService _importExport;
  final DocketViewBuilder _viewBuilder;
  late final ImportValidator _validator;
  late final ReminderScheduler _reminderScheduler;

  final _dataChangedController = StreamController<DataChangeEvent>.broadcast();
  Stream<DataChangeEvent> get dataChangedStream =>
      _dataChangedController.stream;
  bool _disposed = false;
  Timer? _uiReloadTimer;
  Timer? _syncDebounceTimer;

  /// The committed change waiting for [changeDeliveryDelay] to pass, and,
  /// apart from it, what a batch in flight has raised so far: a batch that
  /// fails drops only its own.
  DataChangeEvent? _queuedEvent;
  DataChangeEvent? _batchEvent;

  Map<String, TaskLabel> _labelsCache = {};

  Future<void> initialize() => _refreshLabelsCache();

  Future<void> _refreshLabelsCache() async {
    final labels = await _storage.getAllLabels();
    _labelsCache = {for (final l in labels) l.id: l};
  }

  // ── Change broadcast ────────────────────────────────────────────────

  /// Listeners hear of committed writes once this long passes without
  /// another; the writes in between reach them as one change.
  static const changeDeliveryDelay = Duration(milliseconds: 100);

  /// Reminders are re-planned once this long passes after listeners last
  /// heard of a change that affects them.
  static const reminderSyncDelay = Duration(seconds: 3);

  /// A committed write. The caches answer it before the write returns: the view
  /// builder's for its event, the labels for a label or bulk change. The UI
  /// hears of it once [changeDeliveryDelay] passes, merged with the writes
  /// before then.
  Future<void> _notify(DataChangeEvent changeEvent) async {
    if (_disposed) {
      return;
    }
    if (_batchDepth > 0) {
      // Delivered once, after the batch commits.
      _batchEvent = _batchEvent?.merge(changeEvent) ?? changeEvent;
      return;
    }
    _viewBuilder.invalidateForEvent(changeEvent);
    if (changeEvent.type == DataChangeType.label ||
        changeEvent.type == DataChangeType.bulk) {
      await _refreshLabelsCache();
    }
    _queuedEvent = _queuedEvent?.merge(changeEvent) ?? changeEvent;
    _uiReloadTimer?.cancel();
    _uiReloadTimer = Timer(changeDeliveryDelay, () {
      if (_disposed) {
        return;
      }
      final event = _queuedEvent!;
      _queuedEvent = null;
      _dataChangedController.add(event);
      _scheduleSyncDebounce(event);
    });
  }

  static bool _affectsNotifications(DataChangeType type) =>
      type != DataChangeType.note && type != DataChangeType.label;

  void _scheduleSyncDebounce(DataChangeEvent event) {
    if (!_affectsNotifications(event.type)) {
      return;
    }
    _syncDebounceTimer?.cancel();
    _syncDebounceTimer = Timer(reminderSyncDelay, syncReminders);
  }

  /// Re-plans every notification from the current state: after a write
  /// (debounced), after a settings change, at a cold start. Best-effort: a
  /// failed read leaves the scheduled notifications as they were, a plugin
  /// call that fails partway can leave part of the plan scheduled, and the
  /// next data change retries.
  Future<void> syncReminders() async {
    if (_disposed) {
      return;
    }
    try {
      await _reminderScheduler.syncAllReminders();
    } on Exception catch (_) {
      // The next data change retries.
    }
  }

  /// Runs any debounce-pending notification sync now; called when the app
  /// leaves the foreground, since timers do not survive suspension.
  Future<void> flushPendingNotificationSync() async {
    final pending = _queuedEvent;
    final syncQueued = _syncDebounceTimer?.isActive ?? false;
    final coalescerQueued =
        (_uiReloadTimer?.isActive ?? false) &&
        pending != null &&
        _affectsNotifications(pending.type);
    if (!syncQueued && !coalescerQueued) {
      return;
    }
    _syncDebounceTimer?.cancel();
    await syncReminders();
  }

  /// Greater than zero while a change set runs inside one transaction. A
  /// storage failure then aborts the batch instead of being reported as a
  /// false return, and notifications are queued until the batch commits.
  int _batchDepth = 0;

  Future<bool> _mutate(
    Future<void> Function() operation,
    DataChangeEvent event,
  ) async {
    try {
      await operation();
      await _notify(event);
      return true;
    } on StorageException catch (_) {
      if (_batchDepth > 0) {
        rethrow;
      }
      return false;
    }
  }

  /// Runs [body] as one transaction. Notifications raised inside are coalesced
  /// into a single bulk notification after commit — carrying the union of their
  /// definition ids and dates, so consumers invalidate only what the batch
  /// touched — or dropped on rollback, the batch's own and nothing else. A
  /// [BatchAbort] or storage failure rolls everything back and is reported as
  /// the reason; null means success.
  Future<String?> _runBatch(Future<void> Function() body) async {
    _batchDepth++;
    try {
      await _storage.transaction(body);
    } on BatchAbort catch (e) {
      return _rolledBack(e.reason);
    } on StorageException catch (e) {
      return _rolledBack('the storage write failed (${e.operation})');
    } on FormatException catch (e) {
      // A row that will not parse or a model that refuses a value: rolled
      // back and reported in its own words. Any other `Error`, a
      // `RangeError` included, is a programming error and propagates.
      return _rolledBack(e.message);
    } on ArgumentError catch (e) {
      if (e is RangeError) {
        rethrow;
      }
      return _rolledBack('${e.message}');
    } finally {
      _batchDepth--;
    }
    final raised = _batchEvent;
    _batchEvent = null;
    await _notify(
      DataChangeEvent(
        type: DataChangeType.bulk,
        definitionIds: raised?.definitionIds,
        affectedDates: raised?.affectedDates,
      ),
    );
    return null;
  }

  /// A batch rolled back for [reason]: its notifications are dropped with it.
  String _rolledBack(String reason) {
    _batchEvent = null;
    return reason;
  }

  // ── Labels ──────────────────────────────────────────────────────────

  List<TaskLabel> getAllLabels() =>
      _labelsCache.values.toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

  TaskLabel? getLabel(String id) => _labelsCache[id];

  /// A stored label's name for the review's texts, or the id when no stored
  /// label carries it.
  String labelName(String id) => _labelsCache[id]?.name ?? id;

  /// A label's name from [created] (labels a change set writes, which its plans
  /// name before the write), else as [labelName] gives it.
  LabelName labelNamesWith(Iterable<TaskLabel> created) {
    final names = {for (final l in created) l.id: l.name};
    return (id) => names[id] ?? labelName(id);
  }

  /// Throws [FormatException] for a blank name: this is where a label's write
  /// is accepted.
  Future<bool> saveLabel(TaskLabel label) {
    if (TaskLabel.nameProblem(label.name) case final problem?) {
      throw FormatException(problem);
    }
    return _mutate(
      () => _storage.saveLabel(label),
      const DataChangeEvent(type: DataChangeType.label),
    );
  }

  /// Saves a new label with the cache's count as its sort order (the app's
  /// own writes keep the orders dense; a restore's labels carry their own);
  /// the label, or null when the write fails.
  Future<TaskLabel?> createLabel({
    required String name,
    required int colorValue,
  }) async {
    final label = TaskLabel.create(
      name: name,
      colorValue: colorValue,
      sortOrder: _labelsCache.length,
    );
    return await saveLabel(label) ? label : null;
  }

  /// Deletes the label, clears its identity everywhere it is assigned, on
  /// live items and on the items in the Trash, and renumbers the remaining
  /// labels, in one transaction, so the list's length is the next free sort
  /// order. A Trash row that cannot be read is left as it is: no way out of
  /// the Trash takes it.
  Future<bool> deleteLabel(String id) => _mutate(
    () => _storage.transaction(() async {
      final definitions = <DefinitionBase>[
        ...await _storage.getAllTaskDefinitions(),
        ...await _storage.getAllEvents(),
      ];
      for (final d in definitions) {
        final stripped = LabelLifecycle.definitionWithoutLabel(d, id);
        if (!identical(stripped, d)) {
          await _storage.saveDefinition(stripped);
        }
      }
      final records = await _storage.getAllRecords();
      for (final r in records) {
        final stripped = LabelLifecycle.recordWithoutLabel(r, id);
        if (!identical(stripped, r)) {
          await _storage.saveRecord(stripped);
        }
      }
      for (final item in await _storage.getTrashItems()) {
        if (_bundlesOf(item) case _TrashBundles(:final bundles)
            when bundles.any(
              (b) => LabelLifecycle.labelsNamedBy(
                b.definition,
                b.records,
              ).contains(id),
            )) {
          await _storage.saveTrashItem(
            TrashItem.of(
              [
                for (final b in bundles)
                  TrashBundle(
                    LabelLifecycle.definitionWithoutLabel(b.definition, id),
                    [
                      for (final r in b.records)
                        LabelLifecycle.recordWithoutLabel(r, id),
                    ],
                  ),
              ],
              title: item.title,
              deletedAt: item.deletedAt,
              id: item.id,
            ),
          );
        }
      }
      await _storage.deleteLabelRow(id);
      final remaining = await _storage.getAllLabels();
      await _storage.updateLabelSortOrders(
        _sortOrders([for (final l in remaining) l.id]),
      );
    }),
    const DataChangeEvent(type: DataChangeType.bulk),
  );

  // ── Reads ───────────────────────────────────────────────────────────

  Future<DayData> getDayData(DateTime date) => _viewBuilder.getDayData(date);
  Future<Map<DateTime, DayData>> loadAgendaRange(
    DateTime start,
    DateTime end, {
    required RowTest lists,
  }) => _viewBuilder.loadAgendaRange(start, end, lists: lists);
  Future<List<DateTime>> nextAgendaDaysAfter(
    DateTime day,
    int count, {
    required RowTest lists,
  }) => _viewBuilder.nextAgendaDaysAfter(day, count, lists: lists);
  Future<List<DateTime>> previousAgendaDaysBefore(
    DateTime day,
    int count, {
    required RowTest lists,
  }) => _viewBuilder.previousAgendaDaysBefore(day, count, lists: lists);
  Map<DateTime, DaySummary> getMonthSummary(DateTime month) =>
      _viewBuilder.getMonthSummary(month);
  Future<void> loadMonthSummary(DateTime month) =>
      _viewBuilder.loadMonthSummary(month, _labelsCache);
  bool isMonthSummaryLoaded(DateTime month) =>
      _viewBuilder.isMonthSummaryLoaded(month);
  Future<int> loadOverdueCount(DateTime now) =>
      _viewBuilder.loadOverdueCount(now);
  Future<List<TaskOccurrence>> getOverdueTasks(DateTime now) =>
      _viewBuilder.getOverdueTasks(now);
  Future<List<TaskOccurrence>> overdueCandidates(DateTime now) =>
      _viewBuilder.overdueCandidates(now);

  /// Per definition id, its occurrence nearest to today: the Plans list's sort
  /// key, and its liveness (the live/prior partition).
  Future<Map<String, NearestOccurrence>> nearestOccurrences() =>
      _viewBuilder.nearestOccurrences();

  Future<List<EventDefinition>> getAllEvents() => _storage.getAllEvents();
  Future<EventDefinition?> getEvent(String id) => _storage.getEvent(id);
  Future<List<TaskDefinition>> getAllTaskDefinitions() =>
      _storage.getAllTaskDefinitions();
  Future<TaskDefinition?> getTaskDefinition(String id) =>
      _storage.getTaskDefinition(id);

  /// The own occurrence of each one-off in [definitions] that has one, by
  /// definition id.
  Future<Map<String, Occurrence>> getOneOffOccurrences(
    Iterable<DefinitionBase> definitions,
  ) => _viewBuilder.oneOffOccurrences(definitions);

  /// The occurrence with [identity] as it currently projects, or null when
  /// it does not exist.
  Future<Occurrence?> getOccurrence(OccurrenceIdentity identity) async {
    final definition = await _definition(identity.definitionId);
    return definition == null
        ? null
        : _occurrenceOf(definition, identity.anchorDate);
  }

  /// [identity]'s occurrence as the pages follow it: a one-off through its
  /// definition, whose date a save may have moved; a series day by its anchor.
  /// Null once gone.
  Future<Occurrence?> followOccurrence(OccurrenceIdentity identity) async {
    final definition = await _definition(identity.definitionId);
    return definition == null
        ? null
        : _occurrenceOf(
            definition,
            definition.oneOff?.date ?? identity.anchorDate,
          );
  }

  Future<Occurrence?> _occurrenceOf(
    DefinitionBase definition,
    DateTime anchor,
  ) async => OccurrenceProjector.occurrenceAt(
    definition,
    anchor: anchor,
    record: await _storage.getRecord(definition.id, anchor),
    zone: AppDateUtils.deviceZone,
  );

  Future<DefinitionBase?> _definition(String id) async =>
      await _storage.getTaskDefinition(id) ?? await _storage.getEvent(id);

  /// Saves [r], or deletes its row when it carries nothing.
  Future<void> _storeRecord(OccurrenceRecord r) => r.isEmpty
      ? _storage.deleteRecordByKey(r.compositeKey)
      : _storage.saveRecord(r);

  static DataChangeType _typeOf(DefinitionBase d) =>
      d is TaskDefinition ? DataChangeType.task : DataChangeType.event;

  static DataChangeType _occurrenceTypeOf(DefinitionBase d) =>
      d is TaskDefinition
      ? DataChangeType.taskOccurrence
      : DataChangeType.eventOccurrence;

  // ── Definition saves ────────────────────────────────────────────────

  /// The count question a cadence change in [edit] raises on [existing]:
  /// null when the edit does not change the cadence of a recurring
  /// definition's current window or that window is not count-limited.
  CountChoice? countChoiceFor(DefinitionBase existing, DefinitionEdit edit) {
    final base = existing.recurring;
    final proposed = edit.valueOf(EditField.recurrence) as RecurrenceRule?;
    if (base == null || proposed == null) {
      return null;
    }
    return EditCensus.countChoice(
      before: base,
      boundary: AppDateUtils.today,
      proposed: proposed,
    );
  }

  /// The comparison census for writing [after] over [before]: every
  /// recorded day from [boundary] on, under [answers].
  CensusOutcome _census(
    DefinitionBase before,
    DefinitionBase after,
    Iterable<OccurrenceRecord> records,
    DateTime boundary,
    CensusAnswers answers, {
    LabelName? labelName,
  }) => EditCensus.compare(
    before: before,
    after: after,
    records: records,
    boundary: boundary,
    answers: answers,
    subject: InForce.on(before, AppDateUtils.today).title,
    zone: AppDateUtils.deviceZone,
    labelName: labelName ?? this.labelName,
  );

  /// [after] with the census's kept days as kept-occurrence rules.
  static DefinitionBase _withKeptDays(
    DefinitionBase after,
    Iterable<DateTime> keptDays,
  ) {
    final series = after.recurring;
    if (series == null || keptDays.isEmpty) {
      return after;
    }
    final have = ScheduleChain.keptDays(series).toSet();
    final added = [
      for (final d in keptDays)
        if (!have.contains(d)) SeriesRule.keptOccurrence(d),
    ];
    if (added.isEmpty) {
      return after;
    }
    return after.withSchedule(
      series.withChain(
        recurrence: series.recurrence,
        rules: [...series.rules, ...added],
      ),
    );
  }

  /// Writes a [SavePlan] atomically: the definition, then the census's
  /// record deletions and writes, then [also], a kind's own step (the
  /// revive's removal of its one-off, the conversion's one-off), with
  /// [alsoIds] the definitions that step touches, for the change event.
  /// The plan's questions must be answered (the census then carries no
  /// question); [apply] checks that first. Runs inside [apply]'s batch, which
  /// a plan naming a label that is not stored aborts.
  Future<bool> commitSave(
    SavePlan plan, {
    Future<void> Function()? also,
    Set<String> alsoIds = const {},
  }) async {
    final before = plan.before;
    final after = plan.after;
    await _requireStoredLabels(before, {
      if (!identical(before, after)) ...LabelLifecycle.labelsNamedBy(after),
      ...LabelLifecycle.labelsPinnedBy(plan.census.recordsToWrite),
    });
    return _mutate(
      () => _storage.transaction(() async {
        await _moveOneOffRecord(before, after);
        if (!identical(before, after)) {
          await _storage.saveDefinition(after);
        }
        for (final key in plan.census.recordsToDelete) {
          await _storage.deleteRecordByKey(key);
        }
        for (final r in plan.census.recordsToWrite) {
          await _storeRecord(r);
        }
        await also?.call();
      }),
      DataChangeEvent(
        type: alsoIds.isEmpty ? _typeOf(after) : DataChangeType.bulk,
        definitionIds: {after.id, ...alsoIds},
      ),
    );
  }

  /// Stores a new definition.
  Future<bool> _commitCreate(DefinitionBase draft) async {
    await _requireStoredLabels(draft, LabelLifecycle.labelsNamedBy(draft));
    return _mutate(
      () => _storage.saveDefinition(draft),
      DataChangeEvent(type: _typeOf(draft), definitionIds: {draft.id}),
    );
  }

  /// Refuses a write for [definition] when a label among [named], the ones
  /// the write names, is not stored: the batch it runs in is aborted.
  Future<void> _requireStoredLabels(
    DefinitionBase definition,
    Set<String> named,
  ) async {
    if (named.isEmpty) {
      return;
    }
    final stored = {
      for (final label in await _storage.getAllLabels()) label.id,
    };
    if (!stored.containsAll(named)) {
      throw BatchAbort(
        '"${InForce.on(definition, AppDateUtils.today).title}" names a label '
        'that does not exist.',
      );
    }
  }

  Future<bool> createDefinition(DefinitionBase draft) async =>
      await apply(ChangeSet(actions: [planCreate(draft)])) == null;

  /// A one-off whose date changed keeps its record: the same logical
  /// occurrence moves, carrying its facts and visibility.
  Future<void> _moveOneOffRecord(
    DefinitionBase before,
    DefinitionBase after,
  ) async {
    final oldDate = before.oneOff?.date;
    final newDate = after.oneOff?.date;
    if (oldDate == null || newDate == null || oldDate == newDate) {
      return;
    }
    final record = await _storage.getRecord(before.id, oldDate);
    if (record == null) {
      return;
    }
    await _storage.deleteRecordByKey(record.compositeKey);
    await _storage.saveRecord(record.rekeyed(newDate));
  }

  // ── The Trash ───────────────────────────────────────────────────────

  /// Moves the whole task or event [id], with every record it owns, into
  /// the Trash as one row; null when no such item exists. The row is what
  /// the snackbar's Undo and the Trash page restore from.
  Future<TrashItem?> moveToTrash(String id) async {
    final definition = await _definition(id);
    if (definition == null) {
      return null;
    }
    return _moveToTrash(definition);
  }

  Future<TrashItem?> _moveToTrash(DefinitionBase definition) async {
    final pair = await _pairOf(definition);
    final item = TrashItem.of(
      [
        for (final d in pair)
          TrashBundle(d, await _storage.getRecordsForDefinition(d.id)),
      ],
      title: InForce.on(definition, AppDateUtils.today).title,
      deletedAt: AppDateUtils.now(),
    );
    final ok = await _mutate(
      () => _storage.transaction(() async {
        await _storage.saveTrashItem(item);
        for (final d in pair) {
          await _storage.deleteDefinition(d);
        }
      }),
      DataChangeEvent(
        type: _typeOf(definition),
        definitionIds: {for (final d in pair) d.id},
      ),
    );
    return ok ? item : null;
  }

  /// [definition] and, when it is a one-off made from a series or a series a
  /// one-off was made from, the other half: the two are one thing to the Trash.
  /// [definition] comes first.
  Future<List<DefinitionBase>> _pairOf(DefinitionBase definition) async {
    if (definition.oneOff?.convertedFromId case final id?) {
      // Never absent: a one-off's series is live with it.
      final series = await _definition(id);
      if (series == null) {
        throw StateError(
          'one-off ${definition.id} names a series "$id" that is not live',
        );
      }
      return [definition, series];
    }
    return [definition, ...await oneOffsConvertedFrom(definition.id)];
  }

  /// Every one-off that references the series [id].
  Future<List<DefinitionBase>> oneOffsConvertedFrom(String id) async => [
    for (final t in await _storage.getAllTaskDefinitions())
      if (t.oneOff?.convertedFromId == id) t,
    for (final e in await _storage.getAllEvents())
      if (e.oneOff?.convertedFromId == id) e,
  ];

  /// Newest deleted first.
  Future<List<TrashItem>> trashItems() => _storage.getTrashItems();

  /// Restores the item of Trash row [rowId] and removes the row. A live
  /// item with the same id is a conflict for the caller to resolve with
  /// [restoreReplacing], [restoreAsCopy] or [planMergeFromTrash].
  Future<TrashRestore> restoreFromTrash(String rowId) async {
    final item = await _storage.getTrashItem(rowId);
    if (item == null) {
      return const TrashRestoreFailed('It is no longer in the Trash.');
    }
    final List<TrashBundle> bundles;
    switch (_bundlesOf(item)) {
      case _TrashUnreadable(:final reason):
        return TrashRestoreFailed(reason);
      case _TrashBundles(bundles: final read):
        bundles = read;
    }
    for (final b in bundles) {
      final live = await _definition(b.definition.id);
      if (live != null) {
        return TrashConflict(live: live, item: item);
      }
    }
    return _restored(await _restore(item, bundles));
  }

  /// Restores the row's item in place of the live item with its id: the
  /// live item goes into the Trash, the copy comes out. The live item is
  /// the pair of each live match, whichever half the row holds: a one-off
  /// made from the series goes with it, as the
  /// delete path takes it.
  Future<TrashRestoreOutcome> restoreReplacing(String rowId) async {
    final item = await _storage.getTrashItem(rowId);
    if (item == null) {
      return const TrashRestoreFailed('It is no longer in the Trash.');
    }
    final List<TrashBundle> bundles;
    switch (_bundlesOf(item)) {
      case _TrashUnreadable(:final reason):
        return TrashRestoreFailed(reason);
      case _TrashBundles(bundles: final read):
        bundles = read;
    }
    final live = <String, DefinitionBase>{};
    for (final b in bundles) {
      final match = await _definition(b.definition.id);
      if (match == null) {
        continue;
      }
      for (final d in await _pairOf(match)) {
        live.putIfAbsent(d.id, () => d);
      }
    }
    if (live.isEmpty) {
      return const TrashRestoreFailed('No live item has its identity.');
    }
    final displaced = TrashItem.of(
      [
        for (final d in live.values)
          TrashBundle(d, await _storage.getRecordsForDefinition(d.id)),
      ],
      title: InForce.on(live.values.first, AppDateUtils.today).title,
      deletedAt: AppDateUtils.now(),
    );
    return _restored(
      await _restore(
        item,
        bundles,
        before: () async {
          await _storage.saveTrashItem(displaced);
          for (final d in live.values) {
            await _storage.deleteDefinition(d);
          }
        },
        displaced: live.keys,
      ),
    );
  }

  /// Restores the row's item as a distinct item with a new id, beside the
  /// live one.
  Future<TrashRestoreOutcome> restoreAsCopy(String rowId) async {
    final item = await _storage.getTrashItem(rowId);
    if (item == null) {
      return const TrashRestoreFailed('It is no longer in the Trash.');
    }
    final List<TrashBundle> bundles;
    switch (_bundlesOf(item)) {
      case _TrashUnreadable(:final reason):
        return TrashRestoreFailed(reason);
      case _TrashBundles(bundles: final read):
        bundles = read;
    }
    return _restored(await _restore(item, _copyOf(bundles)));
  }

  /// The row's bundles, decoded once, or why they cannot be read: the
  /// repository decodes a Trash row's definitions and records here and nowhere
  /// else; `TrashItem.definitionIds` reads their ids alone.
  static _TrashRead _bundlesOf(TrashItem item) {
    try {
      return _TrashBundles(item.bundles);
    } on FormatException catch (e) {
      return _TrashUnreadable(e.message);
    }
  }

  static TrashRestoreOutcome _restored(bool ok) => ok
      ? const TrashRestored()
      : const TrashRestoreFailed('It could not be restored.');

  /// [bundles] under new ids: each definition and record with an id of its
  /// own, a one-off's reference re-pointed at its series' new id.
  static List<TrashBundle> _copyOf(List<TrashBundle> bundles) {
    final newIds = {
      for (final b in bundles) b.definition.id: const Uuid().v4(),
    };
    return [
      for (final b in bundles)
        TrashBundle(
          b.definition.withId(newIds[b.definition.id]!, seriesIds: newIds),
          [
            for (final r in b.records)
              r.withId(
                const Uuid().v4(),
                definitionId: newIds[b.definition.id]!,
              ),
          ],
        ),
    ];
  }

  /// The row's item as a backup of that one item, compared with the live
  /// item row by row the way a full backup is: the review asks per
  /// differing row. The caller removes the row once the set is applied.
  /// A row that cannot be read is the set's one problem.
  Future<ChangeSet> planMergeFromTrash(TrashItem item) async {
    final List<TrashBundle> bundles;
    switch (_bundlesOf(item)) {
      case _TrashUnreadable(:final reason):
        return ChangeSet(
          problems: [
            ImportProblem(
              actionKey: 'trash',
              describe: 'Merge "${item.title}"',
              message: reason,
            ),
          ],
          fromBackup: true,
        );
      case _TrashBundles(bundles: final read):
        bundles = read;
    }
    final isTask = item.kind == OccurrenceKind.task;
    return validateFullImport({
      'app': DocketImportExportService.appId,
      'version': DocketImportExportService.exportVersion,
      'kind': DocketImportExportService.kindBackup,
      isTask ? 'tasks' : 'events': [
        for (final b in bundles) b.definition.toJson(),
      ],
      isTask ? 'taskOccurrences' : 'eventOccurrences': [
        for (final b in bundles)
          for (final r in b.records) r.toJson(),
      ],
    });
  }

  Future<bool> removeFromTrash(String rowId) => _mutate(
    () => _storage.deleteTrashItem(rowId),
    const DataChangeEvent(type: DataChangeType.trash),
  );

  Future<bool> emptyTrash() => _mutate(
    () => _storage.clearTrash(),
    const DataChangeEvent(type: DataChangeType.trash),
  );

  /// Writes [bundles] into the live tables, clearing from them any label
  /// they name that is not stored (a Trash row a backup brought in can name
  /// one), and removes the row; [before] runs first in the same
  /// transaction, and [displaced] names the live items it removes, so the
  /// change event reaches their presentations too.
  Future<bool> _restore(
    TrashItem item,
    List<TrashBundle> bundles, {
    Future<void> Function()? before,
    Iterable<String> displaced = const [],
  }) async {
    final labels = {for (final l in await _storage.getAllLabels()) l.id};
    final restored = <TrashBundle>[];
    for (final b in bundles) {
      var definition = b.definition;
      var records = b.records;
      for (final missing in LabelLifecycle.labelsNamedBy(
        definition,
        records,
      ).difference(labels)) {
        definition = LabelLifecycle.definitionWithoutLabel(definition, missing);
        records = [
          for (final r in records)
            LabelLifecycle.recordWithoutLabel(r, missing),
        ];
      }
      restored.add(TrashBundle(definition, records));
    }
    return _mutate(
      () => _storage.transaction(() async {
        await before?.call();
        for (final b in restored) {
          await _storage.saveDefinition(b.definition);
          for (final r in b.records) {
            await _storage.saveRecord(r);
          }
        }
        await _storage.deleteTrashItem(item.id);
      }),
      DataChangeEvent(
        type: DataChangeType.bulk,
        definitionIds: {
          for (final b in restored) b.definition.id,
          item.itemId,
          ...displaced,
        },
      ),
    );
  }

  // ── Occurrence edits at both scopes ─────────────────────────────────

  /// Plans [delta] — intents relative to what the user saw — on [occurrence]
  /// alone or from its anchor forward, under [answers], as the action [reshape]
  /// re-plans when an answer changes. A one-off's own occurrence edits the
  /// definition's fields directly and raises nothing. A single-day move onto a
  /// day the series also produces asks the collision question; a forward change
  /// over a later dated change asks keep / replace. "This and future" on a
  /// definition that is not recurring is a single-day edit. A single-day
  /// change that puts the day where the series hides it throws a
  /// [FormatException] naming the end or the pause, except under a restore
  /// ([replaces]), which writes the backup's record as it is. [labelName]
  /// names a label in the questions; by default a stored label's name.
  Future<EditAction> planOccurrenceEdit(
    Occurrence occurrence,
    OccurrenceIntents delta, {
    required EditScope scope,
    String key = 'occurrence',
    CensusAnswers answers = const CensusAnswers(),
    DefinitionBase? definition,
    ValueQuestion? choice,
    bool stated = false,
    bool replaces = false,
    RestoreIntents? restore,
    LabelName? labelName,
  }) async {
    final names = labelName ?? this.labelName;
    definition ??= await _definition(occurrence.definitionId);
    if (definition == null) {
      throw StateError('no definition ${occurrence.definitionId}');
    }
    if (replaces && scope == EditScope.thisAndFuture) {
      throw ArgumentError.value(
        scope,
        'scope',
        'a replacement writes one record',
      );
    }
    EditAction action(SavePlan plan) => EditAction(
      key: key,
      choice: choice,
      identity: occurrence.identity,
      occurrence: occurrence,
      intents: delta,
      scope: scope,
      plan: plan,
      plannedAnswers: answers,
      stated: stated,
      replaces: replaces,
      restore: restore,
    );
    final anchorDate = occurrence.anchorDate;
    if (definition.oneOff?.date == anchorDate) {
      return action(
        SavePlan(
          before: definition,
          after: _oneOffEdited(definition, delta),
          census: const CensusOutcome(),
        ),
      );
    }
    final records = await _storage.getRecordsForDefinition(definition.id);
    if (scope == EditScope.thisAndFuture && definition.isRecurring) {
      if (delta.remindersPin != null) {
        throw const FormatException(
          'pins.reminders applies to this occurrence only; '
          'update.reminders changes every occurrence',
        );
      }
      final derived = DefinitionWrite.forward(
        definition: definition,
        from: anchorDate,
        today: AppDateUtils.today,
        delta: delta,
        overlapAnswers: answers.values,
        labelName: names,
      )!;
      final census = _census(
        definition,
        derived.after,
        records,
        anchorDate,
        answers,
        labelName: names,
      );
      return action(
        SavePlan(
          before: definition,
          after: _withKeptDays(derived.after, census.keptDays),
          census: census,
          overlaps: derived.questions,
        ),
      );
    }
    final existing = records
        .where((r) => r.anchorDate == anchorDate)
        .firstOrNull;
    // A restore's intents replace the record's; a hand edit's or an import's
    // compose onto them.
    final record = existing == null
        ? definition.newRecord(anchorDate, intents: delta)
        : existing.withIntents(
            replaces ? delta : composeIntents(existing.intents, delta),
          );
    final moved = OccurrenceProjector.occurrenceAt(
      definition,
      anchor: anchorDate,
      record: record,
      zone: AppDateUtils.deviceZone,
    );
    // A change that puts the day where the series hides it (past its end,
    // inside a pause) is refused: the day would vanish from every surface. A
    // restore writes the backup's record as it is, whose own definition may
    // show the day.
    if (moved == null && !replaces) {
      switch (OccurrenceProjector.hiddenBy(definition, anchorDate, record)) {
        case SeriesHides.end:
          throw FormatException(
            'a day of this series cannot be moved past its end, '
            '${AppDateUtils.formatShortDate(ScheduleChain.endOf(definition.recurring!)!)}',
          );
        case SeriesHides.pause:
          throw const FormatException(
            'a day of this series cannot be moved into its pause',
          );
        case null:
          break;
      }
    }
    // The day it lands on in the definition's own days: the anchor a
    // record there would be keyed by.
    final shown = moved?.resolved.startDay;
    final own = shown == null || shown == anchorDate
        ? null
        : OccurrenceProjector.occurrenceAt(
            definition,
            anchor: shown,
            record: records.where((r) => r.anchorDate == shown).firstOrNull,
            zone: AppDateUtils.deviceZone,
          );
    // An import states the move's outcome: both kept, no collision question.
    final census = own == null || moved == null || stated
        ? CensusOutcome(recordsToWrite: [record])
        : EditCensus.collision(
            definition: definition,
            record: record,
            moved: moved,
            own: own,
            records: records,
            answers: answers,
            subject: InForce.on(definition, AppDateUtils.today).title,
            labelName: names,
          );
    return action(
      SavePlan(before: definition, after: definition, census: census),
    );
  }

  /// A one-off's own occurrence edited: the delta resolved onto the
  /// definition becomes the definition; a date change moves the record
  /// at commit.
  DefinitionBase _oneOffEdited(
    DefinitionBase definition,
    OccurrenceIntents delta,
  ) {
    final o = definition.oneOff!;
    final resolved = resolveIntents(
      ResolvedState(
        startDay: o.date,
        timing: definition.timing,
        fields: definition.fields,
        reminders: definition.occurrenceReminders,
      ),
      delta,
    );
    var edited = definition
        .withFields(resolved.fields)
        .withTiming(resolved.timing)
        .withSchedule(o.withDate(resolved.startDay));
    // A one-off's reminders are its one occurrence's: the page edits the
    // whole list, absolute ones included, and it is written back whole.
    if (delta.remindersPin case final reminders?) {
      edited = edited.withReminders(reminders);
    }
    return edited;
  }

  // ── Visibility operations ───────────────────────────────────────────

  /// Cancel: valid only on a pending occurrence
  /// ([Occurrence.isCancellable]), judged on the stored state. False when
  /// refused or not written.
  Future<bool> cancelOccurrence(OccurrenceIdentity identity) =>
      _setCancelled(identity, true);

  /// Reinstate: the strict inverse of Cancel. A cancellation-only orphan
  /// loses its last existence source and disappears.
  Future<bool> reinstateOccurrence(OccurrenceIdentity identity) =>
      _setCancelled(identity, false);

  Future<bool> _setCancelled(
    OccurrenceIdentity identity,
    bool cancelled,
  ) async {
    final current = await getOccurrence(identity);
    if (current == null || (cancelled && !current.isCancellable)) {
      return false;
    }
    final definition = current.definition;
    final anchorDate = identity.anchorDate;
    final existing = await _storage.getRecord(definition.id, anchorDate);
    final record = existing == null
        ? definition.newRecord(anchorDate, isCancelled: cancelled)
        : existing.withCancelled(cancelled);
    return _mutate(
      () => _storeRecord(record),
      DataChangeEvent(
        type: _occurrenceTypeOf(definition),
        definitionIds: {definition.id},
      ),
    );
  }

  /// Reset: pure definition resolution again — cancellation, every local
  /// intent, and every day-fact cleared.
  Future<bool> resetOccurrence(Occurrence occurrence) async {
    final definition = await _definition(occurrence.definitionId);
    if (definition == null) {
      return false;
    }
    return _mutate(
      () => _storage.deleteRecordByKey(occurrence.identity.key),
      DataChangeEvent(
        type: _occurrenceTypeOf(definition),
        definitionIds: {definition.id},
      ),
    );
  }

  /// Ending the series before the occurrence at [identity], judged on the
  /// stored occurrence's own day: a one-off's
  /// deletes the definition; past the series' end, unavailable; where the
  /// end derivation succeeds, the end planned through the comparison
  /// census; otherwise unavailable when the schedule places a day before
  /// it, pauses aside, and deleting the definition when it places none.
  /// The occurrence page's bottom link and its action both come from here.
  Future<EndingBefore> endingBefore(OccurrenceIdentity identity) async {
    final occurrence = await getOccurrence(identity);
    if (occurrence == null) {
      return const EndingUnavailable();
    }
    final definition = occurrence.definition;
    final series = definition.recurring;
    if (series == null) {
      return const EndingDeletesDefinition();
    }
    final day = occurrence.resolved.startDay;
    if (ScheduleChain.endOf(series) case final end? when day.isAfter(end)) {
      return const EndingUnavailable();
    }
    try {
      return EndingPlanned(
        await _planSeriesEnd(definition, day, const CensusAnswers()),
      );
    } on FormatException {
      return OccurrenceProjector.placesDayBefore(definition, day)
          ? const EndingUnavailable()
          : const EndingDeletesDefinition();
    }
  }

  Future<SeriesEnd> _planSeriesEnd(
    DefinitionBase definition,
    DateTime endsBefore,
    CensusAnswers answers,
  ) async {
    final after = DefinitionWrite.endedBefore(definition, endsBefore);
    final records = await _storage.getRecordsForDefinition(definition.id);
    final census = _census(definition, after, records, endsBefore, answers);
    return SeriesEnd(
      subject: InForce.on(definition, AppDateUtils.today).title,
      plan: SavePlan(
        before: definition,
        after: _withKeptDays(after, census.keptDays),
        census: census,
      ),
      endsBefore: endsBefore,
      plannedAnswers: answers,
    );
  }

  // ── Conversion ─────────────────────────────────────

  /// Makes [occurrence]'s day a one-off of its own, as a planned write: the
  /// series archived as of today with both switches off, a one-off created on
  /// the day shown from the values in force there, carrying a reference to the
  /// series, and the day's facts moved to it; one transaction, no questions.
  /// Null when [occurrence] is not a series occurrence.
  Future<SeriesConvert?> convertToOneOff(Occurrence occurrence) async {
    final series = await _definition(occurrence.definitionId);
    if (series == null || series.recurring == null) {
      return null;
    }
    final archived = DefinitionWrite.derive(
      existing: series,
      edit: DefinitionEdit.archiving(
        ArchiveState(
          archivedOn: AppDateUtils.today,
          hideFromCalendar: false,
          hideFromAnalytics: false,
        ),
      ),
      today: AppDateUtils.today,
    ).after;
    final day = occurrence.resolved.startDay;
    final schedule = OneOffSchedule(date: day, convertedFromId: series.id);
    // The occurrence's own reminders (its pin, or the series' relative
    // and day-of ones) plus the series' absolute ones, which were its too.
    final reminders = [
      ...occurrence.reminders,
      ...series.reminders.whereType<AbsoluteReminder>(),
    ];
    final DefinitionBase oneOff = switch (series) {
      TaskDefinition() => TaskDefinition.create(
        fields: occurrence.fields as TaskFields,
        timing: occurrence.resolved.timing,
        schedule: schedule,
        reminders: reminders,
      ),
      EventDefinition() => EventDefinition.create(
        fields: occurrence.fields as EventFields,
        timing: occurrence.resolved.timing,
        schedule: schedule,
        reminders: reminders,
      ),
      _ => throw ArgumentError(
        'unknown definition kind: ${series.runtimeType}',
      ),
    };
    final record = await _storage.getRecord(series.id, occurrence.anchorDate);
    // The movement and pins are baked into the one-off's own day, timing
    // and fields; the facts and the cancellation travel.
    final moved = record?.movedTo(
      definitionId: oneOff.id,
      anchor: day,
      intents: OccurrenceIntents.none,
    );
    return SeriesConvert(
      subject: InForce.on(series, AppDateUtils.today).title,
      plan: SavePlan(
        before: series,
        after: archived,
        census: CensusOutcome(
          recordsToDelete: {if (record != null) record.compositeKey},
        ),
      ),
      oneOff: oneOff,
      moved: moved == null || moved.isEmpty ? null : moved,
    );
  }

  /// "Make it repeat" on [oneOff], as a planned write. A one-off made from a
  /// series revives it, a [SeriesRevive]: the series un-archived without the
  /// archived-span pause, its day a kept day when the pattern does not land
  /// there, the one-off's record on its day merged onto the series' through the
  /// comparison (the merge's questions under [answers]), the one-off's
  /// differing fields and timing as that day's pins, its other records re-keyed
  /// to the series, and the one-off removed by the kind's own commit step;
  /// [recurrence] is refused. Any other one-off becomes recurring in its own
  /// row from its day with [recurrence], which is required: a
  /// [DefinitionUpdate] through [planEdit].
  Future<DefinitionSave> makeRepeat(
    DefinitionBase oneOff, {
    RecurrenceRule? recurrence,
    CensusAnswers answers = const CensusAnswers(),
  }) async {
    final o = oneOff.oneOff;
    if (o == null) {
      throw ArgumentError.value(oneOff.id, 'oneOff', 'is not a one-off');
    }
    final seriesId = o.convertedFromId;
    if (seriesId == null) {
      if (recurrence == null) {
        throw ArgumentError.notNull('recurrence');
      }
      return planEdit(
        oneOff,
        DefinitionEdit({
          EditField.recurrence: FieldEdit(
            EditField.recurrence,
            recurrence,
            sourceKey: 'make-repeat',
          ),
        }),
        key: 'make-repeat',
        answers: answers,
      );
    }
    if (recurrence != null) {
      throw ArgumentError.value(
        recurrence,
        'recurrence',
        'a one-off made from a series repeats as that series',
      );
    }
    final series = await _definition(seriesId);
    if (series == null || series.recurring == null) {
      // Never absent: a one-off's series is live with it.
      throw StateError(
        'one-off ${oneOff.id} names a series "$seriesId" that is not live',
      );
    }
    var revived = DefinitionWrite.derive(
      existing: series,
      edit: DefinitionEdit.archiving(null),
      today: AppDateUtils.today,
      pauseArchivedSpan: false,
    ).after;
    final day = o.date;
    if (!ScheduleChain.generatesAnchor(revived.recurring!, day)) {
      revived = _withKeptDays(revived, [day]);
    }
    // What the one-off says about its day beyond what the series says.
    final inForce = ScheduleChain.seriesStateOn(revived, day);
    final pins = <PinField, Object?>{};
    for (final field in PinField.values) {
      if (field == PinField.reminders ||
          !OccurrenceFields.kindHolds(
            field,
            isTask: oneOff is TaskDefinition,
          )) {
        continue;
      }
      final mine = ScheduleChain.baseFieldValue(oneOff.fields, field);
      final theirs = ScheduleChain.baseFieldValue(inForce.fields, field);
      if (mine == null && theirs == null) {
        continue;
      }
      if (!OccurrenceIntents.pinValueEqual(field, mine, theirs)) {
        pins[field] = mine;
      }
    }
    // Its relative and day-of reminders where they differ from the
    // series'; an absolute reminder of the one-off's is dropped with it.
    if (!Reminder.sameList(oneOff.occurrenceReminders, inForce.reminders)) {
      pins[PinField.reminders] = oneOff.occurrenceReminders;
    }
    final intents = OccurrenceIntents(
      timingPin: oneOff.timing == inForce.timing ? null : oneOff.timing,
      pins: pins,
    );
    final records = await _storage.getRecordsForDefinition(oneOff.id);
    final onDay = records.where((r) => r.anchorDate == day).firstOrNull;
    final moving =
        onDay?.movedTo(
          definitionId: series.id,
          anchor: day,
          intents: composeIntents(onDay.intents, intents),
        ) ??
        (intents.isEmpty ? null : revived.newRecord(day, intents: intents));
    final subject = InForce.on(series, AppDateUtils.today).title;
    // The series' own record on the day, when it holds one: the two merge
    // through the comparison, which asks what differs.
    final target = await _storage.getRecord(series.id, day);
    final questions = <Question>[];
    var merged = moving;
    if (moving != null && target != null) {
      final m = EditCensus.merge(
        target: target,
        moving: moving,
        scope: 'revive:${oneOff.id}',
        subject: subject,
        answers: answers.values,
        labelName: labelName,
      );
      questions.addAll(m.questions);
      merged = m.record;
    }
    return SeriesRevive(
      subject: subject,
      plan: SavePlan(
        before: series,
        after: revived,
        census: CensusOutcome(
          questions: questions,
          recordsToWrite: [
            for (final r in records)
              if (r.anchorDate != day)
                r.movedTo(
                  definitionId: series.id,
                  anchor: r.anchorDate,
                  intents: r.intents,
                ),
            ?merged,
          ],
          recordsToDelete: {for (final r in records) r.compositeKey},
        ),
      ),
      oneOff: oneOff,
      plannedAnswers: answers,
    );
  }

  // ── Task facts ──────────────────────────────────────────────────────

  /// Applies [update] to the occurrence's facts. [update] receives the facts as
  /// they stand with the definition and the stored record (if any), so a write
  /// that needs the occurrence can project it; the path itself knows nothing of
  /// any one kind of write. A cancelled occurrence takes no fact: reinstating
  /// it is the way.
  Future<bool> _updateTaskFacts(
    OccurrenceIdentity identity,
    TaskFacts Function(
      TaskFacts facts,
      TaskDefinition definition,
      TaskOccurrenceRecord? record,
    )
    update,
  ) async {
    final definition = await _definition(identity.definitionId);
    if (definition is! TaskDefinition) {
      return false;
    }
    final anchorDate = identity.anchorDate;
    final existing = await _storage.getRecord(definition.id, anchorDate);
    if (existing is! TaskOccurrenceRecord?) {
      return false;
    }
    if (existing != null && existing.isCancelled) {
      return false;
    }
    final record = existing == null
        ? definition.newRecord(
            anchorDate,
            facts: update(TaskFacts.none, definition, null),
          )
        : existing.copyWith(
            facts: update(existing.facts, definition, existing),
          );
    return _mutate(
      () => _storeRecord(record),
      DataChangeEvent(
        type: DataChangeType.taskOccurrence,
        definitionIds: {definition.id},
      ),
    );
  }

  /// The stamp a completion made now carries: the instant for a timed
  /// occurrence, the calendar day the phone shows for a date-only one.
  /// Projects the occurrence to learn which.
  static DateTime _completionStamp(
    TaskDefinition definition,
    DateTime anchorDate,
    TaskOccurrenceRecord? record,
  ) {
    final timing = OccurrenceProjector.placedTiming(
      definition,
      anchor: anchorDate,
      record: record,
      zone: AppDateUtils.deviceZone,
    );
    return timing is TimedTiming
        ? AppDateUtils.now().toUtc()
        : AppDateUtils.today;
  }

  /// [completedOn] is the day (or instant, for a timed task) a document
  /// states; absent, the completion is stamped now.
  Future<bool> completeTask(
    OccurrenceIdentity identity, {
    String? note,
    bool clearNote = false,
    List<OccurrenceChecklistItemState>? checklistState,
    DateTime? completedOn,
  }) => _updateTaskFacts(
    identity,
    (f, d, r) => f.copyWith(
      status: TaskStatus.completed,
      clearNote: clearNote,
      completedOn: completedOn ?? _completionStamp(d, identity.anchorDate, r),
      note: note ?? f.note,
      checklistState: checklistState ?? f.checklistState,
    ),
  );

  /// The ticks and the occurrence's own items as a document states them;
  /// a null list leaves that part as it is.
  Future<bool> setChecklist(
    OccurrenceIdentity identity, {
    List<OccurrenceChecklistItemState>? state,
    List<OccurrenceChecklistCustomItem>? customItems,
  }) => _updateTaskFacts(
    identity,
    (f, _, _) => f.copyWith(
      checklistState: state,
      occurrenceChecklistItems: customItems,
    ),
  );

  Future<bool> skipTask(
    OccurrenceIdentity identity, {
    String? note,
    bool clearNote = false,
  }) => _updateTaskFacts(
    identity,
    (f, _, _) => f.copyWith(
      status: TaskStatus.skipped,
      clearCompletedOn: true,
      clearNote: clearNote,
      note: note ?? f.note,
    ),
  );

  Future<bool> uncompleteTask(OccurrenceIdentity identity) => _updateTaskFacts(
    identity,
    (f, _, _) => f.copyWith(status: TaskStatus.pending, clearCompletedOn: true),
  );

  Future<bool> switchTaskStatus(OccurrenceIdentity identity) =>
      _updateTaskFacts(
        identity,
        (f, d, r) => f.isCompleted
            ? f.copyWith(status: TaskStatus.skipped, clearCompletedOn: true)
            : f.copyWith(
                status: TaskStatus.completed,
                completedOn: _completionStamp(d, identity.anchorDate, r),
              ),
      );

  Future<bool> updateTaskNote(OccurrenceIdentity identity, String? note) =>
      _updateTaskFacts(
        identity,
        (f, _, _) =>
            f.copyWith(note: note, clearNote: note == null || note.isEmpty),
      );

  Future<bool> saveChecklistState(
    OccurrenceIdentity identity,
    List<OccurrenceChecklistItemState> state,
  ) => _updateTaskFacts(
    identity,
    (f, _, _) => f.copyWith(checklistState: state),
  );

  Future<bool> addOccurrenceChecklistItem(
    OccurrenceIdentity identity,
    OccurrenceChecklistCustomItem item,
  ) => _updateTaskFacts(
    identity,
    (f, _, _) => f.copyWith(
      occurrenceChecklistItems: [...f.occurrenceChecklistItems, item],
    ),
  );

  Future<bool> updateOccurrenceChecklistItemText(
    OccurrenceIdentity identity,
    String itemId,
    String text,
  ) => _updateTaskFacts(
    identity,
    (f, _, _) => f.copyWith(
      occurrenceChecklistItems: [
        for (final i in f.occurrenceChecklistItems)
          i.id == itemId ? i.copyWith(text: text) : i,
      ],
    ),
  );

  Future<bool> setOccurrenceChecklistItemStatus(
    OccurrenceIdentity identity,
    String itemId,
    OccurrenceChecklistStatus status,
  ) => _updateTaskFacts(
    identity,
    (f, _, _) => f.copyWith(
      occurrenceChecklistItems: [
        for (final i in f.occurrenceChecklistItems)
          i.id == itemId ? i.copyWith(status: status) : i,
      ],
    ),
  );

  Future<bool> deleteOccurrenceChecklistItem(
    OccurrenceIdentity identity,
    String itemId,
  ) => _updateTaskFacts(
    identity,
    (f, _, _) => f.copyWith(
      occurrenceChecklistItems: f.occurrenceChecklistItems
          .where((i) => i.id != itemId)
          .toList(),
    ),
  );

  // ── Notes ───────────────────────────────────────────────────────────

  Future<bool> addDayNote(DateTime date, String content) {
    final d = AppDateUtils.normalizeDate(date);
    return _mutate(
      () => _storage.saveDayNote(DayNote.create(date: date, content: content)),
      DataChangeEvent(type: DataChangeType.note, affectedDates: {d}),
    );
  }

  Future<bool> deleteDayNote(String id) => _mutate(
    () => _storage.deleteDayNote(id),
    const DataChangeEvent(type: DataChangeType.note),
  );

  // ── Change sets ─────────────────────────────────────────────────────

  Future<String> exportAsJson() => _importExport.exportAsJson();
  Future<String> exportDateRangeAsJson(DateTime start, DateTime end) =>
      _importExport.exportDateRangeAsJson(start, end);
  Future<ChangeSet> validateRangeImport(Map<String, dynamic> data) =>
      _validator.validateRange(data);
  Future<ChangeSet> validateFullImport(Map<String, dynamic> data) =>
      RestoreValidator(storage: _storage, repository: this).validateFull(data);

  /// Whether two derived definitions differ in anything but the write
  /// stamp.
  static bool _differs(DefinitionBase a, DefinitionBase b) {
    Map<String, dynamic> rest(DefinitionBase d) =>
        d.toJson()..remove('updatedAt');
    return jsonEncode(rest(a)) != jsonEncode(rest(b));
  }

  /// A planned save of [edit] on [existing]: the definition after the edit
  /// under [scopes], [countResolution] and [answers] (the edit's stated
  /// answers by default; the review's once answered), its count choice, and
  /// its plan. Every [DefinitionUpdate] is made here; the plan is built once
  /// against the answers it is applied with. [key] files the save's problems;
  /// [disagreements] are same-field disagreements between merged updates.
  /// [labelName] names a label in the questions and the review's rows; by
  /// default a stored label's name.
  /// Throws [FormatException] when the edit cannot make a definition.
  Future<DefinitionUpdate> planEdit(
    DefinitionBase existing,
    DefinitionEdit edit, {
    String key = 'form',
    List<Disagreement> disagreements = const [],
    Map<PinField, MetadataScope>? scopes,
    CountResolution? countResolution,
    CensusAnswers answers = const CensusAnswers(),
    LabelName? labelName,
  }) async {
    final names = labelName ?? this.labelName;
    if (edit.has(EditField.title)) {
      final title = edit.valueOf(EditField.title) as String?;
      if (OccurrenceFields.titleProblem(title) case final problem?) {
        throw FormatException(problem);
      }
    }
    final plannedScopes = scopes ?? edit.scopes;
    final plannedCount = countResolution ?? edit.countResolution;
    final derived = DefinitionWrite.derive(
      existing: existing,
      edit: edit,
      today: AppDateUtils.today,
      scopes: plannedScopes,
      countResolution: plannedCount,
      overlapAnswers: answers.values,
      labelName: names,
    );
    final after0 = derived.after;
    if (existing.isArchived) {
      // An archived definition takes no edit but to its archive. The edit is
      // admitted only when it lands exactly where an archive-only edit stating
      // the same archive would.
      final archiveOnly = DefinitionWrite.derive(
        existing: existing,
        edit: DefinitionEdit.archiving(
          edit.valueOf(EditField.archive) as ArchiveState?,
        ),
        today: AppDateUtils.today,
        scopes: const {},
        countResolution: null,
        overlapAnswers: const {},
      ).after;
      if (_differs(after0, archiveOnly)) {
        throw FormatException(
          '"${InForce.on(existing, AppDateUtils.today).title}" is archived; un-archive it or make a copy to edit it',
        );
      }
    }
    final structural =
        existing.isRecurring ||
        after0.isRecurring ||
        existing.oneOff?.date != after0.oneOff?.date;
    final records = structural
        ? await _storage.getRecordsForDefinition(existing.id)
        : const <OccurrenceRecord>[];
    final anyAll = plannedScopes.values.any(
      (v) => v == MetadataScope.applyToAll,
    );
    // The lower bound: the earlier of the two starts when the start moves (the
    // days before the new start are settled, those from it compared as a
    // pattern change is); the earlier of the stored start and the earliest
    // recorded day when a metadata change applies to all; the earliest of all
    // of them when both happen in one edit; today otherwise.
    final oldStart = existing.recurring?.startDate;
    final newStart = after0.recurring?.startDate;
    final bounds = <DateTime>[
      if (oldStart != null && newStart != null && oldStart != newStart) ...[
        oldStart,
        newStart,
      ],
      if (anyAll && oldStart != null) ...[
        oldStart,
        ...records.map((r) => r.anchorDate),
      ],
    ];
    final boundary = bounds.isEmpty
        ? AppDateUtils.today
        : bounds.reduce((a, b) => a.isBefore(b) ? a : b);
    final census = structural
        ? _census(
            existing,
            after0,
            records,
            boundary,
            answers,
            labelName: names,
          )
        : const CensusOutcome();
    return DefinitionUpdate(
      key: key,
      subject: InForce.on(existing, AppDateUtils.today).title,
      plan: SavePlan(
        before: existing,
        after: _withKeptDays(after0, census.keptDays),
        census: census,
        overlaps: derived.questions,
      ),
      edit: edit,
      today: AppDateUtils.today,
      labelName: names,
      count: switch ((countChoiceFor(existing, edit), plannedCount)) {
        (null, _) => const NoCountQuestion(),
        (final choice?, null) => CountUnanswered(choice),
        (final choice?, final resolution?) => CountAnswered(choice, resolution),
      },
      disagreements: disagreements,
      plannedScopes: plannedScopes,
      plannedAnswers: answers,
    );
  }

  /// A planned creation of [draft], a definition with a new id.
  /// Throws [FormatException] for a blank title: the plan is where a write is
  /// accepted, so the rule is read here and not in the derivation.
  DefinitionCreate planCreate(DefinitionBase draft, {String key = 'form'}) {
    if (OccurrenceFields.titleProblem(draft.fields.title) case final problem?) {
      throw FormatException(problem);
    }
    final today = AppDateUtils.today;
    return DefinitionCreate(
      key: key,
      subject: InForce.on(draft, today).title,
      draft: draft,
      today: today,
    );
  }

  static bool _sameScopes(
    Map<PinField, MetadataScope> a,
    Map<PinField, MetadataScope> b,
  ) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  /// The actions [answers] drop from [set]: actions with a problem (it is
  /// reported), the losing side of a delete-versus-change question,
  /// the losers of contradicting pairs.
  static Set<String> _skippedBy(ChangeSet set, ChangeResolutions answers) {
    final skipped = <String>{
      for (final p in set.problems) p.actionKey,
      // A restore's row applies only when the backup's side is taken; its
      // intent rows when any of them is.
      for (final a in set.actions)
        if (switch (a) {
          EditAction(restore: final r?) when r.rows.isNotEmpty => r.rows.every(
            (c) => answers.values[c.question.key] != ValueAnswer.after,
          ),
          OccurrenceAction(:final choice?) || LabelUpdate(:final choice?) =>
            answers.values[choice.key] != ValueAnswer.after,
          RecordCreate(:final onlyIfTaken?) =>
            answers.values[onlyIfTaken] != ValueAnswer.after,
          NoteUpdate(:final choice?) =>
            answers.values[choice.key] != ValueAnswer.after &&
                answers.values[choice.key] != ValueAnswer.both,
          _ => false,
        })
          a.key,
    };
    for (final d in set.deletes) {
      if (d.otherKeys.isEmpty) {
        continue;
      }
      switch (answers.values[d.questionKey]) {
        case ValueAnswer.after:
          skipped.addAll(d.otherKeys);
        case ValueAnswer.before:
          skipped.add(d.key);
        case ValueAnswer.both:
        case null:
          break;
      }
    }
    for (final p in set.pairs) {
      skipped.addAll(p.losers(answers.values));
    }
    return skipped;
  }

  /// [set] with every planned write re-planned under [answers]: the
  /// chosen side of each disagreement, less the skipped updates'
  /// contributions, under the answered scopes, count and comparison
  /// answers. A write already planned under the same inputs is kept as
  /// is, so reshaping is idempotent and the plan the review shows is the
  /// plan applied. An occurrence edit on a definition the set also
  /// updates is planned against that update's result. The re-plans name the
  /// labels the set creates. Actions the answers drop stay in the set (the
  /// review still lists them); [apply] skips them. Throws [FormatException]
  /// when a chosen edit cannot make a definition.
  Future<ChangeSet> reshape(ChangeSet set, ChangeResolutions answers) async {
    final names = labelNamesWith(set.labelCreates.map((c) => c.label));
    final skipped = _skippedBy(set, answers);
    final census = answers.censusAnswers();
    final actions = <PlannedAction>[];
    final savesById = <String, DefinitionUpdate>{};
    for (final a in set.actions) {
      if (a is! DefinitionUpdate) {
        // A series end or revive is re-planned when its answers changed;
        // occurrence edits are re-planned below; the rest are kept.
        actions.add(switch (a) {
          SeriesEnd(:final existing, :final endsBefore)
              when !_sameAnswers(a.plan, a.plannedAnswers, census) =>
            await _planSeriesEnd(existing, endsBefore, census),
          SeriesRevive(:final oneOff)
              when !_sameAnswers(a.plan, a.plannedAnswers, census) =>
            await makeRepeat(oneOff, answers: census),
          _ => a,
        });
        continue;
      }
      final existing = a.existing;
      var chosen = a.edit.without(skipped);
      for (final d in a.disagreements) {
        switch (answers.values[d.key]) {
          case ValueAnswer.after:
            chosen = chosen.choosing(d.field, from: d.other, change: d.change);
          case ValueAnswer.both when d.both != null:
            chosen = chosen.choosing(d.field, from: d.other, change: d.both);
          case ValueAnswer.both:
          case ValueAnswer.before:
          case null:
            break;
        }
      }
      final scopes = {
        ...chosen.scopes,
        ...?answers.metadataScopes[existing.id],
      };
      final count =
          answers.countResolutions[existing.id] ?? chosen.countResolution;
      final plannedCount = switch (a.count) {
        CountAnswered(:final resolution) => resolution,
        NoCountQuestion() || CountUnanswered() => null,
      };
      final same =
          identical(chosen, a.edit) &&
          _sameScopes(scopes, a.plannedScopes) &&
          count == plannedCount &&
          _sameAnswers(a.plan, a.plannedAnswers, census);
      final save = same
          ? a
          : await planEdit(
              existing,
              chosen,
              key: a.key,
              disagreements: a.disagreements,
              scopes: scopes,
              countResolution: count,
              answers: census,
              labelName: names,
            );
      savesById[existing.id] = save;
      actions.add(save);
    }
    for (var i = 0; i < actions.length; i++) {
      final a = actions[i];
      if (a is! EditAction) {
        continue;
      }
      final save = savesById[a.identity.definitionId];
      final base = save?.plan.after ?? a.plan.before;
      final same =
          identical(base, a.plan.before) &&
          _sameAnswers(a.plan, a.plannedAnswers, census);
      if (same) {
        continue;
      }
      actions[i] = await planOccurrenceEdit(
        a.occurrence,
        a.intentsUnder(answers.values),
        scope: a.scope,
        key: a.key,
        answers: census,
        definition: base,
        choice: a.choice,
        stated: a.stated,
        replaces: a.replaces,
        restore: a.restore,
        labelName: names,
      );
    }
    return ChangeSet(
      actions: actions,
      pairs: set.pairs,
      problems: set.problems,
      documentProblems: set.documentProblems,
      notes: set.notes,
      fromBackup: set.fromBackup,
    );
  }

  /// Whether [plan], built under [planned], would be built under the same
  /// comparison answers for its own questions as [answers] give now.
  static bool _sameAnswers(
    SavePlan plan,
    CensusAnswers planned,
    CensusAnswers answers,
  ) {
    final keys = {
      for (final q in plan.questions) q.key,
      ...planned.values.keys,
      ...planned.existence.keys,
      ...planned.collisions.keys,
    };
    return planned.sameFor(answers, keys);
  }

  /// Applies an approved change set as one transaction. Every question the
  /// review asked must be answered; the set is reshaped under the answers
  /// (a no-op for a set the review already reshaped), then applied in
  /// order — new labels, definition saves, the backup's own records,
  /// deletes, occurrence actions, notes, label updates, the backup's Trash
  /// rows. Any action that cannot be applied aborts the whole set.
  /// Returns null on success, else the reason.
  Future<String?> apply(ChangeSet set, {ChangeResolutions? resolutions}) async {
    if (set.documentProblems.isNotEmpty) {
      return set.documentProblems.first;
    }
    final answers = resolutions ?? ChangeResolutions.none;
    final ChangeSet shaped;
    try {
      shaped = await reshape(set, answers);
    } on FormatException catch (e) {
      return e.message;
    }
    final skipped = _skippedBy(shaped, answers);
    final unanswered = _unanswered(shaped, answers, skipped);
    if (unanswered != null) {
      return unanswered;
    }
    final saves = <DefinitionSave>[];
    for (final a in shaped.definitionSaves) {
      if (skipped.contains(a.key)) {
        continue;
      }
      if (a is DefinitionUpdate) {
        if (a.edit.without(skipped).isEmpty) {
          continue;
        }
        if (a.count is CountUnanswered) {
          return 'Unanswered: how the count applies to "${a.subject}".';
        }
      }
      saves.add(a);
    }
    set = shaped;

    return _runBatch(() async {
      for (final l in set.labelCreates) {
        if (!skipped.contains(l.key)) {
          await _storage.saveLabel(l.label);
        }
      }
      for (final a in saves) {
        _require(await switch (a) {
          DefinitionCreate(:final draft) => _commitCreate(draft),
          SeriesRevive(:final plan, :final oneOff) => commitSave(
            plan,
            also: () => _storage.deleteDefinition(oneOff),
            alsoIds: {oneOff.id},
          ),
          SeriesConvert(:final plan, :final oneOff, :final moved) => commitSave(
            plan,
            also: () async {
              await _requireStoredLabels(
                oneOff,
                LabelLifecycle.labelsNamedBy(oneOff, [?moved]),
              );
              await _storage.saveDefinition(oneOff);
              if (moved != null) {
                await _storage.saveRecord(moved);
              }
            },
            alsoIds: {oneOff.id},
          ),
          PlannedWrite(:final plan) => commitSave(plan),
        }, a.describe);
      }
      for (final r in set.recordCreates) {
        if (!skipped.contains(r.key)) {
          await _storage.saveRecord(r.record);
        }
      }
      for (final d in set.deletes) {
        if (skipped.contains(d.key)) {
          continue;
        }
        _require(await _moveToTrash(d.definition) != null, d.describe);
      }
      for (final a in set.occurrenceActions) {
        if (skipped.contains(a.key)) {
          continue;
        }
        // Re-resolved against the state the earlier actions produced.
        final fresh = await getOccurrence(a.identity);
        if (fresh == null) {
          throw BatchAbort('${a.describe}: the occurrence no longer exists.');
        }
        final ok = await switch (a) {
          FactAction(:final fact) => fact.write(this, a.identity),
          StateAction(:final kind) => switch (kind) {
            StateKind.cancel => cancelOccurrence(a.identity),
            StateKind.reinstate => reinstateOccurrence(a.identity),
            StateKind.reset => resetOccurrence(fresh),
          },
          // Re-planned against the state the earlier actions left: a fact
          // written just before is the base the moved record carries.
          EditAction() => commitSave(
            (await planOccurrenceEdit(
              fresh,
              a.intentsUnder(answers.values),
              scope: a.scope,
              key: a.key,
              answers: a.plannedAnswers,
              choice: a.choice,
              stated: a.stated,
              replaces: a.replaces,
            )).plan,
          ),
        };
        _require(ok, a.describe);
      }
      for (final n in set.noteCreates) {
        if (!skipped.contains(n.key)) {
          await _storage.saveDayNote(n.note);
        }
      }
      for (final n in set.noteUpdates) {
        if (skipped.contains(n.key)) {
          continue;
        }
        // "Both" keeps the device's note and adds the backup's beside it.
        final both =
            n.choice != null &&
            answers.values[n.choice!.key] == ValueAnswer.both;
        await _storage.saveDayNote(
          both
              ? DayNote.create(date: n.note.date, content: n.note.content)
              : n.note,
        );
      }
      for (final n in set.noteDeletes) {
        if (!skipped.contains(n.key)) {
          await _storage.deleteDayNote(n.note.id);
        }
      }
      for (final l in set.labelUpdates) {
        if (skipped.contains(l.key)) {
          continue;
        }
        final current = await _storage.getLabel(l.labelId);
        _require(current != null, l.describe);
        await _storage.saveLabel(
          current!.copyWith(name: l.name, colorValue: l.colorValue),
        );
      }
      for (final t in set.trashCreates) {
        if (!skipped.contains(t.key)) {
          await _storage.saveTrashItem(t.item);
        }
      }
      if (set.fromBackup) {
        await _notify(const DataChangeEvent(type: DataChangeType.bulk));
      }
    });
  }

  /// The first question in [set] without an answer, as a reason; null when
  /// every question that still applies is answered.
  static String? _unanswered(
    ChangeSet set,
    ChangeResolutions answers,
    Set<String> skipped,
  ) {
    for (final a in set.actions) {
      if (skipped.contains(a.key)) {
        continue;
      }
      for (final q in a.questions) {
        final answered = switch (q) {
          ValueQuestion() => answers.values.containsKey(q.key),
          ExistenceQuestion() => answers.existence.containsKey(q.key),
          CollisionQuestion() => answers.collisions.containsKey(q.key),
        };
        if (!answered) {
          return 'Unanswered: ${q.subject} — ${switch (q) {
            ValueQuestion(:final field) => field.describe,
            ExistenceQuestion() => 'keep, move or erase the occurrence',
            CollisionQuestion() => 'two occurrences on one day',
          }}.';
        }
      }
    }
    for (final d in set.deletes) {
      if (d.otherKeys.isNotEmpty &&
          !answers.values.containsKey(d.questionKey)) {
        return 'Unanswered: delete "${d.subject}" or keep it?';
      }
    }
    for (final p in set.pairs) {
      for (final q in p.questions) {
        if (!answers.values.containsKey(q.key)) {
          return 'Unanswered: which change to "${q.subject}"?';
        }
      }
    }
    return null;
  }

  static void _require(bool ok, String describe) {
    if (!ok) {
      throw BatchAbort('$describe could not be applied.');
    }
  }

  Future<bool> clearAllData() async {
    final success = await _importExport.clearAllData();
    if (success) {
      await _notify(const DataChangeEvent(type: DataChangeType.bulk));
    }
    return success;
  }

  // ── Analytics widgets ───────────────────────────────────────────────

  Future<List<AnalyticsWidgetSpec>> getAnalyticsWidgets() async =>
      (await _storage.getAllAnalyticsWidgets())
          .map(analyticsWidgetFromRow)
          .toList();

  Future<void> saveAnalyticsWidget(AnalyticsWidgetSpec spec) =>
      _storage.saveAnalyticsWidget(analyticsWidgetToCompanion(spec));

  /// Saves the widget and renumbers the list by [order], one transaction.
  Future<void> saveAnalyticsWidgetAt(
    AnalyticsWidgetSpec spec,
    List<String> order,
  ) => _storage.saveAnalyticsWidgetAt(
    analyticsWidgetToCompanion(spec),
    _sortOrders(order),
  );

  /// Deletes the widget and renumbers the rest in [remainingOrder], one
  /// transaction.
  Future<void> deleteAnalyticsWidget(String id, List<String> remainingOrder) =>
      _storage.deleteAnalyticsWidget(id, _sortOrders(remainingOrder));

  Future<void> reorderAnalyticsWidgets(List<String> orderedIds) =>
      _storage.updateAnalyticsWidgetSortOrders(_sortOrders(orderedIds));

  static Map<String, int> _sortOrders(List<String> orderedIds) => {
    for (var i = 0; i < orderedIds.length; i++) orderedIds[i]: i,
  };

  Future<void> dispose() async {
    _disposed = true;
    _uiReloadTimer?.cancel();
    _syncDebounceTimer?.cancel();
    _queuedEvent = null;
    _batchEvent = null;
    await _dataChangedController.close();
    await _storage.closeDatabase();
  }
}
