import '../json_reader.dart';
import 'checklist_item.dart';
import 'occurrence_checklist_custom_item.dart';

/// Per-occurrence checklist item status.
///
/// Used in [OccurrenceChecklistItemState] to track what the user did with
/// a specific checklist item on a specific occurrence date. The template
/// text and sort order are resolved from the occurrence's checklist
/// template at render time; only the status is persisted per occurrence.
enum OccurrenceChecklistStatus {
  pending,
  completed,
  skipped,
  deletedForOccurrence,
}

/// Lightweight per-occurrence state for a single checklist item.
///
/// Keyed by the template [ChecklistItem.id]. Does NOT duplicate text or
/// sortOrder — those are resolved from the occurrence's checklist template
/// at render time.
class OccurrenceChecklistItemState {
  const OccurrenceChecklistItemState({
    required this.itemId,
    this.status = OccurrenceChecklistStatus.pending,
  });

  factory OccurrenceChecklistItemState.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => OccurrenceChecklistItemState(
    itemId: JsonReader.string(json, 'itemId', path),
    status: JsonReader.enumName(
      json,
      'status',
      OccurrenceChecklistStatus.values,
      path,
    ),
  );

  final String itemId;
  final OccurrenceChecklistStatus status;

  bool get isPending => status == OccurrenceChecklistStatus.pending;
  bool get isCompleted => status == OccurrenceChecklistStatus.completed;
  bool get isSkipped => status == OccurrenceChecklistStatus.skipped;
  bool get isDeletedForOccurrence =>
      status == OccurrenceChecklistStatus.deletedForOccurrence;

  OccurrenceChecklistItemState copyWith({
    String? itemId,
    OccurrenceChecklistStatus? status,
  }) {
    return OccurrenceChecklistItemState(
      itemId: itemId ?? this.itemId,
      status: status ?? this.status,
    );
  }

  Map<String, dynamic> toJson() => {'itemId': itemId, 'status': status.name};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OccurrenceChecklistItemState &&
          itemId == other.itemId &&
          status == other.status;

  @override
  int get hashCode => Object.hash(itemId, status);
}

// ── Resolved checklist (merged template + occurrence state + custom items) ──

/// A source-agnostic resolved checklist row for display.
///
/// May originate from a definition template item (with occurrence status
/// override) or from an occurrence-only custom item. Widgets use this
/// uniformly without knowing the storage source.
class ResolvedChecklistItem {
  const ResolvedChecklistItem({
    required this.id,
    required this.text,
    required this.sortOrder,
    required this.occurrenceStatus,
    this.isOccurrenceOnly = false,
  });

  final String id;
  final String text;
  final int sortOrder;
  final OccurrenceChecklistStatus occurrenceStatus;

  /// True for freeform items added to a specific occurrence.
  /// False for items derived from the task definition template.
  final bool isOccurrenceOnly;

  bool get isPending => occurrenceStatus == OccurrenceChecklistStatus.pending;
  bool get isCompleted =>
      occurrenceStatus == OccurrenceChecklistStatus.completed;
  bool get isSkipped => occurrenceStatus == OccurrenceChecklistStatus.skipped;
  bool get isDeletedForOccurrence =>
      occurrenceStatus == OccurrenceChecklistStatus.deletedForOccurrence;
  bool get isVisible => !isDeletedForOccurrence;
}

/// Resolves the effective checklist for a task occurrence by merging:
/// 1. Template items (the occurrence's checklist template) with
///    per-occurrence state
/// 2. Occurrence-only custom items appended after template items
///
/// Output order: template items in template order, then custom items in
/// their stored order.
List<ResolvedChecklistItem> resolveChecklist(
  List<ChecklistItem> template,
  List<OccurrenceChecklistItemState>? occurrenceState,
  List<OccurrenceChecklistCustomItem>? customItems,
) {
  final stateByItemId = <String, OccurrenceChecklistItemState>{};
  if (occurrenceState != null) {
    for (final s in occurrenceState) {
      stateByItemId[s.itemId] = s;
    }
  }

  final resolved = <ResolvedChecklistItem>[];

  for (final item in template) {
    final state = stateByItemId[item.id];
    resolved.add(
      ResolvedChecklistItem(
        id: item.id,
        text: item.text,
        sortOrder: item.sortOrder,
        occurrenceStatus: state?.status ?? OccurrenceChecklistStatus.pending,
      ),
    );
  }

  if (customItems != null) {
    for (final custom in customItems) {
      resolved.add(
        ResolvedChecklistItem(
          id: custom.id,
          text: custom.text,
          sortOrder: custom.sortOrder,
          occurrenceStatus: custom.status,
          isOccurrenceOnly: true,
        ),
      );
    }
  }

  return resolved;
}
