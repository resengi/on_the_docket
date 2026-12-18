/// Row ↔ model converters for the Drift database. Structured values are
/// stored as JSON text; the converters encode and decode the rows' columns
/// (the Trash payload and the widget specs have their own codecs).
library;

import 'dart:convert';

import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:drift/drift.dart';

import '../json_reader.dart';
import '../models/archive_state.dart';
import '../models/checklist_item.dart';
import '../models/day_note.dart';
import '../models/event_definition.dart';
import '../models/occurrence_records.dart';
import '../models/occurrence_state.dart';
import '../models/reminder.dart';
import '../models/schedule.dart';
import '../models/task_definition.dart';
import '../models/task_label.dart';
import '../models/trash_item.dart';
import '../models/user_settings.dart';
import 'app_database.dart';

// ── Shared ──────────────────────────────────────────────────────────────

ArchiveState? _archiveFromJson(String? json) => json == null
    ? null
    : ArchiveState.fromJson(_map(json, 'archive'), 'archive');

String? _archiveToJson(ArchiveState? archive) =>
    archive == null ? null : jsonEncode(archive.toJson());

List<Reminder> _remindersFromJson(String json) {
  final decoded = jsonDecode(json);
  if (decoded is! List) {
    throw const FormatException('reminders: must be a list');
  }
  return [
    for (final (i, r) in decoded.indexed)
      Reminder.fromJson(
        JsonReader.element(r, 'reminders[$i]'),
        'reminders[$i]',
      ),
  ];
}

String _remindersToJson(List<Reminder> reminders) =>
    jsonEncode(reminders.map((r) => r.toJson()).toList());

OccurrenceIntents _intentsFromJson(String json) =>
    OccurrenceIntents.fromJson(_map(json, 'intents'), 'intents');

/// A JSON column decoded; a problem names the [column].
Map<String, dynamic> _map(String json, String column) =>
    JsonReader.element(jsonDecode(json), column);

// ── EventDefinition ─────────────────────────────────────────────────────────

EventDefinition eventDefinitionFromRow(EventDefinitionData row) {
  final fields = _map(row.fields, 'fields');
  return EventDefinition(
    id: row.id,
    fields: EventFields(
      title: JsonReader.string(fields, 'title', 'fields'),
      description: JsonReader.optionalString(fields, 'description', 'fields'),
      labelId: JsonReader.optionalString(fields, 'labelId', 'fields'),
      location: JsonReader.optionalString(fields, 'location', 'fields'),
    ),
    timing: OccurrenceTiming.fromJson(_map(row.timing, 'timing'), 'timing'),
    schedule: Schedule.fromJson(_map(row.schedule, 'schedule'), 'schedule'),
    reminders: _remindersFromJson(row.reminders),
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    archive: _archiveFromJson(row.archive),
  );
}

EventDefinitionsCompanion eventDefinitionToCompanion(EventDefinition e) =>
    EventDefinitionsCompanion.insert(
      id: e.id,
      fields: jsonEncode(e.fields.toJson()),
      timing: jsonEncode(e.timing.toJson()),
      schedule: jsonEncode(e.schedule.toJson()),
      reminders: Value(_remindersToJson(e.reminders)),
      archive: Value(_archiveToJson(e.archive)),
      createdAt: e.createdAt,
      updatedAt: e.updatedAt,
    );

// ── TaskDefinition ──────────────────────────────────────────────────────

TaskDefinition taskDefinitionFromRow(TaskDefinitionData row) {
  final fields = _map(row.fields, 'fields');
  return TaskDefinition(
    id: row.id,
    fields: TaskFields(
      title: JsonReader.string(fields, 'title', 'fields'),
      description: JsonReader.optionalString(fields, 'description', 'fields'),
      labelId: JsonReader.optionalString(fields, 'labelId', 'fields'),
      checklist: JsonReader.objects(
        fields,
        'checklist',
        'fields',
        ChecklistItem.fromJson,
      ),
    ),
    timing: OccurrenceTiming.fromJson(_map(row.timing, 'timing'), 'timing'),
    schedule: Schedule.fromJson(_map(row.schedule, 'schedule'), 'schedule'),
    reminders: _remindersFromJson(row.reminders),
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    archive: _archiveFromJson(row.archive),
  );
}

