import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../../shared/utils/date_utils.dart';
import '../database/app_database.dart';
import '../services/docket_import_export_service.dart';
import '../services/storage_service.dart';
import 'database_files.dart';
import 'encrypted_database.dart';
import 'recovery_key.dart';

/// A planner set aside for a new one: its database file, still encrypted
/// with the key it had.
final class OldPlanner {
  const OldPlanner._({required this.path, required this.setAsideAt});

  /// The database file.
  final String path;

  /// When the planner was set aside, by the phone's clock.
  final DateTime setAsideAt;

  @override
  bool operator ==(Object other) => other is OldPlanner && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

/// Why an old planner could not be read.
enum OldPlannerProblem {
  /// The key does not open the planner, or its first page is damaged:
  /// SQLite cannot tell the two apart.
  wrongKeyOrDamaged,

  /// The key opens the planner, but a later part of it is damaged.
  damaged,
}

/// An old planner that could not be read.
class OldPlannerException implements Exception {
  const OldPlannerException(this.problem);

  final OldPlannerProblem problem;

  @override
  String toString() => 'OldPlannerException(${problem.name})';
}

/// The planners set aside beside the planner's database, when the user
/// starts over or restores a backup in its place on the screen shown when
/// the planner can't be opened.
///
/// An old planner keeps its file until the user removes it after bringing
/// its data back, deletes it, or resets all data.
class OldPlanners {
  OldPlanners(this._directory);

  /// The directory holding the planner's database and the old planners.
  final Directory _directory;

  static const String _prefix = 'docket-set-aside-';

  /// The time a planner is set aside, in its name: UTC, marked with a Z.
  static final DateFormat _stamp = DateFormat("yyyyMMddHHmmss'Z'", 'en_US');

  /// An old planner's file name: the time it was set aside, then a number
  /// when that name was taken. The number has at most nine digits, so it
  /// reads as an int on every platform.
  static final RegExp _name = RegExp(
    '^$_prefix(\\d{4})(\\d{2})(\\d{2})(\\d{2})(\\d{2})(\\d{2})Z'
    r'(?:-(\d{1,9}))?\.sqlite$',
  );

  /// Whether [readBackup] is running; see there.
  bool _reading = false;

  /// The file name of the copy [readBackup] reads, beside the old
  /// planners.
  static const String readingCopyName = 'docket-old-planner-copy.sqlite';

  String get _readingCopy => '${_directory.path}/$readingCopyName';

  /// Moves the database file at [path], with its companions, aside as an
  /// old planner named `docket-set-aside-<UTC date and time>Z.sqlite`,
  /// numbered when that name is taken. Returns the old planner's path.
  Future<String> setAside(String path) async {
    final stamp = _stamp.format(AppDateUtils.now().toUtc());
    var base = '${_directory.path}/$_prefix$stamp';
    for (var n = 2; DatabaseFiles.anyExists('$base.sqlite'); n++) {
      base = '${_directory.path}/$_prefix$stamp-$n';
    }
    final target = '$base.sqlite';
    await DatabaseFiles.move(path, target);
    return target;
  }

  /// The old planners, the most recently set aside first.
  Future<List<OldPlanner>> list() async {
    if (!_directory.existsSync()) return const [];
    final found = <({OldPlanner planner, int number})>[];
    await for (final entity in _directory.list()) {
      if (entity is! File) continue;
      final match = _name.firstMatch(entity.uri.pathSegments.last);
      if (match == null) continue;
      int part(int group) => int.parse(match[group]!);
      found.add((
        planner: OldPlanner._(
          path: entity.path,
          setAsideAt: DateTime.utc(
            part(1),
            part(2),
            part(3),
            part(4),
            part(5),
            part(6),
          ).toLocal(),
        ),
        number: int.parse(match[7] ?? '1'),
      ));
    }
    found.sort((a, b) {
      final byTime = b.planner.setAsideAt.compareTo(a.planner.setAsideAt);
      return byTime != 0 ? byTime : b.number.compareTo(a.number);
    });
    return [for (final f in found) f.planner];
  }

  /// The full backup document of [planner], read with [key]: the document
  /// an export of that planner makes, for the change review that brings
  /// its data back.
  ///
  /// The planner is read from a copy, which opening brings up to this
  /// version's schema, so the planner's own file never changes, whatever
  /// the outcome. One planner is read at a time: a [StateError] says a
  /// read started while another was running.
  ///
  /// Throws [OldPlannerException] when [key] does not open the planner or
  /// it is damaged, and a [PathNotFoundException] when its file is gone.
  Future<String> readBackup(OldPlanner planner, RecoveryKey key) async {
    if (_reading) throw StateError('An old planner is being read already.');
    _reading = true;
    try {
      await DatabaseFiles.copy(planner.path, _readingCopy);
      return await _export(File(_readingCopy), key);
    } finally {
      try {
        await DatabaseFiles.delete(_readingCopy);
      } on FileSystemException catch (error, stack) {
        // The read's outcome stands. Deleting an old planner, resetting all
        // data, the next read and the next launch delete the copy too.
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'old planners',
            context: ErrorDescription(
              'while deleting the copy of an old planner',
            ),
          ),
        );
      }
      _reading = false;
    }
  }

  /// Deletes [planner], with its companions, and any copy of an old planner
  /// a read left, so no copy outlives it. The copy goes first: when it
  /// can't be deleted, the planner is kept.
  Future<void> delete(OldPlanner planner) async {
    await discardReadingCopy();
    await DatabaseFiles.delete(planner.path);
  }

  /// Deletes every old planner, and any copy of one a read left. One that
  /// can't be deleted doesn't stop the rest; the first failure is thrown
  /// once they have all been tried.
  Future<void> deleteAll() async {
    final deletions = [
      discardReadingCopy,
      for (final planner in await list())
        () => DatabaseFiles.delete(planner.path),
    ];
    FileSystemException? failure;
    for (final deletion in deletions) {
      try {
        await deletion();
      } on FileSystemException catch (error) {
        failure ??= error;
      }
    }
    if (failure != null) throw failure;
  }

  /// Deletes any copy a read left: one the app stopped in, or one whose
  /// delete failed. While a read runs, the copy is that read's and stays.
  Future<void> discardReadingCopy() async {
    if (!_reading) await DatabaseFiles.delete(_readingCopy);
  }

  /// The full backup document of the planner in [file], read with [key].
  static Future<String> _export(File file, RecoveryKey key) async {
    try {
      return await _exportOpen(file, key);
    } on Object catch (error) {
      if (await EncryptedDatabase.isWrongKeyFor(file, key, error)) {
        throw const OldPlannerException(OldPlannerProblem.wrongKeyOrDamaged);
      }
      if (EncryptedDatabase.isDamaged(error)) {
        throw const OldPlannerException(OldPlannerProblem.damaged);
      }
      rethrow;
    }
  }

  /// [_export]'s document, read while the planner in [file] is open with
  /// [key]; it is closed again whatever the outcome.
  static Future<String> _exportOpen(File file, RecoveryKey key) async {
    final database = AppDatabase(EncryptedDatabase.executor(file, key));
    try {
      return await DocketImportExportService(
        storage: StorageService(db: database),
      ).exportAsJson();
    } finally {
      await database.close();
    }
  }
}
