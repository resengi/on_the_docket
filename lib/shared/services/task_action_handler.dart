import 'package:flutter/widgets.dart';

import '../../data/models/occurrence.dart';
import '../../data/models/occurrence_checklist_custom_item.dart';
import '../../data/models/occurrence_checklist_state.dart';
import '../../data/models/occurrence_records.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/repositories/docket_repository.dart';
import '../utils/date_utils.dart';
import '../utils/zone_clock.dart';

/// The task-occurrence actions a surface can take, with optimistic local
/// state so the UI responds immediately and reverts on failure. Works
/// through the identity.
class TaskActionHandler {
  TaskActionHandler({
    required this.occurrence,
    required this.repository,
    required this.onChanged,
    required this.onRefused,
  }) {
    _checklistState = _initChecklistState();
    _customItems = List.of(occurrence.facts.occurrenceChecklistItems);
  }

  final TaskOccurrence occurrence;
  final DocketRepository repository;
  final void Function() onChanged;

  /// Called instead of any change while the task is archived or the
  /// occurrence cancelled (neither takes a fact); the surface shows the
  /// message.
  final void Function() onRefused;

  /// Whether the occurrence takes no fact: its task archived, or it cancelled.
  bool get isLocked =>
      occurrence.definition.isArchived || occurrence.isCancelled;

  bool _refused() {
    if (!isLocked) {
      return false;
    }
    onRefused();
    return true;
  }

  OccurrenceIdentity get _identity => occurrence.identity;

  TaskStatus? _optimisticStatus;
  String? _optimisticNote;
  bool _optimisticNoteSet = false;

  late List<OccurrenceChecklistItemState> _checklistState;
  late List<OccurrenceChecklistCustomItem> _customItems;

  List<ResolvedChecklistItem> get resolvedChecklist => resolveChecklist(
    occurrence.fields.checklist,
    _checklistState,
    _customItems.isEmpty ? null : _customItems,
  );

  bool get hasResolvedChecklistItems =>
      resolvedChecklist.any((item) => item.isVisible);

  bool get hasTemplateChecklist => occurrence.fields.checklist.isNotEmpty;

  TaskStatus get status => _optimisticStatus ?? occurrence.status;

  bool get isCompleted => status == TaskStatus.completed;
  bool get isSkipped => status == TaskStatus.skipped;
  bool get isPending => status == TaskStatus.pending;
  bool get isActioned => isCompleted || isSkipped;

  /// Cancellable as [TaskOccurrence.isCancellable] judges it, with the
  /// optimistic status: the surfaces offer the task's actions on it.
  bool get isCancellable =>
      TaskOccurrence.cancellable(status, isLive: occurrence.isLive);

  /// Overdue as [TaskOccurrence.isOverdue] judges it at [now], with the
  /// optimistic status: pending, live, and past due.
  bool isOverdue(DateTime now) => TaskOccurrence.overdue(
    status,
    occurrence.placement,
    now,
    isLive: occurrence.isLive,
  );

  String? get note => _optimisticNoteSet ? _optimisticNote : occurrence.note;

  /// A note to show; a stored note is never blank.
  bool get hasDisplayableNote => note != null;

  void syncNoteController(TextEditingController controller) {
    controller.text = note ?? '';
  }

  void _revertOptimisticStatus() {
    _optimisticStatus = null;
    onChanged();
  }

  /// The day's stored entries; an item without one is pending.
  List<OccurrenceChecklistItemState> _initChecklistState() =>
      List.of(occurrence.facts.checklistState);

  // ── Status ──────────────────────────────────────────────────────────

  Future<void> complete() async {
    if (_refused()) {
      return;
    }
    _optimisticStatus = TaskStatus.completed;
    onChanged();
    final ok = await repository.completeTask(
      _identity,
      checklistState: hasTemplateChecklist ? _checklistState : null,
    );
    if (!ok) {
      _revertOptimisticStatus();
    } else {
      await _readCompletedOn();
    }
  }

  Future<void> skip() async {
    if (_refused()) {
      return;
    }
    _optimisticStatus = TaskStatus.skipped;
    onChanged();
    final ok = await repository.skipTask(_identity);
    if (!ok) {
      _revertOptimisticStatus();
    } else {
      await _readCompletedOn();
    }
  }

