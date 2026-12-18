import 'package:uuid/uuid.dart';

import '../json_reader.dart';
import 'occurrence_checklist_state.dart';

/// A freeform checklist item added to a specific task occurrence.
///
/// Unlike template-backed [OccurrenceChecklistItemState], this model owns
/// its own text and is not derived from the task definition. It lives on
/// `TaskFacts.occurrenceChecklistItems` on the occurrence's record.
///
/// Valid statuses: [OccurrenceChecklistStatus.pending],
/// [OccurrenceChecklistStatus.completed], [OccurrenceChecklistStatus.skipped].
/// [OccurrenceChecklistStatus.deletedForOccurrence] is refused at the reader:
/// deletion means removing the item from the list entirely.
class OccurrenceChecklistCustomItem {
  const OccurrenceChecklistCustomItem({
    required this.id,
    required this.text,
    this.sortOrder = 0,
    this.status = OccurrenceChecklistStatus.pending,
  });

  factory OccurrenceChecklistCustomItem.create({
    required String text,
    int sortOrder = 0,
  }) {
    return OccurrenceChecklistCustomItem(
      id: const Uuid().v4(),
      text: text,
      sortOrder: sortOrder,
    );
  }

  factory OccurrenceChecklistCustomItem.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => OccurrenceChecklistCustomItem(
    id: JsonReader.string(json, 'id', path),
    text: JsonReader.string(json, 'text', path),
    sortOrder: JsonReader.optionalInteger(json, 'sortOrder', path) ?? 0,
    status: JsonReader.enumName(json, 'status', const [
      OccurrenceChecklistStatus.pending,
      OccurrenceChecklistStatus.completed,
      OccurrenceChecklistStatus.skipped,
    ], path),
  );

  final String id;
  final String text;
  final int sortOrder;
  final OccurrenceChecklistStatus status;

  bool get isPending => status == OccurrenceChecklistStatus.pending;
  bool get isCompleted => status == OccurrenceChecklistStatus.completed;
  bool get isSkipped => status == OccurrenceChecklistStatus.skipped;

  OccurrenceChecklistCustomItem copyWith({
    String? id,
    String? text,
    int? sortOrder,
    OccurrenceChecklistStatus? status,
  }) {
    return OccurrenceChecklistCustomItem(
      id: id ?? this.id,
      text: text ?? this.text,
      sortOrder: sortOrder ?? this.sortOrder,
      status: status ?? this.status,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'sortOrder': sortOrder,
    'status': status.name,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OccurrenceChecklistCustomItem &&
          id == other.id &&
          text == other.text &&
          sortOrder == other.sortOrder &&
          status == other.status;

  @override
  int get hashCode => Object.hash(id, text, sortOrder, status);
}
