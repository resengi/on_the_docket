import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';

import 'recovery_key.dart';

/// The SQLite library in use cannot encrypt: it is plain SQLite rather than
/// the SQLite3MultipleCiphers build `pubspec.yaml` asks for.
class EncryptionUnavailableException implements Exception {
  const EncryptionUnavailableException();

  @override
  String toString() =>
      'EncryptionUnavailableException: the SQLite library cannot encrypt.';
}

/// How every database file the app writes is encrypted: the planner's own
/// database and the encrypted backup containers.
///
/// The files use SQLite3MultipleCiphers' ChaCha20-Poly1305 cipher, with the
/// page key derived from the recovery key's [RecoveryKey.passphrase] by
/// PBKDF2-SHA256. The cipher and its parameters are set explicitly rather
/// than left to the library's defaults, so the file format does not depend
/// on those defaults.
abstract final class EncryptedDatabase {
  /// The SQLite3MultipleCiphers cipher scheme: ChaCha20-Poly1305.
  static const String cipher = 'chacha20';

  /// PBKDF2-SHA256 iterations deriving the page key from the passphrase.
  static const int kdfIterations = 64007;

  /// Throws [EncryptionUnavailableException] unless the SQLite library
  /// loaded in this isolate is the encrypting build.
  static void requireEncryption() {
    final probe = sqlite3.openInMemory();
    try {
      _requireCipher(probe);
    } finally {
      probe.close();
    }
  }

  /// Sets up [database], freshly opened on a file, to read and write it
  /// encrypted with [key], and reads the file's schema so a key that does
  /// not open the file fails here.
  ///
  /// Throws [EncryptionUnavailableException] when the library cannot
  /// encrypt, and a [SqliteException] that [isWrongKeyFor] recognizes when
  /// [key] does not open the file. A file that does not exist yet, or is
  /// empty, opens with any key and is encrypted with it from its first
  /// write.
  static void unlock(Database database, RecoveryKey key) {
    _requireCipher(database);
    database
      ..execute("pragma cipher = '$cipher'")
      ..execute('pragma kdf_iter = $kdfIterations')
      ..execute('pragma legacy = 0')
      ..execute('pragma key = ${_sqlString(key.passphrase)}')
      ..select('select count(*) from sqlite_master');
  }

  /// Re-encrypts [database], unlocked with its current key, with
  /// [replacement]. SQLite3MultipleCiphers rewrites every page in one
  /// transaction.
  static void rekey(Database database, RecoveryKey replacement) {
    database.execute('pragma rekey = ${_sqlString(replacement.passphrase)}');
  }

  /// A drift executor for the database in [file], encrypted with [key] and
  /// run on a background isolate.
  ///
  /// The file is opened, and [unlock] runs, on the executor's first use; a
  /// key that does not open the file fails that first statement.
  static QueryExecutor executor(File file, RecoveryKey key) =>
      NativeDatabase.createInBackground(
        file,
        setup: (database) => unlock(database, key),
      );

  /// Whether [error], thrown while opening a file that has no rollback
  /// journal beside it, says the key does not open it. SQLite reports a
  /// wrong key exactly as a file that is not a database at all, so a file
  /// whose first page is damaged is recognized here as well. For a file a
  /// crash may have left with a journal, [isWrongKeyFor] answers.
  static bool isWrongKey(Object error) => switch (error) {
    SqliteException(:final resultCode) => resultCode == SqlError.SQLITE_NOTADB,
    DriftRemoteException(:final remoteCause) => isWrongKey(remoteCause),
    _ => false,
  };

  /// Whether [error], thrown while opening [file] with [key], says [key]
  /// does not open [file], with or without a rollback journal that a crash
  /// left beside it. As with [isWrongKey], a damaged first page is
  /// recognized here as well, in the file or in the journal's copy of it.
  ///
  /// SQLite plays a journal back before it checks the key, and with a key
  /// that does not open the file, the playback fails as damage. So for an
  /// [error] that says damage, [key] is checked against [file] alone,
  /// through a read-only connection that leaves the journal out and changes
  /// nothing. The check comes only once the open has failed: a crash can
  /// leave the first page half written, and only the playback, which the
  /// right key runs, makes it whole again. The check derives the page key,
  /// so it runs on another isolate.
  static Future<bool> isWrongKeyFor(
    File file,
    RecoveryKey key,
    Object error,
  ) async {
    if (isWrongKey(error)) return true;
    if (!isDamaged(error)) return false;
    final path = file.absolute.path;
    return Isolate.run(() => _refusedWithoutJournal(path, key));
  }

  /// Whether [key] does not open the database at [path] read without its
  /// rollback journal.
  static bool _refusedWithoutJournal(String path, RecoveryKey key) {
    final database = sqlite3.open(
      Uri.file(path).replace(query: 'immutable=1').toString(),
      uri: true,
      mode: OpenMode.readOnly,
    );
    try {
      unlock(database, key);
      return false;
    } on SqliteException catch (error) {
      return isWrongKey(error);
    } finally {
      database.close();
    }
  }

  /// Whether [error] says the file is damaged: a page failed its check or
  /// holds what SQLite cannot read. Unless [isWrongKeyFor] says the key
  /// does not open the file, that page is one after the first, which the
  /// key opens.
  static bool isDamaged(Object error) => switch (error) {
    SqliteException(:final resultCode) => resultCode == SqlError.SQLITE_CORRUPT,
    DriftRemoteException(:final remoteCause) => isDamaged(remoteCause),
    _ => false,
  };

  /// SQLite3MultipleCiphers answers `pragma cipher` with the cipher in use;
  /// plain SQLite does not know the pragma and returns no row.
  static void _requireCipher(Database database) {
    if (database.select('pragma cipher').isEmpty) {
      throw const EncryptionUnavailableException();
    }
  }

  static String _sqlString(String value) => "'${value.replaceAll("'", "''")}'";
}
