import 'package:drift/drift.dart';

import 'calendar_day_converter.dart';

// The occurrence data domain. Structured values (fields, schedules, intents,
// facts, reminders) are JSON text columns; scalar columns exist only where
// a query needs them. Calendar days are `yyyy-mm-dd` text through
// [CalendarDayConverter]; instants are `dateTime()` columns.

// ── Definitions ─────────────────────────────────────────────────────────

@DataClassName('EventDefinitionData')
class EventDefinitions extends Table {
  TextColumn get id => text()();

  /// JSON: EventFields (title, description, labelId, location).
  TextColumn get fields => text()();

  /// JSON: OccurrenceTiming.
  TextColumn get timing => text()();

  /// JSON: Schedule (`type` recurring or oneOff).
  TextColumn get schedule => text()();

  /// JSON: Reminder[].
  TextColumn get reminders => text().withDefault(const Constant('[]'))();

  /// JSON: ArchiveState, or null while the event is not archived.
  TextColumn get archive => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TaskDefinitionData')
class TaskDefinitions extends Table {
  TextColumn get id => text()();

  /// JSON: TaskFields (title, description, labelId, checklist).
  TextColumn get fields => text()();

  /// JSON: OccurrenceTiming.
  TextColumn get timing => text()();

  /// JSON: Schedule (`type` recurring or oneOff).
  TextColumn get schedule => text()();

  /// JSON: Reminder[].
  TextColumn get reminders => text().withDefault(const Constant('[]'))();

  /// JSON: ArchiveState, or null while the task is not archived.
  TextColumn get archive => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  /// The day through which this task's past is settled: the day before its
  /// earliest still-pending past anchor, written by the overdue computation and
  /// read at the next, so a launch walks each task from here rather than from
  /// its first anchor. Null until computed, and nulled in the same write as any
  /// change to the task or its records, so the next computation walks that task
  /// from its first anchor again. Derived state: never exported, never
  /// restored.
  TextColumn get settledThrough =>
      text().map(const CalendarDayConverter()).nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

// ── Occurrence records ──────────────────────────────────────────────────

/// One table for both kinds. `kind` says which sealed model a row builds;
/// `facts` is present exactly when `kind` is `task` — the converter refuses a
/// row that breaks the pairing on its way out.
@TableIndex(name: 'idx_occurrence_records_definition', columns: {#definitionId})
@TableIndex(name: 'idx_occurrence_records_anchor', columns: {#anchorDate})
@TableIndex(name: 'idx_occurrence_records_movement', columns: {#hasMovement})
@DataClassName('OccurrenceRecordData')
class OccurrenceRecords extends Table {
  /// `definitionId_yyyy-mm-dd` — the occurrence's identity.
  TextColumn get compositeKey => text()();
  TextColumn get id => text()();

  /// OccurrenceKind name.
  TextColumn get kind => text()();
  TextColumn get definitionId => text()();
  TextColumn get anchorDate => text().map(const CalendarDayConverter())();
  BoolColumn get isCancelled => boolean().withDefault(const Constant(false))();

  /// OccurrenceOrigin name.
  TextColumn get origin => text()();

  /// JSON: OccurrenceIntents.
  TextColumn get intents => text().withDefault(const Constant('{}'))();

  /// Whether [intents] places the occurrence itself
  /// (`OccurrenceIntents.hasOwnPlacement`: a movement, or a timing, a duration
  /// or a span of its own), not a movement alone: rows that do are fetched
  /// whatever their anchor.
  BoolColumn get hasMovement => boolean().withDefault(const Constant(false))();

  /// JSON: TaskFacts — tasks only.
  TextColumn get facts => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {compositeKey};
}

// ── Labels ──────────────────────────────────────────────────────────────

@DataClassName('TaskLabelData')
class TaskLabels extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get colorValue => integer()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

// ── Day notes ───────────────────────────────────────────────────────────

@TableIndex(name: 'idx_day_notes_date', columns: {#date})
@DataClassName('DayNoteData')
class DayNotes extends Table {
  TextColumn get id => text()();
  TextColumn get date => text().map(const CalendarDayConverter())();
  TextColumn get content => text()();
  DateTimeColumn get timestamp => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

// ── Trash ───────────────────────────────────────────────────────────────

/// A whole task or event moved out of the live tables: its definition, with
/// the series or one-offs a conversion pairs with it, and every record they
/// owned, as one stored bundle. The row has its own id; the same item can be
/// here more than once.
@DataClassName('TrashRowData')
class Trash extends Table {
  TextColumn get id => text()();
  TextColumn get itemId => text()();

  /// `task` or `event`.
  TextColumn get kind => text()();
  TextColumn get title => text()();
  DateTimeColumn get deletedAt => dateTime()();

  /// The byte length of [payload].
  IntColumn get sizeBytes => integer()();

  /// JSON: `{items: [{definition, records}]}` in the full backup's per-row
  /// shapes.
  TextColumn get payload => text()();

  @override
  Set<Column> get primaryKey => {id};
}

// ── User settings (single row) ──────────────────────────────────────────

class UserSettingsTable extends Table {
  IntColumn get id => integer()();
  BoolColumn get animationsEnabled => boolean()();
  IntColumn get maxAnimatedMonths => integer()();
  BoolColumn get whatsOnTheDocketEnabled => boolean()();
  IntColumn get whatsOnTheDocketTimeMinutes => integer()();
  BoolColumn get overdueNudgeEnabled => boolean()();
  IntColumn get overdueNudgeTimeMinutes => integer()();
  BoolColumn get showCompletedOnCalendar => boolean()();

  /// Whether cancelled occurrences are shown, greyed and struck through.
  /// Rendering only: never reminders, analytics, export, or pause.
  BoolColumn get showCancelledOccurrences => boolean()();
  IntColumn get firstDayOfWeek => integer()();
  BoolColumn get hideNotificationDetails => boolean()();

  // ── Appearance ──
  RealColumn get uiScale => real()();

  /// FontCatalog ids.
  TextColumn get bodyFontId => text()();
  TextColumn get displayFontId => text()();

  // ── Analytics page-level date range ──
  TextColumn get analyticsRangePreset => text()();
  TextColumn get analyticsRangeStart =>
      text().map(const CalendarDayConverter()).nullable()();
  TextColumn get analyticsRangeEnd =>
      text().map(const CalendarDayConverter()).nullable()();

  // ── Plans list ──
  /// PlansSort name: the Plans list's order.
  TextColumn get plansSort => text()();

  // ── Security and privacy ──
  /// RecoveryKeyStatus name.
  TextColumn get recoveryKeyStatus => text()();
  BoolColumn get appLockEnabled => boolean()();

  /// AppLockGrace name.
  TextColumn get appLockGrace => text()();
  BoolColumn get appSwitcherCover => boolean()();
  BoolColumn get plainExportWarningDismissed => boolean()();
  BoolColumn get clipboardExportWarningDismissed => boolean()();

  @override
  Set<Column> get primaryKey => {id};
}

// ── Analytics widgets ───────────────────────────────────────────────────

/// The `*Json` columns hold opaque payloads whose shape is defined and
/// validated by `WidgetPayloadCodec`, the only reader and writer of these
/// fields.
@DataClassName('AnalyticsWidgetData')
class AnalyticsWidgets extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get queryJson => text()();
  TextColumn get displayJson => text()();
  TextColumn get dateRangeModeJson => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get schemaVersion => integer().withDefault(const Constant(1))();

  @override
  Set<Column> get primaryKey => {id};
}
