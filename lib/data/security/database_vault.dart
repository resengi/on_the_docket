import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart';

import '../database/app_database.dart';
import 'database_files.dart';
import 'encrypted_database.dart';
import 'old_planners.dart';
import 'recovery_key.dart';
import 'recovery_key_store.dart';

/// The planner's database, open with the key that opened it.
final class OpenedVault {
  const OpenedVault({required this.database, required this.key});

  final AppDatabase database;
  final RecoveryKey key;
}

/// The keys the device's key store holds for the database.
typedef _StoredKeys = ({RecoveryKey? device, RecoveryKey? pending});

/// The planner's encrypted database file, and the keys that open it.
///
/// The file's presence is what tells a fresh install from an existing one:
/// uninstalling the app deletes the file, while the device key store can
/// outlive the app (the iOS Keychain does). So a missing file always means
/// a new database with a new key, whatever the key store still holds.
///
/// A database that replaces the current one, re-encrypted or empty, is
/// built beside it and moved into place only once complete, with the key
/// that opens it already stored. The vault never deletes a planner:
/// starting over sets the database aside among the [oldPlanners].
class DatabaseVault {
  DatabaseVault({required this.directory, required RecoveryKeyStore keyStore})
    : oldPlanners = OldPlanners(directory),
      _keyStore = keyStore;

  /// The planner's database file name in [directory].
  static const String databaseFileName = 'docket.sqlite';

  /// The directory holding the database: Application Support on Apple
  /// platforms, which device backups include.
  final Directory directory;

  /// The planners set aside for new ones, beside the database.
  final OldPlanners oldPlanners;

  final RecoveryKeyStore _keyStore;
  final Random _random = Random.secure();

  File get databaseFile => File('${directory.path}/$databaseFileName');

  /// The database being built to replace [databaseFile].
  File get _nextFile => File('${databaseFile.path}.next');

  /// Opens the database with the keys the device holds, or creates it with
  /// a new key when there is no database file.
  ///
  /// Tries the device key, then the pending key, which opens a database
  /// that has just replaced the previous one, then the synced copies, read
  /// only when neither opens it. The key that opens the database becomes
  /// the device key; when the key store refuses that write, the database
  /// opens all the same. Returns null when none opens it: the database is
  /// locked until the user supplies its recovery key.
  ///
  /// Throws [EncryptionUnavailableException] when the SQLite library cannot
  /// encrypt, and passes on any other failure, a key store that cannot be
  /// read among them.
  Future<OpenedVault?> open() async {
    EncryptedDatabase.requireEncryption();
    await directory.create(recursive: true);
    // A replacement an interruption left unfinished goes. The file it was
    // to replace is still the database; or, when that file had already
    // moved aside to start over, there is none and a new one is created.
    await DatabaseFiles.delete(_nextFile.path);
    await oldPlanners.discardReadingCopy();

    final stored = await _readStoredKeys();
    if (!databaseFile.existsSync()) {
      final key = RecoveryKey.generate(_random);
      // The key is stored before the database exists: no database is left
      // behind that no stored key opens.
      await _keepAsDeviceKey(key, stored);
      return OpenedVault(database: await _openAt(databaseFile, key), key: key);
    }

    final tried = <RecoveryKey>{};
    Future<OpenedVault?> openWithAny(Iterable<RecoveryKey> keys) async {
      for (final key in keys) {
        if (!tried.add(key)) continue;
        final database = await _tryOpen(key);
        if (database == null) continue;
        try {
          await _keepAsDeviceKey(key, stored);
        } on Exception {
          // The key is stored already, as the device or pending key or as
          // a synced copy, so the next launch finds it the same way.
          // [replaceKey] stores it as the device key before the new key
          // takes the pending slot.
        }
        return OpenedVault(database: database, key: key);
      }
      return null;
    }

    final opened = await openWithAny([?stored.device, ?stored.pending]);
    if (opened != null || !_keyStore.syncedCopiesSupported) return opened;
    return openWithAny(await _keyStore.readSyncedKeys());
  }

  /// Opens the database with [key], which the user supplied, and keeps it
  /// as the device key. Returns null when [key] does not open it.
  ///
  /// The key may be stored nowhere else, so the database is returned only
  /// once the key store holds it: when the store refuses, the database is
  /// closed and the refusal thrown. Throws a [PathNotFoundException] when
  /// there is no database file.
  Future<OpenedVault?> openWith(RecoveryKey key) async {
    final stored = await _readStoredKeys();
    final database = await _tryOpen(key);
    if (database == null) return null;
    try {
      await _keepAsDeviceKey(key, stored);
    } on Object {
      await database.close();
      rethrow;
    }
    return OpenedVault(database: database, key: key);
  }

  /// Sets the database aside among the [oldPlanners] and puts an empty one
  /// in its place, encrypted with [key], or with a new key when [key] is null.
  /// The new key is the pending key until [open] makes it the device key.
  ///
  /// When this throws, the database is as it was.
  Future<void> startOver({RecoveryKey? key}) async {
    final newKey = key ?? RecoveryKey.generate(_random);
    await _replaceDatabase(
      newKey,
      build: (next) async => (await _openAt(next, newKey)).close(),
    );
  }

