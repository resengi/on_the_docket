import 'package:drift/drift.dart';

import '../models/user_settings.dart';
import 'calendar_day_converter.dart';
import 'converters.dart';
import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    EventDefinitions,
    TaskDefinitions,
    OccurrenceRecords,
    TaskLabels,
    DayNotes,
    Trash,
    UserSettingsTable,
    AnalyticsWidgets,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// The schema version, whose schema is snapshotted in
  /// `drift_schemas/drift_schema_v<version>.json`. A change to the tables
  /// raises it and adds the migration from the previous version to
  /// [migration]; `test/drift/migration_test.dart` checks every
  /// snapshotted version against it.
  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await into(
        userSettingsTable,
      ).insert(userSettingsToCompanion(UserSettings.defaults()));
    },
  );
}
