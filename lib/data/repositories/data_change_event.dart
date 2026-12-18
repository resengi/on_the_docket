/// What kind of data changed, for debounced UI reloads and cache
/// invalidation.
enum DataChangeType {
  event,
  task,
  taskOccurrence,
  eventOccurrence,
  label,
  note,
  bulk,

  /// A Trash row removed: no live row changed, though the caches clear
  /// and the reminders resync as for any change; a pending undo is
  /// dropped and analytics maps it to no source.
  trash,
}

/// A description of a mutation: its kind and, when cheaply known, the
/// calendar days whose rendering it can change. Null dates mean "unknown,
/// invalidate everything".
class DataChangeEvent {
  const DataChangeEvent({
    required this.type,
    this.affectedDates,
    this.definitionIds,
  });

  final DataChangeType type;
  final Set<DateTime>? affectedDates;

  /// The definitions the change concerns, when cheaply known; null means
  /// "unknown, treat every definition as changed".
  final Set<String>? definitionIds;

  DataChangeEvent merge(DataChangeEvent other) {
    final mergedType =
        type == DataChangeType.bulk || other.type == DataChangeType.bulk
        ? DataChangeType.bulk
        : (type == other.type ? type : DataChangeType.bulk);
    final mergedDates = affectedDates == null || other.affectedDates == null
        ? null
        : {...affectedDates!, ...other.affectedDates!};
    final mergedIds = definitionIds == null || other.definitionIds == null
        ? null
        : {...definitionIds!, ...other.definitionIds!};
    return DataChangeEvent(
      type: mergedType,
      affectedDates: mergedDates,
      definitionIds: mergedIds,
    );
  }
}
