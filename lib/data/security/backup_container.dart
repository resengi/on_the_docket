import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import 'database_files.dart';
import 'encrypted_database.dart';
import 'recovery_key.dart';

/// Why an encrypted backup file could not be read.
enum BackupContainerProblem {
  /// The key does not open the file, or its first page is damaged: SQLite
  /// cannot tell the two apart.
  wrongKeyOrDamaged,

  /// The key opens the file, but a later part of it is damaged or missing,
  /// as in a file cut short.
  damaged,

  /// The file opens but is not an On the Docket backup.
  notABackup,

  /// The backup was written by a newer version of the app.
  newerFormat,
}

/// An encrypted backup file that could not be read.
class BackupContainerException implements Exception {
  const BackupContainerException(this.problem);

  final BackupContainerProblem problem;

  @override
  String toString() => 'BackupContainerException(${problem.name})';
}

/// The encrypted backup file (`.docketbackup`): a small SQLite database,
/// encrypted exactly like the planner's own database (see
/// [EncryptedDatabase]) with the planner's recovery key, holding one full
/// backup document, the same JSON a plain backup file holds.
///
/// The file identifies itself through SQLite's `application_id` header
/// field, and its layout through `user_version`, both inside the encrypted
/// pages.
abstract final class BackupContainer {
  /// The file name extension, also declared to iOS as an exported type.
  static const String fileExtension = 'docketbackup';

  /// `application_id`: the ASCII letters "DkBk".
  static const int applicationId = 0x446B426B;

  /// `user_version`: the layout this app writes and reads, a single
  /// `backup` table with one row.
  static const int formatVersion = 1;

  /// Writes [document] to a new file at [path], encrypted with [key]. Any
  /// file already at [path] is replaced.
  static Future<void> write(String path, String document, RecoveryKey key) =>
      Isolate.run(() => _write(path, document, key));

  /// The backup document in the file at [path], decrypted with [key].
  ///
  /// Throws [BackupContainerException] naming the problem when the file
  /// cannot be read as a backup with [key].
  static Future<String> read(String path, RecoveryKey key) =>
      Isolate.run(() => _read(path, key));

  static void _write(String path, String document, RecoveryKey key) {
    for (final file in DatabaseFiles.at(path)) {
      if (file.existsSync()) file.deleteSync();
    }
    final database = sqlite3.open(path);
    try {
      EncryptedDatabase.unlock(database, key);
      database
        ..execute('pragma application_id = $applicationId')
        ..execute('pragma user_version = $formatVersion')
        ..execute('create table backup (document text not null)')
        ..execute('insert into backup (document) values (?)', [document]);
    } finally {
      database.close();
    }
  }

  static String _read(String path, RecoveryKey key) {
    final Database database;
    try {
      database = sqlite3.open(path, mode: OpenMode.readOnly);
    } on SqliteException {
      throw const BackupContainerException(
        BackupContainerProblem.wrongKeyOrDamaged,
      );
    }
    try {
      try {
        EncryptedDatabase.unlock(database, key);
      } on SqliteException catch (e) {
        if (EncryptedDatabase.isWrongKey(e)) {
          throw const BackupContainerException(
            BackupContainerProblem.wrongKeyOrDamaged,
          );
        }
        rethrow;
      }
      final header = database
          .select('select * from pragma_application_id, pragma_user_version')
          .single;
      if (header.columnAt(0) != applicationId) {
        throw const BackupContainerException(BackupContainerProblem.notABackup);
      }
      if (header.columnAt(1) != formatVersion) {
        throw BackupContainerException(
          (header.columnAt(1) as int) > formatVersion
              ? BackupContainerProblem.newerFormat
              : BackupContainerProblem.notABackup,
        );
      }
      final rows = database.select('select document from backup');
      if (rows.length != 1) {
        throw const BackupContainerException(BackupContainerProblem.notABackup);
      }
      final document = rows.single.columnAt(0);
      if (document is! String) {
        throw const BackupContainerException(BackupContainerProblem.notABackup);
      }
      return document;
    } on SqliteException catch (e) {
      if (EncryptedDatabase.isDamaged(e)) {
        throw const BackupContainerException(BackupContainerProblem.damaged);
      }
      // An encrypted database without the backup's table or column.
      if (e.resultCode == SqlError.SQLITE_ERROR) {
        throw const BackupContainerException(BackupContainerProblem.notABackup);
      }
      rethrow;
    } finally {
      database.close();
    }
  }
}
