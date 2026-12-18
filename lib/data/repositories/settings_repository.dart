import 'dart:async';

import 'package:drift/drift.dart';

import '../database/app_database.dart';
import '../database/converters.dart';
import '../models/user_settings.dart';

class SettingsRepository {
  SettingsRepository._({required AppDatabase db}) : _db = db;

  final AppDatabase _db;
  late UserSettings _settings;
  final _controller = StreamController<UserSettings>.broadcast();

  static Future<SettingsRepository> create(AppDatabase db) async {
    final repo = SettingsRepository._(db: db);

    // The row exists from the database's creation (`onCreate` inserts the
    // model's defaults).
    final row = await (db.select(
      db.userSettingsTable,
    )..where((t) => t.id.equals(1))).getSingle();
    repo._settings = userSettingsFromRow(row);

    return repo;
  }

  UserSettings get currentSettings => _settings;
  Stream<UserSettings> get settingsStream => _controller.stream;

  /// The single entry point for updating the running planner's settings.
  ///
  /// The database write happens first. Only when it replaced the row are the
  /// in-memory cache and stream updated; a write that fails or finds no row
  /// returns false and leaves them as they were.
  Future<bool> saveSettings(UserSettings settings) async {
    try {
      final replaced = await _db
          .update(_db.userSettingsTable)
          .replace(userSettingsToCompanion(settings));
      if (!replaced) {
        return false;
      }
      _settings = settings;
      _controller.add(_settings);
      return true;
    } on Exception catch (_) {
      return false;
    }
  }

  /// Restores every setting to its default except the recovery key's
  /// status: the key stays the same through a reset.
  Future<bool> resetToDefaults() => saveSettings(
    UserSettings(recoveryKeyStatus: _settings.recoveryKeyStatus),
  );

  /// Records [status] in the settings of [db], a database no repository
  /// holds, such as one built to replace the planner's database.
  static Future<void> writeKeyStatus(
    AppDatabase db,
    RecoveryKeyStatus status,
  ) async {
    final updated = await db
        .update(db.userSettingsTable)
        .write(
          UserSettingsTableCompanion(recoveryKeyStatus: Value(status.name)),
        );
    if (updated != 1) {
      throw StateError('The database has no settings row.');
    }
  }

  void dispose() {
    _controller.close();
  }
}