TaskDefinitionsCompanion taskDefinitionToCompanion(TaskDefinition t) =>
    TaskDefinitionsCompanion.insert(
      id: t.id,
      fields: jsonEncode(t.fields.toJson()),
      timing: jsonEncode(t.timing.toJson()),
      schedule: jsonEncode(t.schedule.toJson()),
      reminders: Value(_remindersToJson(t.reminders)),
      archive: Value(_archiveToJson(t.archive)),
      createdAt: t.createdAt,
      updatedAt: t.updatedAt,
      // Any save of the row is a change to the task: the settled-through day is
      // recomputed.
      settledThrough: const Value(null),
    );

// ── Occurrence records ──────────────────────────────────────────────────

/// Builds the sealed record the row's `kind` names. A task row without
/// facts or an event row with facts is malformed and is refused here, so
/// nothing above the converter can see a mismatched row.
OccurrenceRecord occurrenceRecordFromRow(OccurrenceRecordData row) {
  final kind = OccurrenceKind.values.byName(row.kind);
  final facts = row.facts;
  switch (kind) {
    case OccurrenceKind.task:
      if (facts == null) {
        throw StateError('task record ${row.compositeKey} has no facts');
      }
      return TaskOccurrenceRecord(
        id: row.id,
        definitionId: row.definitionId,
        anchorDate: row.anchorDate,
        isCancelled: row.isCancelled,
        origin: OccurrenceOrigin.values.byName(row.origin),
        intents: _intentsFromJson(row.intents),
        facts: TaskFacts.fromJson(_map(facts, 'facts'), 'facts'),
        createdAt: row.createdAt,
      );
    case OccurrenceKind.event:
      if (facts != null) {
        throw StateError('event record ${row.compositeKey} carries facts');
      }
      return EventOccurrenceRecord(
        id: row.id,
        definitionId: row.definitionId,
        anchorDate: row.anchorDate,
        isCancelled: row.isCancelled,
        origin: OccurrenceOrigin.values.byName(row.origin),
        intents: _intentsFromJson(row.intents),
        createdAt: row.createdAt,
      );
  }
}

OccurrenceRecordsCompanion occurrenceRecordToCompanion(OccurrenceRecord r) =>
    OccurrenceRecordsCompanion.insert(
      compositeKey: r.compositeKey,
      id: r.id,
      kind: r.kind.name,
      definitionId: r.definitionId,
      anchorDate: r.anchorDate,
      isCancelled: Value(r.isCancelled),
      origin: r.origin.name,
      intents: Value(jsonEncode(r.intents.toJson())),
      hasMovement: Value(r.intents.hasOwnPlacement),
      facts: Value(switch (r) {
        TaskOccurrenceRecord(:final facts) => jsonEncode(facts.toJson()),
        EventOccurrenceRecord() => null,
      }),
      createdAt: r.createdAt,
    );

// ── TaskLabel ───────────────────────────────────────────────────────────

TaskLabel taskLabelFromRow(TaskLabelData row) => TaskLabel(
  id: row.id,
  name: row.name,
  colorValue: row.colorValue,
  sortOrder: row.sortOrder,
  createdAt: row.createdAt,
);

TaskLabelsCompanion taskLabelToCompanion(TaskLabel l) =>
    TaskLabelsCompanion.insert(
      id: l.id,
      name: l.name,
      colorValue: l.colorValue,
      sortOrder: Value(l.sortOrder),
      createdAt: l.createdAt,
    );

// ── DayNote ─────────────────────────────────────────────────────────────

DayNote dayNoteFromRow(DayNoteData row) => DayNote(
  id: row.id,
  date: row.date,
  content: row.content,
  timestamp: row.timestamp,
);

DayNotesCompanion dayNoteToCompanion(DayNote n) => DayNotesCompanion.insert(
  id: n.id,
  date: n.date,
  content: n.content,
  timestamp: n.timestamp,
);

// ── Trash ───────────────────────────────────────────────────────────────

TrashItem trashItemFromRow(TrashRowData row) => TrashItem(
  id: row.id,
  itemId: row.itemId,
  kind: OccurrenceKind.values.byName(row.kind),
  title: row.title,
  deletedAt: row.deletedAt,
  sizeBytes: row.sizeBytes,
  payload: row.payload,
);

TrashCompanion trashItemToCompanion(TrashItem t) => TrashCompanion.insert(
  id: t.id,
  itemId: t.itemId,
  kind: t.kind.name,
  title: t.title,
  deletedAt: t.deletedAt,
  sizeBytes: t.sizeBytes,
  payload: t.payload,
);

// ── UserSettings ────────────────────────────────────────────────────────

