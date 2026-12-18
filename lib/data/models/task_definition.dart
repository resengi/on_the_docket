import 'package:uuid/uuid.dart';

import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';
import 'archive_state.dart';
import 'checklist_item.dart';
import 'definition_base.dart';
import 'occurrence_records.dart';
import 'occurrence_state.dart';
import 'reminder.dart';
import 'schedule.dart';
import 'series_rule.dart';

class TaskDefinition extends DefinitionBase {
  TaskDefinition({
    required super.id,
    required this.fields,
    required super.timing,
    required super.schedule,
    required super.createdAt,
    required super.updatedAt,
    super.reminders = const [],
    super.archive,
  }) {
    // A task's time is a point: at its base and in every timing rule; a
    // duration or span rule has nothing to say about a task.
    if (!timing.isPoint) {
      throw ArgumentError.value(timing, 'timing', "a task's time is a point");
    }
    for (final r in recurring?.rules ?? const <SeriesRule>[]) {
      switch (r.field) {
        case RuleField.timing when !(r.value as OccurrenceTiming).isPoint:
          throw ArgumentError.value(
            r.value,
            'rules',
            "a task's time is a point",
          );
        case RuleField.timedDurationMinutes || RuleField.allDaySpanDays:
          throw ArgumentError.value(
            r.value,
            'rules',
            'a ${r.field.name} rule does not apply to a task',
          );
        default:
          break;
      }
    }
  }

  /// A new task with a fresh id, stamped now.
  factory TaskDefinition.create({
    required TaskFields fields,
    required OccurrenceTiming timing,
    required Schedule schedule,
    List<Reminder> reminders = const [],
  }) {
    final now = AppDateUtils.now();
    return TaskDefinition(
      id: const Uuid().v4(),
      fields: fields,
      timing: timing,
      schedule: schedule,
      reminders: reminders,
      createdAt: now,
      updatedAt: now,
    );
  }

  factory TaskDefinition.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => JsonReader.guarded(
    path,
    () => TaskDefinition(
      id: JsonReader.string(json, 'id', path),
      fields: TaskFields(
        title: OccurrenceFields.readTitle(json, 'title', path),
        description: JsonReader.optionalText(json, 'description', path),
        labelId: JsonReader.optionalString(json, 'labelId', path),
        checklist: JsonReader.objects(
          json,
          'checklist',
          path,
          ChecklistItem.fromJson,
        ),
      ),
      timing: OccurrenceTiming.fromJson(
        JsonReader.map(json, 'timing', path),
        JsonReader.at(path, 'timing'),
      ),
      schedule: Schedule.fromJson(
        JsonReader.map(json, 'schedule', path),
        JsonReader.at(path, 'schedule'),
      ),
      reminders: JsonReader.objects(json, 'reminders', path, Reminder.fromJson),
      createdAt: JsonReader.instant(json, 'createdAt', path),
      updatedAt: JsonReader.instant(json, 'updatedAt', path),
      archive: switch (JsonReader.optionalMap(json, 'archive', path)) {
        null => null,
        final m => ArchiveState.fromJson(m, JsonReader.at(path, 'archive')),
      },
    ),
  );

  @override
  final TaskFields fields;

  List<ChecklistItem> get checklist => fields.checklist;

  @override
  TaskDefinition withSchedule(Schedule schedule) =>
      copyWith(schedule: schedule);

  @override
  TaskDefinition withFields(covariant TaskFields fields) =>
      copyWith(fields: fields);

  @override
  TaskDefinition withTiming(OccurrenceTiming timing) =>
      copyWith(timing: timing);

  @override
  TaskDefinition withReminders(List<Reminder> reminders) =>
      copyWith(reminders: reminders);

  @override
  TaskOccurrenceRecord newRecord(
    DateTime anchor, {
    OccurrenceIntents? intents,
    bool isCancelled = false,
    TaskFacts? facts,
  }) => TaskOccurrenceRecord.create(
    definitionId: id,
    anchorDate: anchor,
    origin: isRecurring ? OccurrenceOrigin.recurring : OccurrenceOrigin.oneOff,
    isCancelled: isCancelled,
    intents: intents,
    facts: facts,
  );

  @override
  TaskDefinition withId(
    String id, {
    Map<String, String> seriesIds = const {},
  }) => TaskDefinition(
    id: id,
    fields: fields,
    timing: timing,
    schedule: schedule.withSeriesIds(seriesIds),
    createdAt: createdAt,
    updatedAt: updatedAt,
    reminders: reminders,
    archive: archive,
  );

  TaskDefinition copyWith({
    TaskFields? fields,
    OccurrenceTiming? timing,
    Schedule? schedule,
    List<Reminder>? reminders,
    DateTime? updatedAt,
    ArchiveState? archive,
    bool clearArchive = false,
  }) => TaskDefinition(
    id: id,
    fields: fields ?? this.fields,
    timing: timing ?? this.timing,
    schedule: schedule ?? this.schedule,
    reminders: reminders ?? this.reminders,
    createdAt: createdAt,
    updatedAt: updatedAt ?? AppDateUtils.now(),
    archive: clearArchive ? null : (archive ?? this.archive),
  );

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    ...fields.toJson(),
    'timing': timing.toJson(),
    'schedule': schedule.toJson(),
    'reminders': reminders.map((r) => r.toJson()).toList(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'archive': archive?.toJson(),
  };
}
