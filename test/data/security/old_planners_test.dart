import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:docket/data/security/database_files.dart';
import 'package:docket/data/security/database_vault.dart';
import 'package:docket/data/security/old_planners.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/data/services/docket_import_export_service.dart';
import 'package:docket/shared/utils/date_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/damaged_file.dart';
import '../../support/fake_recovery_key_store.dart';
import '../../support/planner_files.dart';

void main() {
  late Directory directory;
  late DatabaseVault vault;
  late OldPlanners oldPlanners;
  late List<FlutterErrorDetails> reported;
  final random = Random(34);
  final otherKey = RecoveryKey.generate(random);

  setUp(() {
    directory = Directory.systemTemp.createTempSync('old_planners_');
    vault = DatabaseVault(
      directory: directory,
      keyStore: FakeRecoveryKeyStore(),
    );
    oldPlanners = vault.oldPlanners;
    reported = [];
    final onError = FlutterError.onError;
    FlutterError.onError = reported.add;
    addTearDown(() => FlutterError.onError = onError);
  });

  tearDown(() {
    AppDateUtils.now = DateTime.now;
    directory.deleteSync(recursive: true);
  });

  /// Fills the planner with a day note [note] and sets it aside at [at],
  /// returning the key that opens it.
  Future<RecoveryKey> setAsideWithNote(String note, DateTime at) async {
    final opened = (await vault.open())!;
    await addNote(opened.database, note);
    await opened.database.close();
    AppDateUtils.now = () => at;
    await vault.startOver();
    return opened.key;
  }

  List<String> notesIn(String document) => [
    for (final note in (json.decode(document) as Map)['dayNotes'] as List)
      (note as Map)['content'] as String,
  ];

  String nameOf(OldPlanner planner) => File(planner.path).uri.pathSegments.last;

  /// The bytes of each file of the database at [path] that exists.
  Map<String, List<int>> filesOf(String path) => {
    for (final file in DatabaseFiles.at(path))
      if (file.existsSync()) file.path: file.readAsBytesSync(),
  };

  /// Runs [body] with the deletion of the copy an old planner is read from
  /// refused.
  Future<T> refusingCopyDelete<T>(Future<T> Function() body) =>
      IOOverrides.runWithIOOverrides(
        body,
        _FileHooks(
          undeletable: '${directory.path}/${OldPlanners.readingCopyName}',
        ),
      );

  Matcher throwsProblem(OldPlannerProblem problem) => throwsA(
    isA<OldPlannerException>().having((e) => e.problem, 'problem', problem),
  );

  group('list', () {
    test('lists the old planners, the most recently set aside first', () async {
      await setAsideWithNote('first', DateTime.utc(2026, 12, 1, 9));
      await setAsideWithNote('second', DateTime.utc(2026, 12, 5, 18, 30));
      await setAsideWithNote('third', DateTime.utc(2026, 12, 5, 18, 30));

      final planners = await oldPlanners.list();

      expect(planners.map(nameOf), [
        'docket-set-aside-20261205183000Z-2.sqlite',
        'docket-set-aside-20261205183000Z.sqlite',
        'docket-set-aside-20261201090000Z.sqlite',
      ]);
      expect(planners.map((p) => p.setAsideAt), [
        DateTime.utc(2026, 12, 5, 18, 30).toLocal(),
        DateTime.utc(2026, 12, 5, 18, 30).toLocal(),
        DateTime.utc(2026, 12, 1, 9).toLocal(),
      ]);
    });

    test('names an old planner for when it was set aside in UTC, and gives '
        'that time in local time', () async {
      final at = DateTime.utc(2026, 7, 1, 9, 15, 30).toLocal();
      await setAsideWithNote('kept', at);

      final planner = (await oldPlanners.list()).single;

      expect(nameOf(planner), 'docket-set-aside-20260701091530Z.sqlite');
      expect(planner.setAsideAt, at);
    });

    test('leaves out the planner itself and files that are not old '
        'planners', () async {
      await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      for (final name in [
        'docket-set-aside-20261201090000Z.sqlite-journal',
        OldPlanners.readingCopyName,
        'docket-set-aside-2026.sqlite',
        'docket-set-aside-20261201090000.sqlite',
        'docket-set-aside-20261201090000Z-${'9' * 30}.sqlite',
        'notes.txt',
      ]) {
        File('${directory.path}/$name').writeAsStringSync('');
      }

      expect((await oldPlanners.list()).map(nameOf), [
        'docket-set-aside-20261201090000Z.sqlite',
      ]);
    });

    test('is empty before the directory exists', () async {
      final none = OldPlanners(Directory('${directory.path}/none'));

      expect(await none.list(), isEmpty);
    });
  });

  group('setAside', () {
    test('moves a planner a crash left in the middle of a change aside with '
        'its journal, so it reads as it was before the change', () async {
      final opened = (await vault.open())!;
      await addNote(opened.database, 'kept');
      await opened.database.close();
      interruptNotesRewrite(vault.databaseFile.path, opened.key);
      AppDateUtils.now = () => DateTime.utc(2026, 12, 1, 9);

      await oldPlanners.setAside(vault.databaseFile.path);

      expect(fileNames(directory), [
        'docket-set-aside-20261201090000Z.sqlite',
        'docket-set-aside-20261201090000Z.sqlite-journal',
      ]);
      final planner = (await oldPlanners.list()).single;
      final notes = notesIn(await oldPlanners.readBackup(planner, opened.key));
      expect(notes, contains('kept'));
      expect(notes, isNot(contains('uncommitted')));
    });
  });

  group('readBackup', () {
    test("reads an old planner's data with its key as a full backup, "
        'leaving its file as it was', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;
      final before = File(planner.path).readAsBytesSync();

      final document = await oldPlanners.readBackup(planner, key);

      expect(
        DocketImportExportService.kindOf(
          json.decode(document) as Map<String, dynamic>,
        ),
        DocketImportExportService.kindBackup,
      );
      expect(notesIn(document), ['kept']);
      expect(File(planner.path).readAsBytesSync(), before);
      expect(fileNames(directory), [
        nameOf(planner),
        DatabaseVault.databaseFileName,
      ]);
    });

    test('refuses a key that does not open the planner, leaving its file '
        'as it was', () async {
      await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;
      final before = File(planner.path).readAsBytesSync();

      await expectLater(
        oldPlanners.readBackup(planner, otherKey),
        throwsProblem(OldPlannerProblem.wrongKeyOrDamaged),
      );

      expect(File(planner.path).readAsBytesSync(), before);
      expect(fileNames(directory), [
        nameOf(planner),
        DatabaseVault.databaseFileName,
      ]);
    });

    test('reports a planner damaged after its first page', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;
      damagePagesAfterFirst(File(planner.path), key);

      await expectLater(
        oldPlanners.readBackup(planner, key),
        throwsProblem(OldPlannerProblem.damaged),
      );

      expect(fileNames(directory), [
        nameOf(planner),
        DatabaseVault.databaseFileName,
      ]);
    });

    test('throws, creating nothing, when the planner is gone', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;
      File(planner.path).deleteSync();

      await expectLater(
        oldPlanners.readBackup(planner, key),
        throwsA(isA<PathNotFoundException>()),
      );

      expect(fileNames(directory), [DatabaseVault.databaseFileName]);
    });

    test('reads a planner a crash left in the middle of a change as it was '
        'before the change, leaving its files as they were', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;
      interruptNotesRewrite(planner.path, key);
      final before = filesOf(planner.path);
      expect(before.keys, contains('${planner.path}-journal'));

      final notes = notesIn(await oldPlanners.readBackup(planner, key));

      expect(notes, contains('kept'));
      expect(notes, isNot(contains('uncommitted')));
      expect(filesOf(planner.path), before);
    });

    test('refuses a key that does not open a planner a crash left in the '
        'middle of a change, which its own key then reads', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;
      interruptNotesRewrite(planner.path, key);

      await expectLater(
        oldPlanners.readBackup(planner, otherKey),
        throwsProblem(OldPlannerProblem.wrongKeyOrDamaged),
      );

      final notes = notesIn(await oldPlanners.readBackup(planner, key));
      expect(notes, contains('kept'));
      expect(notes, isNot(contains('uncommitted')));
    });

    test('keeps the copy it reads when the vault opens during the '
        'read', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;
      final pause = _FileHooks(pausedCopy: planner.path);

      final read = IOOverrides.runWithIOOverrides(
        () => oldPlanners.readBackup(planner, key),
        pause,
      );
      await pause.copied.future;
      await (await vault.open())!.database.close();
      pause.resume.complete();

      expect(notesIn(await read), ['kept']);
    });

    test('gives what it read when its copy cannot be deleted afterwards, '
        'and reports the failure', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;

      final document = await refusingCopyDelete(
        () => oldPlanners.readBackup(planner, key),
      );

      expect(notesIn(document), ['kept']);
      expect(reported.single.exception, isA<FileSystemException>());
      expect(fileNames(directory), contains(OldPlanners.readingCopyName));
    });

    test('reads one planner at a time', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;

      final first = oldPlanners.readBackup(planner, key);
      await expectLater(oldPlanners.readBackup(planner, key), throwsStateError);

      expect(notesIn(await first), ['kept']);
    });
  });

  group('delete', () {
    test('deletes one old planner with its companions, and nothing '
        'else', () async {
      await setAsideWithNote('first', DateTime.utc(2026, 12, 1, 9));
      await setAsideWithNote('second', DateTime.utc(2026, 12, 5, 9));
      final [second, first] = await oldPlanners.list();
      File('${first.path}-journal').writeAsStringSync('');

      await oldPlanners.delete(first);

      expect(await oldPlanners.list(), [second]);
      expect(fileNames(directory), [
        nameOf(second),
        DatabaseVault.databaseFileName,
      ]);
    });

    test('deletes the copy a read left with an old planner', () async {
      final key = await setAsideWithNote('first', DateTime.utc(2026, 12, 1, 9));
      await setAsideWithNote('second', DateTime.utc(2026, 12, 5, 9));
      final [second, first] = await oldPlanners.list();
      await refusingCopyDelete(() => oldPlanners.readBackup(first, key));

      await oldPlanners.delete(first);

      expect(fileNames(directory), [
        nameOf(second),
        DatabaseVault.databaseFileName,
      ]);
    });

    test('keeps an old planner when the copy a read left cannot be '
        'deleted', () async {
      final key = await setAsideWithNote('kept', DateTime.utc(2026, 12, 1, 9));
      final planner = (await oldPlanners.list()).single;
      await refusingCopyDelete(() => oldPlanners.readBackup(planner, key));

      await expectLater(
        refusingCopyDelete(() => oldPlanners.delete(planner)),
        throwsA(isA<FileSystemException>()),
      );

      expect(await oldPlanners.list(), [planner]);
    });

    test("deletes every old planner, keeping the planner's database", () async {
      await setAsideWithNote('first', DateTime.utc(2026, 12, 1, 9));
      await setAsideWithNote('second', DateTime.utc(2026, 12, 5, 9));

      await oldPlanners.deleteAll();

      expect(fileNames(directory), [DatabaseVault.databaseFileName]);
    });

    test('deletes every old planner and the copy a read left', () async {
      final key = await setAsideWithNote('first', DateTime.utc(2026, 12, 1, 9));
      await setAsideWithNote('second', DateTime.utc(2026, 12, 5, 9));
      final planner = (await oldPlanners.list()).last;
      await refusingCopyDelete(() => oldPlanners.readBackup(planner, key));

      await oldPlanners.deleteAll();

      expect(fileNames(directory), [DatabaseVault.databaseFileName]);
    });

    test('deletes every old planner when the copy a read left cannot be '
        'deleted, then throws', () async {
      final key = await setAsideWithNote('first', DateTime.utc(2026, 12, 1, 9));
      await setAsideWithNote('second', DateTime.utc(2026, 12, 5, 9));
      final planner = (await oldPlanners.list()).last;
      await refusingCopyDelete(() => oldPlanners.readBackup(planner, key));

      await expectLater(
        refusingCopyDelete(oldPlanners.deleteAll),
        throwsA(isA<FileSystemException>()),
      );

      expect(fileNames(directory), [
        OldPlanners.readingCopyName,
        DatabaseVault.databaseFileName,
      ]);
    });

    test('deletes every old planner it can when one cannot be deleted, '
        'then throws, keeping that one listed', () async {
      await setAsideWithNote('first', DateTime.utc(2026, 12, 1, 9));
      await setAsideWithNote('second', DateTime.utc(2026, 12, 5, 9));
      await setAsideWithNote('third', DateTime.utc(2026, 12, 9, 9));
      final [_, second, _] = await oldPlanners.list();
      final refused = File('${second.path}-journal')..writeAsStringSync('');

      await expectLater(
        IOOverrides.runWithIOOverrides(
          oldPlanners.deleteAll,
          _FileHooks(undeletable: refused.path),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(await oldPlanners.list(), [second]);
      expect(fileNames(directory), [
        nameOf(second),
        '${nameOf(second)}-journal',
        DatabaseVault.databaseFileName,
      ]);
    });
  });
}

/// File access as dart:io gives it, but the deletion of the file at
/// [undeletable] is refused, and a copy of the file at [pausedCopy] waits,
/// once it is made, until [resume] completes; [copied] completes when it
/// is made.
final class _FileHooks extends IOOverrides {
  _FileHooks({this.undeletable, this.pausedCopy});

  final String? undeletable;
  final String? pausedCopy;
  final copied = Completer<void>();
  final resume = Completer<void>();

  @override
  File createFile(String path) => path == undeletable || path == pausedCopy
      ? _HookedFile(super.createFile(path), this)
      : super.createFile(path);
}

/// A file as its [_FileHooks] say. Only what reading and deleting old
/// planners use is implemented.
class _HookedFile implements File {
  _HookedFile(this._file, this._hooks);

  final File _file;
  final _FileHooks _hooks;

  @override
  String get path => _file.path;

  @override
  Uri get uri => _file.uri;

  @override
  File get absolute => _file.absolute;

  @override
  bool existsSync() => _file.existsSync();

  @override
  Future<File> copy(String newPath) async {
    final copy = await _file.copy(newPath);
    if (path == _hooks.pausedCopy) {
      _hooks.copied.complete();
      await _hooks.resume.future;
    }
    return copy;
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    if (path == _hooks.undeletable) {
      throw FileSystemException('Deletion refused', path);
    }
    return _file.delete(recursive: recursive);
  }

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('$invocation');
}
