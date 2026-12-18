import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:docket/data/security/backup_container.dart';
import 'package:docket/data/security/encrypted_database.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/shared/services/backup_files.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/damaged_file.dart';

/// `test/fixtures/backup_v1.docketbackup` is a version-1 backup holding
/// `backup_v1.json`, encrypted with this key. It must keep opening: every
/// backup the app has written must open in every later version.
final _goldenKey = RecoveryKey.parse('HJEJ-9RFZ-P9HE-ZF32-QN7J-222X-A8FT');
const _goldenBackup = 'test/fixtures/backup_v1.docketbackup';
const _goldenDocument = 'test/fixtures/backup_v1.json';

Matcher _throwsProblem(BackupContainerProblem problem) => throwsA(
  isA<BackupContainerException>().having((e) => e.problem, 'problem', problem),
);

void main() {
  late Directory directory;
  final random = Random(31);
  final key = RecoveryKey.generate(random);
  final otherKey = RecoveryKey.generate(random);
  const document = '{"app":"docket","kind":"backup","note":"Dentist at 3"}';

  setUp(() => directory = Directory.systemTemp.createTempSync('backup_'));
  tearDown(() => directory.deleteSync(recursive: true));

  String pathFor(String name) => '${directory.path}/$name';

  /// Writes a database at [path] encrypted with [key], set up by [setUp].
  void writeDatabase(String path, void Function(Database database) setUp) {
    final database = sqlite3.open(path);
    try {
      EncryptedDatabase.unlock(database, key);
      setUp(database);
    } finally {
      database.close();
    }
  }

  test('reads back the document it wrote', () async {
    final path = pathFor('a.docketbackup');
    await BackupContainer.write(path, document, key);

    expect(await BackupContainer.read(path, key), document);
  });

  test('replaces a file already at the path', () async {
    final path = pathFor('a.docketbackup');
    await BackupContainer.write(path, 'older', otherKey);
    await BackupContainer.write(path, document, key);

    expect(await BackupContainer.read(path, key), document);
  });

  test('the file holds no plain text', () async {
    final path = pathFor('a.docketbackup');
    await BackupContainer.write(path, document, key);

    final text = latin1.decode(File(path).readAsBytesSync());
    expect(text, isNot(contains('SQLite format 3')));
    expect(text, isNot(contains('Dentist')));
    expect(text, isNot(contains('docket')));
  });

  test('another key does not open it', () async {
    final path = pathFor('a.docketbackup');
    await BackupContainer.write(path, document, key);

    await expectLater(
      BackupContainer.read(path, otherKey),
      _throwsProblem(BackupContainerProblem.wrongKeyOrDamaged),
    );
  });

  test('a file whose first page is damaged does not open', () async {
    final path = pathFor('a.docketbackup');
    await BackupContainer.write(path, document, key);
    final bytes = File(path).readAsBytesSync();
    for (var i = 100; i < 200; i++) {
      bytes[i] ^= 0xFF;
    }
    File(path).writeAsBytesSync(bytes);

    await expectLater(
      BackupContainer.read(path, key),
      _throwsProblem(BackupContainerProblem.wrongKeyOrDamaged),
    );
  });

  group('a file the key opens', () {
    /// A backup at [path] large enough to span several pages.
    Future<List<int>> writeLarge(String path) async {
      await BackupContainer.write(path, document * 1000, key);
      return File(path).readAsBytesSync();
    }

    test('damaged after its first page is reported damaged', () async {
      final path = pathFor('a.docketbackup');
      await writeLarge(path);
      damagePagesAfterFirst(File(path), key);

      await expectLater(
        BackupContainer.read(path, key),
        _throwsProblem(BackupContainerProblem.damaged),
      );
    });

    test('cut short is reported damaged', () async {
      final path = pathFor('a.docketbackup');
      final bytes = await writeLarge(path);
      File(path).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));

      await expectLater(
        BackupContainer.read(path, key),
        _throwsProblem(BackupContainerProblem.damaged),
      );
    });
  });

  test('a plain JSON file does not open', () async {
    final path = pathFor('plain.docketbackup');
    File(path).writeAsStringSync(document * 200);

    await expectLater(
      BackupContainer.read(path, key),
      _throwsProblem(BackupContainerProblem.wrongKeyOrDamaged),
    );
  });

  test('an encrypted database that is not a backup is rejected', () async {
    final path = pathFor('planner.docketbackup');
    writeDatabase(path, (database) {
      database.execute('create table notes (text text)');
    });

    await expectLater(
      BackupContainer.read(path, key),
      _throwsProblem(BackupContainerProblem.notABackup),
    );
  });

  test('a backup with more than one document is rejected', () async {
    final path = pathFor('a.docketbackup');
    await BackupContainer.write(path, document, key);
    writeDatabase(path, (database) {
      database.execute('insert into backup (document) values (?)', [document]);
    });

    await expectLater(
      BackupContainer.read(path, key),
      _throwsProblem(BackupContainerProblem.notABackup),
    );
  });

  test('a backup from a newer format is recognized', () async {
    final path = pathFor('a.docketbackup');
    await BackupContainer.write(path, document, key);
    writeDatabase(path, (database) {
      database.execute(
        'pragma user_version = ${BackupContainer.formatVersion + 1}',
      );
    });

    await expectLater(
      BackupContainer.read(path, key),
      _throwsProblem(BackupContainerProblem.newerFormat),
    );
  });

  group('openFullBackup', () {
    /// An encrypted backup holding the golden document, changed by
    /// [change].
    Future<PickedBackup> backupWith(
      void Function(Map<String, dynamic> document) change,
    ) async {
      final document =
          json.decode(File(_goldenDocument).readAsStringSync())
              as Map<String, dynamic>;
      change(document);
      final path = pathFor('changed.${BackupContainer.fileExtension}');
      await BackupContainer.write(path, json.encode(document), key);
      return PickedBackup(path);
    }

    Matcher refusedSaying(String text) => throwsA(
      isA<BackupFileException>().having(
        (e) => e.message,
        'message',
        contains(text),
      ),
    );

    test('refuses a backup in a version this app does not read', () async {
      final backup = await backupWith((d) => d['version'] = '2.0');

      await expectLater(
        backup.openFullBackup(key),
        refusedSaying('Unsupported document version "2.0"'),
      );
    });

    test('refuses a document that is not a full backup', () async {
      final backup = await backupWith((d) => d['kind'] = 'rangeImport');

      await expectLater(
        backup.openFullBackup(key),
        refusedSaying('Expected a "backup" document'),
      );
    });
  });

  test('the version-1 golden backup opens with its key as its full '
      'backup', () async {
    expect(
      await const PickedBackup(_goldenBackup).openFullBackup(_goldenKey),
      json.decode(File(_goldenDocument).readAsStringSync()),
    );
  });
}