  Future<void> uncomplete() async {
    if (_refused()) {
      return;
    }
    _optimisticStatus = TaskStatus.pending;
    onChanged();
    final ok = await repository.uncompleteTask(_identity);
    if (!ok) {
      _revertOptimisticStatus();
    } else {
      await _readCompletedOn();
    }
  }

  Future<void> switchStatus() async {
    if (_refused()) {
      return;
    }
    _optimisticStatus = isCompleted ? TaskStatus.skipped : TaskStatus.completed;
    onChanged();
    final ok = await repository.switchTaskStatus(_identity);
    if (!ok) {
      _revertOptimisticStatus();
    } else {
      await _readCompletedOn();
    }
  }

  // ── Completed on ─────────────────────────────────────────────────────────

  /// The recorded completion: a local day for a date-only task, a UTC instant
  /// for a timed one; null while not completed. Read back after every status
  /// write, the stamp being the repository's.
  DateTime? get completedOn =>
      _completedOnRead ? _completedOn : occurrence.facts.completedOn;
  DateTime? _completedOn;
  bool _completedOnRead = false;

  /// Whether the completion is an instant: the occurrence is timed. The
  /// occurrence's timing decides, not the stored value's shape, so an edit
  /// writes the shape the repository would stamp.
  bool get completionIsTimed => occurrence.placement.timing is TimedTiming;

  /// The completion as a day and a clock in the device zone; the clock is
  /// zero for a day value.
  ({DateTime day, int minutes})? get completedLocal {
    final on = completedOn;
    if (on == null) {
      return null;
    }
    return TaskFacts.completionIn(on, AppDateUtils.deviceZone);
  }

  /// Moves the completion to [day]; a timed task's keeps its clock in the
  /// device zone. The day and the time are two controls.
  Future<void> setCompletedDay(DateTime day) {
    final local = completedLocal;
    if (local == null) {
      return Future.value();
    }
    return _writeCompletedOn(
      completionIsTimed
          ? ZoneClock.instantOf(null, day, local.minutes)
          : AppDateUtils.normalizeDate(day),
    );
  }

  /// Moves a timed task's completion to [minutesFromMidnight] of its day
  /// in the device zone; a date-only task's completion has no clock.
  Future<void> setCompletedTime(int minutesFromMidnight) {
    final local = completedLocal;
    if (local == null || !completionIsTimed) {
      return Future.value();
    }
    return _writeCompletedOn(
      ZoneClock.instantOf(null, local.day, minutesFromMidnight),
    );
  }

  Future<void> _writeCompletedOn(DateTime value) async {
    if (_refused()) {
      return;
    }
    if (await repository.completeTask(_identity, completedOn: value)) {
      await _readCompletedOn();
    }
  }

  Future<void> _readCompletedOn() async {
    final fresh = await repository.getOccurrence(_identity);
    _completedOn = fresh is TaskOccurrence ? fresh.facts.completedOn : null;
    _completedOnRead = true;
    onChanged();
  }

  // ── Note ────────────────────────────────────────────────────────────

