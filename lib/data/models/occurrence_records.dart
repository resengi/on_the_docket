import 'package:uuid/uuid.dart';

import '../../shared/utils/date_utils.dart';
import '../../shared/utils/zone_clock.dart';
import '../json_reader.dart';
import 'occurrence_checklist_custom_item.dart';
import 'occurrence_checklist_state.dart';
import 'occurrence_state.dart';

/// The recorded status of a task occurrence.
enum TaskStatus { pending, completed, skipped }

/// How an occurrence came to exist. Stamped on a record when it is first
/// written and kept through any later type conversion, so analytics
/// attributes a recorded day by its origin, not by its definition's
/// current type.
enum OccurrenceOrigin { recurring, oneOff }

/// The durable day-facts of a task occurrence: what the user did.
final class TaskFacts {
  factory TaskFacts.fromJson(Map<String, dynamic> json, [String path = '']) =>
      JsonReader.guarded(
        path,
        () => TaskFacts(
          status: JsonReader.enumName(json, 'status', TaskStatus.values, path),
          completedOn: JsonReader.optionalInstant(json, 'completedOn', path),
          note: JsonReader.optionalText(json, 'note', path),
          checklistState: JsonReader.objects(
            json,
            'checklistState',
            path,
            OccurrenceChecklistItemState.fromJson,
          ),
          occurrenceChecklistItems: JsonReader.objects(
            json,
            'occurrenceChecklistItems',
            path,
            OccurrenceChecklistCustomItem.fromJson,
          ),
        ),
      );

  /// A pending checklist entry is never stored: an item absent from
  /// [checklistState] is pending, whatever writer built the facts.
  TaskFacts({
    this.status = TaskStatus.pending,
    this.completedOn,
    this.note,
    List<OccurrenceChecklistItemState>? checklistState,
    List<OccurrenceChecklistCustomItem>? occurrenceChecklistItems,
  }) : checklistState = List.unmodifiable(
         (checklistState ?? const []).where((s) => !s.isPending),
       ),
       occurrenceChecklistItems = List.unmodifiable(
         occurrenceChecklistItems ?? const [],
       ) {
    if (status == TaskStatus.completed && completedOn == null) {
      throw ArgumentError('a completed occurrence carries its completion day');
    }
    if (status != TaskStatus.completed && completedOn != null) {
      throw ArgumentError(
        'only a completed occurrence carries a completion day',
      );
    }
  }

  static final TaskFacts none = TaskFacts();

  /// Why [completedOn] is not a completion this app writes, or null when it is
  /// one of the two shapes: a calendar day as a local midnight, or an instant
  /// in UTC. Either shape is read whatever the task's timing is: each
  /// completion tells its own shape.
  static String? completionShapeProblem(DateTime completedOn) {
    if (completedOn.isUtc) {
      return null;
    }
    final midnight =
        completedOn.hour == 0 &&
        completedOn.minute == 0 &&
        completedOn.second == 0 &&
        completedOn.millisecond == 0;
    return midnight
        ? null
        : 'completedOn must be a calendar day (yyyy-mm-dd) or an instant in UTC';
  }

  /// [on], a completion, as a calendar day and a clock in [zone]: an instant
  /// on its day and clock there, a day as it is with the clock at zero.
  static ({DateTime day, int minutes}) completionIn(DateTime on, String zone) =>
      on.isUtc ? ZoneClock.localOf(on, zone) : (day: on, minutes: 0);

  final TaskStatus status;

  /// When the user marked the occurrence done: for a date-only task the
  /// calendar day (a midnight, no time, no zone — the day the phone showed at
  /// that moment, or the day the user set afterwards); for a timed task the
  /// instant (UTC). Present exactly when [status] is completed. Every reader
  /// tells the shape from the value itself. Analytics count completions on it,
  /// an instant on its day in the phone's zone when viewed; the occurrence
  /// keeps its own day.
  final DateTime? completedOn;
  final String? note;