  /// Re-encrypts the database, which must be closed, from [current] to
  /// [replacement], which is the pending key until [open] makes it the
  /// device key. [prepare] runs on the re-encrypted database, opened with
  /// [replacement], before it takes the current one's place.
  ///
  /// A synced copy of [current] moves to [replacement] before the swap: no
  /// synced copy of a key the planner no longer opens with is left behind.
  ///
  /// When this throws, for example because the storage is full or the key
  /// store refused, the database is as it was and [current] still opens
  /// it.
  Future<void> replaceKey({
    required RecoveryKey current,
    required RecoveryKey replacement,
    required Future<void> Function(AppDatabase replacement) prepare,
  }) => _replaceDatabase(
    replacement,
    build: (next) async {
      await databaseFile.copy(next.path);
      await Isolate.run(() => _rekeyFileAt(next.path, current, replacement));
      final database = await _openAt(next, replacement);
      try {
        await prepare(database);
      } finally {
        await database.close();
      }
    },
    current: current,
  );

  /// Builds the database that replaces the current one with [build], in
  /// [_nextFile], stores [key], which opens it, as the pending key, and
  /// moves it into place.
  ///
  /// With [current], the key that opens the current database and that
  /// [build] has opened it with, the new database replaces the current
  /// file. [current] is stored as the device key first, unless it is
  /// already: the pending slot may be the only place it is stored, after an
  /// opening whose write of the device key was refused, and [key] takes
  /// that slot. Then a synced copy of [current] moves to [key]. Without
  /// [current], the current file is set aside among the [oldPlanners].
  ///
  /// When this throws, the database is as it was.
  Future<void> _replaceDatabase(
    RecoveryKey key, {
    required Future<void> Function(File next) build,
    RecoveryKey? current,
  }) async {
    final next = _nextFile;
    var movedSyncedCopy = false;
    try {
      await DatabaseFiles.delete(next.path);
      await build(next);
      if (current != null) {
        if (await _keyStore.readDeviceKey() != current) {
          await _keyStore.writeDeviceKey(current);
        }
        movedSyncedCopy = await _moveSyncedCopy(from: current, to: key);
      }
      await _keyStore.writePendingKey(key);
      final setAside = current == null
          ? await oldPlanners.setAside(databaseFile.path)
          : null;
      try {
        // The finished database was closed, which leaves no companions.
        await next.rename(databaseFile.path);
      } on Object {
        if (setAside != null) {
          await DatabaseFiles.move(setAside, databaseFile.path);
        }
        rethrow;
      }
    } on Object {
      await DatabaseFiles.delete(next.path);
      if (movedSyncedCopy) await _moveSyncedCopyBack(from: key, to: current!);
      rethrow;
    }
  }

  /// Moves the synced copy of [from], when there is one, to [to], and says
  /// whether there was one. The copy of [to] is added before the copy of
  /// [from] goes, so that a key the user chose to keep a copy of is never
  /// without one.
  ///
  /// When the key store refuses, this throws with the copy of [from] in
  /// place.
  Future<bool> _moveSyncedCopy({
    required RecoveryKey from,
    required RecoveryKey to,
  }) async {
    if (!_keyStore.syncedCopiesSupported ||
        !(await _keyStore.readSyncedKeys()).contains(from)) {
      return false;
    }
    await _keyStore.addSyncedKey(to);
    try {
      await _keyStore.removeSyncedKey(from);
    } on Object {
      try {
        await _keyStore.removeSyncedKey(to);
      } on Exception {
        // Left behind: a copy of a key that opens nothing.
      }
      rethrow;
    }
    return true;
  }

  /// Gives [to] back the synced copy [_moveSyncedCopy] moved to [from],
  /// after the replacement failed. A failure here leaves [to] without a
  /// copy, which the recovery key page then shows; the replacement's
  /// failure is what is reported.
  Future<void> _moveSyncedCopyBack({
    required RecoveryKey from,
    required RecoveryKey to,
  }) async {
    try {
      await _keyStore.addSyncedKey(to);
      await _keyStore.removeSyncedKey(from);
    } on Exception {
      // [to] stays without a copy, or [from] keeps one that opens nothing.
    }
  }

  Future<_StoredKeys> _readStoredKeys() async => (
    device: await _keyStore.readDeviceKey(),
    pending: await _keyStore.readPendingKey(),
  );

  /// Makes [key], which opens the database, the device key, and deletes
  /// the pending key, which is no longer needed. [stored] is what the key
  /// store held, so what is in place already is not written again.
  Future<void> _keepAsDeviceKey(RecoveryKey key, _StoredKeys stored) async {
    if (key != stored.device) await _keyStore.writeDeviceKey(key);
    if (stored.pending != null) await _keyStore.deletePendingKey();
  }

  /// The database opened with [key], or null when [key] does not open it.
  /// Throws a [PathNotFoundException] when there is no database file:
  /// opening one never creates it.
  Future<AppDatabase?> _tryOpen(RecoveryKey key) async {
    if (!databaseFile.existsSync()) {
      throw PathNotFoundException(
        databaseFile.path,
        const OSError(),
        'There is no database file to open.',
      );
    }
    try {
      return await _openAt(databaseFile, key);
    } on Object catch (error) {
      if (await EncryptedDatabase.isWrongKeyFor(databaseFile, key, error)) {
        return null;
      }
      rethrow;
    }
  }

  /// The database in [file] opened with [key], and created when [file]
  /// does not exist. The executor's first statement unlocks the file, and
  /// creates the schema of a new one.
  static Future<AppDatabase> _openAt(File file, RecoveryKey key) async {
    final database = AppDatabase(EncryptedDatabase.executor(file, key));
    try {
      await database.customSelect('select count(*) from sqlite_master').get();
      return database;
    } on Object {
      await database.close();
      rethrow;
    }
  }

  static void _rekeyFileAt(
    String path,
    RecoveryKey current,
    RecoveryKey replacement,
  ) {
    final database = sqlite3.open(path);
    try {
      EncryptedDatabase.unlock(database, current);
      EncryptedDatabase.rekey(database, replacement);
    } finally {
      database.close();
    }
  }
}