  /// The note [draft] writes: trimmed, a blank draft clearing it.
  static String? noteOf(String draft) {
    final trimmed = draft.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Writes [draft] as [noteOf] reads it; whether it was written.
  Future<bool> saveNote(String draft) async {
    if (_refused()) {
      return false;
    }
    final note = noteOf(draft);
    _optimisticNote = note;
    _optimisticNoteSet = true;
    onChanged();
    final ok = await repository.updateTaskNote(_identity, note);
    if (!ok) {
      _optimisticNote = null;
      _optimisticNoteSet = false;
      onChanged();
    }
    return ok;
  }

  // ── Template checklist state (persists immediately) ─────────────────

  Future<void> _setTemplateItemStatus(
    String itemId,
    OccurrenceChecklistStatus status,
  ) async {
    if (_refused()) {
      return;
    }
    final previous = _checklistState;
    // An item without an entry (pending, or added to the template once
    // this day's entries existed) gets one.
    _checklistState = _checklistState.any((i) => i.itemId == itemId)
        ? [
            for (final item in _checklistState)
              item.itemId == itemId ? item.copyWith(status: status) : item,
          ]
        : [
            ..._checklistState,
            OccurrenceChecklistItemState(itemId: itemId, status: status),
          ];
    onChanged();
    final ok = await repository.saveChecklistState(_identity, _checklistState);
    if (!ok) {
      _checklistState = previous;
      onChanged();
    }
  }

  Future<void> completeChecklistItem(String itemId) =>
      _setTemplateItemStatus(itemId, OccurrenceChecklistStatus.completed);

  Future<void> skipChecklistItem(String itemId) =>
      _setTemplateItemStatus(itemId, OccurrenceChecklistStatus.skipped);

  Future<void> resetChecklistItem(String itemId) =>
      _setTemplateItemStatus(itemId, OccurrenceChecklistStatus.pending);

  Future<void> deleteChecklistItemForOccurrence(String itemId) =>
      _setTemplateItemStatus(
        itemId,
        OccurrenceChecklistStatus.deletedForOccurrence,
      );

  // ── Occurrence-only items ───────────────────────────────────────────

  Future<void> addChecklistItemToOccurrence(String text) async {
    if (_refused()) {
      return;
    }
    final item = OccurrenceChecklistCustomItem.create(
      text: text,
      sortOrder: _customItems.length,
    );
    final previous = _customItems;
    _customItems = [..._customItems, item];
    onChanged();
    final ok = await repository.addOccurrenceChecklistItem(_identity, item);
    if (!ok) {
      _customItems = previous;
      onChanged();
    }
  }

  Future<void> editOccurrenceChecklistItemText(
    String itemId,
    String text,
  ) async {
    if (_refused()) {
      return;
    }
    final previous = _customItems;
    _customItems = [
      for (final item in _customItems)
        item.id == itemId ? item.copyWith(text: text) : item,
    ];
    onChanged();
    final ok = await repository.updateOccurrenceChecklistItemText(
      _identity,
      itemId,
      text,
    );
    if (!ok) {
      _customItems = previous;
      onChanged();
    }
  }

  Future<void> _setCustomItemStatus(
    String itemId,
    OccurrenceChecklistStatus status,
  ) async {
    if (_refused()) {
      return;
    }
    final previous = _customItems;
    _customItems = [
      for (final item in _customItems)
        item.id == itemId ? item.copyWith(status: status) : item,
    ];
    onChanged();
    final ok = await repository.setOccurrenceChecklistItemStatus(
      _identity,
      itemId,
      status,
    );
    if (!ok) {
      _customItems = previous;
      onChanged();
    }
  }

  Future<void> completeOccurrenceChecklistCustomItem(String itemId) =>
      _setCustomItemStatus(itemId, OccurrenceChecklistStatus.completed);

  Future<void> skipOccurrenceChecklistCustomItem(String itemId) =>
      _setCustomItemStatus(itemId, OccurrenceChecklistStatus.skipped);

  Future<void> resetOccurrenceChecklistCustomItem(String itemId) =>
      _setCustomItemStatus(itemId, OccurrenceChecklistStatus.pending);

  Future<void> deleteOccurrenceChecklistCustomItem(String itemId) async {
    if (_refused()) {
      return;
    }
    final previous = _customItems;
    _customItems = _customItems.where((item) => item.id != itemId).toList();
    onChanged();
    final ok = await repository.deleteOccurrenceChecklistItem(
      _identity,
      itemId,
    );
    if (!ok) {
      _customItems = previous;
      onChanged();
    }
  }

  // ── Unified dispatch (routes by item source) ────────────────────────

  Future<void> onItemComplete(ResolvedChecklistItem item) =>
      item.isOccurrenceOnly
      ? completeOccurrenceChecklistCustomItem(item.id)
      : completeChecklistItem(item.id);

  Future<void> onItemSkip(ResolvedChecklistItem item) => item.isOccurrenceOnly
      ? skipOccurrenceChecklistCustomItem(item.id)
      : skipChecklistItem(item.id);

  Future<void> onItemReset(ResolvedChecklistItem item) => item.isOccurrenceOnly
      ? resetOccurrenceChecklistCustomItem(item.id)
      : resetChecklistItem(item.id);

  Future<void> onItemDelete(ResolvedChecklistItem item) => item.isOccurrenceOnly
      ? deleteOccurrenceChecklistCustomItem(item.id)
      : deleteChecklistItemForOccurrence(item.id);
}