  /// Per-occurrence state of template items, keyed by template item id.
  final List<OccurrenceChecklistItemState> checklistState;

  /// Freeform items that exist only on this occurrence.
  final List<OccurrenceChecklistCustomItem> occurrenceChecklistItems;

  bool get isCompleted => status == TaskStatus.completed;
  bool get isSkipped => status == TaskStatus.skipped;
  bool get isPending => status == TaskStatus.pending;
  bool get isHandled => isCompleted || isSkipped;

  bool get hasNote => note != null && note!.isNotEmpty;

  /// Whether any template item carries state: a pending entry is never
  /// stored, so the list holds only ticked, skipped and hidden items.
  bool get hasChecklistState => checklistState.isNotEmpty;

  /// Whether nothing here is a fact worth keeping: no handled status, no
  /// note, no ticked, skipped or hidden template item, and no
  /// occurrence-only item.
  bool get isEmpty =>
      isPending &&
      !hasNote &&
      !hasChecklistState &&
      occurrenceChecklistItems.isEmpty;

  TaskFacts copyWith({
    TaskStatus? status,
    DateTime? completedOn,
    String? note,
    List<OccurrenceChecklistItemState>? checklistState,
    List<OccurrenceChecklistCustomItem>? occurrenceChecklistItems,
    bool clearCompletedOn = false,
    bool clearNote = false,
  }) => TaskFacts(
    status: status ?? this.status,
    completedOn: clearCompletedOn ? null : (completedOn ?? this.completedOn),
    note: clearNote ? null : (note ?? this.note),
    checklistState: checklistState ?? this.checklistState,
    occurrenceChecklistItems:
        occurrenceChecklistItems ?? this.occurrenceChecklistItems,
  );

  /// [completedOn] as the documents write it: a calendar day for a date-only
  /// task, a UTC instant for a timed one, the form the shape rule reads back.
  String? get completedOnText => switch (completedOn) {
    null => null,
    final on when on.isUtc => on.toIso8601String(),
    final on => AppDateUtils.formatDay(on),
  };

  Map<String, dynamic> toJson() => {
    'status': status.name,
    'completedOn': completedOnText,
    'note': note,
    'checklistState': checklistState.map((c) => c.toJson()).toList(),
    'occurrenceChecklistItems': occurrenceChecklistItems
        .map((c) => c.toJson())
        .toList(),
  };
}

/// Which kind of definition a record or a Trash row belongs to; persisted
/// as the `kind` column of the tables that hold both kinds.
enum OccurrenceKind { task, event }

/// A stored row about one occurrence of a definition, identified by
/// `(definitionId, anchorDate)`: the facts the user recorded, the intents
/// the user expressed about this anchor alone, cancellation, and origin.
///
/// A row exists only while it carries something: facts, intents, or a
/// cancellation. Facts and cancellation make an occurrence exist even when
/// the schedule does not generate its anchor; intents alone never do.
sealed class OccurrenceRecord {
  OccurrenceRecord({
    required this.id,
    required this.definitionId,
    required DateTime anchorDate,
    required this.isCancelled,
    required this.origin,
    required this.intents,
    required this.createdAt,
  }) : anchorDate = AppDateUtils.normalizeDate(anchorDate);

  final String id;
  final String definitionId;
  final DateTime anchorDate;

  /// Cancelled: rendered struck on its resolved day, non-viable, restorable.
  final bool isCancelled;

  final OccurrenceOrigin origin;

  /// What the user expressed about this anchor alone.
  final OccurrenceIntents intents;

  final DateTime createdAt;

  /// This record under [id], owned by [definitionId] (the Trash's
  /// keep-both copy).
  OccurrenceRecord withId(String id, {required String definitionId}) =>
      copyWith(id: id, definitionId: definitionId);

  /// Whether the row carries any durable day-fact.
  bool get hasFacts;

  /// Whether the row should be deleted rather than stored.
  bool get isEmpty => !hasFacts && intents.isEmpty && !isCancelled;

  OccurrenceKind get kind;

