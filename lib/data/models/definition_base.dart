import 'archive_state.dart';
import 'occurrence_records.dart';
import 'occurrence_state.dart';
import 'reminder.dart';
import 'schedule.dart';

/// A definition is a task or an event: its fields, its timing, and one
/// [Schedule] that is either recurring or a single day. The fields are the base
/// values; what is in force on a day is read through `InForce`, which overlays
/// the recurring schedule's dated rules.
///
/// Policies with no history dimension — reminders, archive — live here beside
/// the fields.
abstract class DefinitionBase {
  DefinitionBase({
    required this.id,
    required this.timing,
    required this.schedule,
    required List<Reminder> reminders,
    required this.createdAt,
    required this.updatedAt,
    this.archive,
  }) : reminders = List.unmodifiable(reminders);

  final String id;

  /// This definition under [id], its one-off's series re-pointed through
  /// [seriesIds] when listed there (the Trash's keep-both copy).
  DefinitionBase withId(String id, {Map<String, String> seriesIds = const {}});

  /// The timing every occurrence starts from: all-day, or a clock in a zone, or
  /// a floating clock. The same for tasks and events.
  final OccurrenceTiming timing;

  final Schedule schedule;

  /// Prospective reminder policy; never historied.
  final List<Reminder> reminders;

  /// The reminders every occurrence starts from: the relative and day-of
  /// ones. An absolute reminder set here is planned once, at this level;
  /// an occurrence carries one only through its own reminders pin.
  List<Reminder> get occurrenceReminders =>
      reminders.where((r) => r is! AbsoluteReminder).toList();

  final DateTime createdAt;
  final DateTime updatedAt;

  /// The archive, when the definition is archived (`ArchiveState`).
  final ArchiveState? archive;

  /// The base field values, typed by kind.
  OccurrenceFields get fields;

  String get title => fields.title;
  String? get description => fields.description;
  String? get labelId => fields.labelId;

  bool get isArchived => archive != null;

  bool get isRecurring => schedule is RecurringSchedule;
  bool get isOneOff => schedule is OneOffSchedule;

  /// The schedule as recurring, or null when this is a one-off.
  RecurringSchedule? get recurring => switch (schedule) {
    final RecurringSchedule s => s,
    OneOffSchedule() => null,
  };

  /// The schedule as a single day, or null when this is recurring.
  OneOffSchedule? get oneOff => switch (schedule) {
    final OneOffSchedule s => s,
    RecurringSchedule() => null,
  };

  DefinitionBase withSchedule(Schedule schedule);

  /// This definition carrying [fields] (the kind's own field set) as its
  /// base.
  DefinitionBase withFields(OccurrenceFields fields);

  DefinitionBase withTiming(OccurrenceTiming timing);

  DefinitionBase withReminders(List<Reminder> reminders);

  /// A new record for this definition's occurrence at [anchor], with the
  /// origin the definition's shape gives it. [facts] applies to tasks and
  /// is ignored by events.
  OccurrenceRecord newRecord(
    DateTime anchor, {
    OccurrenceIntents? intents,
    bool isCancelled = false,
    TaskFacts? facts,
  });

  Map<String, dynamic> toJson();

  /// Identity equality: two definitions with the same id are the same
  /// definition regardless of field values.
  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is DefinitionBase && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