UserSettings userSettingsFromRow(UserSettingsTableData row) => UserSettings(
  animationsEnabled: row.animationsEnabled,
  maxAnimatedMonths: row.maxAnimatedMonths,
  whatsOnTheDocketEnabled: row.whatsOnTheDocketEnabled,
  whatsOnTheDocketTimeMinutes: row.whatsOnTheDocketTimeMinutes,
  overdueNudgeEnabled: row.overdueNudgeEnabled,
  overdueNudgeTimeMinutes: row.overdueNudgeTimeMinutes,
  showCompletedOnCalendar: row.showCompletedOnCalendar,
  showCancelledOccurrences: row.showCancelledOccurrences,
  firstDayOfWeek: row.firstDayOfWeek,
  hideNotificationDetails: row.hideNotificationDetails,
  uiScale: row.uiScale,
  bodyFontId: row.bodyFontId,
  displayFontId: row.displayFontId,
  analyticsRangePreset: row.analyticsRangePreset,
  analyticsRangeStart: row.analyticsRangeStart,
  analyticsRangeEnd: row.analyticsRangeEnd,
  plansSort: PlansSort.values.byName(row.plansSort),
  recoveryKeyStatus: RecoveryKeyStatus.values.byName(row.recoveryKeyStatus),
  appLockEnabled: row.appLockEnabled,
  appLockGrace: AppLockGrace.values.byName(row.appLockGrace),
  appSwitcherCover: row.appSwitcherCover,
  plainExportWarningDismissed: row.plainExportWarningDismissed,
  clipboardExportWarningDismissed: row.clipboardExportWarningDismissed,
);

UserSettingsTableCompanion userSettingsToCompanion(UserSettings s) =>
    UserSettingsTableCompanion(
      id: const Value(1),
      animationsEnabled: Value(s.animationsEnabled),
      maxAnimatedMonths: Value(s.maxAnimatedMonths),
      whatsOnTheDocketEnabled: Value(s.whatsOnTheDocketEnabled),
      whatsOnTheDocketTimeMinutes: Value(s.whatsOnTheDocketTimeMinutes),
      overdueNudgeEnabled: Value(s.overdueNudgeEnabled),
      overdueNudgeTimeMinutes: Value(s.overdueNudgeTimeMinutes),
      showCompletedOnCalendar: Value(s.showCompletedOnCalendar),
      showCancelledOccurrences: Value(s.showCancelledOccurrences),
      firstDayOfWeek: Value(s.firstDayOfWeek),
      hideNotificationDetails: Value(s.hideNotificationDetails),
      uiScale: Value(s.uiScale),
      bodyFontId: Value(s.bodyFontId),
      displayFontId: Value(s.displayFontId),
      analyticsRangePreset: Value(s.analyticsRangePreset),
      analyticsRangeStart: Value(s.analyticsRangeStart),
      analyticsRangeEnd: Value(s.analyticsRangeEnd),
      plansSort: Value(s.plansSort.name),
      recoveryKeyStatus: Value(s.recoveryKeyStatus.name),
      appLockEnabled: Value(s.appLockEnabled),
      appLockGrace: Value(s.appLockGrace.name),
      appSwitcherCover: Value(s.appSwitcherCover),
      plainExportWarningDismissed: Value(s.plainExportWarningDismissed),
      clipboardExportWarningDismissed: Value(s.clipboardExportWarningDismissed),
    );

// ── AnalyticsWidgetSpec ─────────────────────────────────────────────────

AnalyticsWidgetSpec analyticsWidgetFromRow(AnalyticsWidgetData row) =>
    AnalyticsWidgetSpec(
      id: row.id,
      title: row.title,
      queryJson: row.queryJson,
      displayJson: row.displayJson,
      dateRangeModeJson: row.dateRangeModeJson,
      sortOrder: row.sortOrder,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      schemaVersion: row.schemaVersion,
    );

AnalyticsWidgetsCompanion analyticsWidgetToCompanion(
  AnalyticsWidgetSpec spec,
) => AnalyticsWidgetsCompanion.insert(
  id: spec.id,
  title: spec.title,
  queryJson: spec.queryJson,
  displayJson: spec.displayJson,
  dateRangeModeJson: spec.dateRangeModeJson,
  sortOrder: Value(spec.sortOrder),
  createdAt: spec.createdAt,
  updatedAt: spec.updatedAt,
  schemaVersion: Value(spec.schemaVersion),
);