  OccurrenceRecord withIntents(OccurrenceIntents intents) =>
      copyWith(intents: intents);

  OccurrenceRecord withCancelled(bool isCancelled) =>
      copyWith(isCancelled: isCancelled);

  /// The same record — id, origin, intents, facts — keyed at [anchor]: a
  /// one-off's occurrence moving to a new date.
  OccurrenceRecord rekeyed(DateTime anchor) => copyWith(anchorDate: anchor);

  /// The same facts and cancellation keyed under [definitionId] at [anchor],
  /// carrying [intents]: a day's facts moving between a series and the one-off
  /// made from it.
  OccurrenceRecord movedTo({
    required String definitionId,
    required DateTime anchor,
    required OccurrenceIntents intents,
  }) => copyWith(
    definitionId: definitionId,
    anchorDate: anchor,
    intents: intents,
  );

  /// This record with the named fields replaced; a kind keeps its own
  /// facts.
  OccurrenceRecord copyWith({
    String? id,
    String? definitionId,
    DateTime? anchorDate,
    bool? isCancelled,
    OccurrenceIntents? intents,
  });

  /// Whether this row alone makes an occurrence exist.
  bool get isExistenceWorthy => hasFacts || isCancelled;

  String get compositeKey => buildCompositeKey(definitionId, anchorDate);

  static String buildCompositeKey(String definitionId, DateTime anchorDate) =>
      '${definitionId}_${AppDateUtils.formatDay(anchorDate)}';

  /// The key a document's record addresses, read before the record itself.
  static String compositeKeyOf(Map<String, dynamic> json, [String path = '']) =>
      buildCompositeKey(
        JsonReader.string(json, 'definitionId', path),
        JsonReader.date(json, 'anchorDate', path),
      );

  Map<String, dynamic> toJson();

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is OccurrenceRecord && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

/// An event occurrence record: cancellation and intents only. Events have
/// no completion facts.
final class EventOccurrenceRecord extends OccurrenceRecord {
  EventOccurrenceRecord({
    required super.id,
    required super.definitionId,
    required super.anchorDate,
    required super.isCancelled,
    required super.origin,
    required super.intents,
    required super.createdAt,
  });

  factory EventOccurrenceRecord.create({
    required String definitionId,
    required DateTime anchorDate,
    required OccurrenceOrigin origin,
    bool isCancelled = false,
    OccurrenceIntents? intents,
  }) => EventOccurrenceRecord(
    id: const Uuid().v4(),
    definitionId: definitionId,
    anchorDate: anchorDate,
    isCancelled: isCancelled,
    origin: origin,
    intents: intents ?? OccurrenceIntents.none,
    createdAt: AppDateUtils.now(),
  );

  factory EventOccurrenceRecord.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => JsonReader.guarded(
    path,
    () => EventOccurrenceRecord(
      id: JsonReader.string(json, 'id', path),
      definitionId: JsonReader.string(json, 'definitionId', path),
      anchorDate: JsonReader.date(json, 'anchorDate', path),
      isCancelled: JsonReader.boolean(json, 'isCancelled', path),
      origin: JsonReader.enumName(
        json,
        'origin',
        OccurrenceOrigin.values,
        path,
      ),
      intents: OccurrenceIntents.fromJson(
        JsonReader.map(json, 'intents', path),
        JsonReader.at(path, 'intents'),
      ),
      createdAt: JsonReader.instant(json, 'createdAt', path),
    ),
  );
  @override
  OccurrenceKind get kind => OccurrenceKind.event;

  @override
  bool get hasFacts => false;

