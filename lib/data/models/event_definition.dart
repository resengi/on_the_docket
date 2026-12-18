import 'package:uuid/uuid.dart';

import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';
import 'archive_state.dart';
import 'definition_base.dart';
import 'occurrence_records.dart';
import 'occurrence_state.dart';
import 'reminder.dart';
import 'schedule.dart';

class EventDefinition extends DefinitionBase {
  EventDefinition({
    required super.id,
    required this.fields,
    required super.timing,
    required super.schedule,
    required super.createdAt,
    required super.updatedAt,
    super.reminders = const [],
    super.archive,
  });

  /// A new event with a fresh id, stamped now.
  factory EventDefinition.create({
    required EventFields fields,
    required OccurrenceTiming timing,
    required Schedule schedule,
    List<Reminder> reminders = const [],
  }) {
    final now = AppDateUtils.now();
    return EventDefinition(
      id: const Uuid().v4(),
      fields: fields,
      timing: timing,
      schedule: schedule,
      reminders: reminders,
      createdAt: now,
      updatedAt: now,
    );
  }

  factory EventDefinition.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => JsonReader.guarded(
    path,
    () => EventDefinition(
      id: JsonReader.string(json, 'id', path),
      fields: EventFields(
        title: OccurrenceFields.readTitle(json, 'title', path),
        description: JsonReader.optionalText(json, 'description', path),
        labelId: JsonReader.optionalString(json, 'labelId', path),
        location: JsonReader.optionalText(json, 'location', path),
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
  final EventFields fields;

  String? get location => fields.location;

  @override
  EventDefinition withSchedule(Schedule schedule) =>
      copyWith(schedule: schedule);

  @override
  EventDefinition withFields(covariant EventFields fields) =>
      copyWith(fields: fields);

  @override
  EventDefinition withTiming(OccurrenceTiming timing) =>
      copyWith(timing: timing);

  @override
  EventDefinition withReminders(List<Reminder> reminders) =>
      copyWith(reminders: reminders);

  @override
  EventOccurrenceRecord newRecord(
    DateTime anchor, {
    OccurrenceIntents? intents,
    bool isCancelled = false,
    TaskFacts? facts,
  }) => EventOccurrenceRecord.create(
    definitionId: id,
    anchorDate: anchor,
    origin: isRecurring ? OccurrenceOrigin.recurring : OccurrenceOrigin.oneOff,
    isCancelled: isCancelled,
    intents: intents,
  );

  @override
  EventDefinition withId(
    String id, {
    Map<String, String> seriesIds = const {},
  }) => EventDefinition(
    id: id,
    fields: fields,
    timing: timing,
    schedule: schedule.withSeriesIds(seriesIds),
    createdAt: createdAt,
    updatedAt: updatedAt,
    reminders: reminders,
    archive: archive,
  );

  EventDefinition copyWith({
    EventFields? fields,
    OccurrenceTiming? timing,
    Schedule? schedule,
    List<Reminder>? reminders,
    DateTime? updatedAt,
    ArchiveState? archive,
    bool clearArchive = false,
  }) => EventDefinition(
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