  @override
  EventOccurrenceRecord copyWith({
    String? id,
    String? definitionId,
    DateTime? anchorDate,
    bool? isCancelled,
    OccurrenceIntents? intents,
  }) => EventOccurrenceRecord(
    id: id ?? this.id,
    definitionId: definitionId ?? this.definitionId,
    anchorDate: anchorDate ?? this.anchorDate,
    isCancelled: isCancelled ?? this.isCancelled,
    origin: origin,
    intents: intents ?? this.intents,
    createdAt: createdAt,
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'definitionId': definitionId,
    'anchorDate': AppDateUtils.formatDay(anchorDate),
    'isCancelled': isCancelled,
    'origin': origin.name,
    'intents': intents.toJson(),
    'createdAt': createdAt.toIso8601String(),
  };
}

/// A task occurrence record: facts plus cancellation and intents. A
/// completed or skipped occurrence cannot be cancelled — status must be
/// cleared first — so the constructor rejects that combination.
final class TaskOccurrenceRecord extends OccurrenceRecord {
  TaskOccurrenceRecord({
    required super.id,
    required super.definitionId,
    required super.anchorDate,
    required super.isCancelled,
    required super.origin,
    required super.intents,
    required super.createdAt,
    required this.facts,
  }) {
    if (isCancelled && facts.isHandled) {
      throw ArgumentError('a handled occurrence cannot be cancelled');
    }
    // A task's time is a point: a pin with an end, a duration or a span has
    // nothing to say about a task's day.
    if (intents.timingPin case final pin? when !pin.isPoint) {
      throw ArgumentError.value(
        pin,
        'intents.timingPin',
        "a task's time is a point",
      );
    }
    if (intents.timedDurationMinutes != null ||
        intents.allDaySpanDays != null) {
      throw ArgumentError.value(
        intents,
        'intents',
        'a duration or span does not apply to a task',
      );
    }
  }

  factory TaskOccurrenceRecord.create({
    required String definitionId,
    required DateTime anchorDate,
    required OccurrenceOrigin origin,
    bool isCancelled = false,
    OccurrenceIntents? intents,
    TaskFacts? facts,
  }) => TaskOccurrenceRecord(
    id: const Uuid().v4(),
    definitionId: definitionId,
    anchorDate: anchorDate,
    isCancelled: isCancelled,
    origin: origin,
    intents: intents ?? OccurrenceIntents.none,
    createdAt: AppDateUtils.now(),
    facts: facts ?? TaskFacts.none,
  );

  factory TaskOccurrenceRecord.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => JsonReader.guarded(
    path,
    () => TaskOccurrenceRecord(
      id: JsonReader.string(json, 'id', path),
      definitionId: JsonReader.string(json, 'definitionId', path),
      anchorDate: JsonReader.date(json, 'anchorDate', path),
      isCancelled: JsonReader.boolean(json, 'isCancelled', path),
      origin: JsonReader.enumName(
        json,
        'origin',
        OccurrenceOrigin.values,
        path,
      ),
      intents: OccurrenceIntents.fromJson(
        JsonReader.map(json, 'intents', path),
        JsonReader.at(path, 'intents'),
      ),
      createdAt: JsonReader.instant(json, 'createdAt', path),
      facts: TaskFacts.fromJson(
        JsonReader.map(json, 'facts', path),
        JsonReader.at(path, 'facts'),
      ),
    ),
  );
  @override
  OccurrenceKind get kind => OccurrenceKind.task;

  final TaskFacts facts;

  @override
  bool get hasFacts => !facts.isEmpty;

  @override
  TaskOccurrenceRecord copyWith({
    String? id,
    String? definitionId,
    DateTime? anchorDate,
    bool? isCancelled,
    OccurrenceIntents? intents,
    TaskFacts? facts,
  }) => TaskOccurrenceRecord(
    id: id ?? this.id,
    definitionId: definitionId ?? this.definitionId,
    anchorDate: anchorDate ?? this.anchorDate,
    isCancelled: isCancelled ?? this.isCancelled,
    origin: origin,
    intents: intents ?? this.intents,
    createdAt: createdAt,
    facts: facts ?? this.facts,
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'definitionId': definitionId,
    'anchorDate': AppDateUtils.formatDay(anchorDate),
    'isCancelled': isCancelled,
    'origin': origin.name,
    'intents': intents.toJson(),
    'facts': facts.toJson(),
    'createdAt': createdAt.toIso8601String(),
  };
}
