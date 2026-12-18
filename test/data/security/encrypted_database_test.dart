import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:docket/data/security/encrypted_database.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/damaged_file.dart';
import '../../support/planner_files.dart';

void main() {
  late Directory directory;
  final random = Random(11);
  final key = RecoveryKey.generate(random);
  final otherKey = RecoveryKey.generate(random);

  setUp(() => directory = Directory.systemTemp.createTempSync('encrypted_'));
  tearDown(() => directory.deleteSync(recursive: true));

  /// Creates a database at [path], encrypted with [key], holding [text].
  void writeDatabase(String path, RecoveryKey key, String text) {
    final database = sqlite3.open(path);
    try {
      EncryptedDatabase.unlock(database, key);
      database
        ..execute('create table notes (text text)')
        ..execute('insert into notes values (?)', [text]);
    } finally {
      database.close();
    }
  }

  Object? openError(String path, RecoveryKey key) {
    final database = sqlite3.open(path);
    try {
      EncryptedDatabase.unlock(database, key);
      return null;
    } on Object catch (error) {
      return error;
    } finally {
      database.close();
    }
  }

  test('the SQLite library in use can encrypt', () {
    expect(EncryptedDatabase.requireEncryption, returnsNormally);
  });

  test('the file holds no plain text', () {
    final path = '${directory.path}/notes.sqlite';
    const marker = 'A plain-text marker that must not appear in the file';
    writeDatabase(path, key, marker);

    final bytes = File(path).readAsBytesSync();
    expect(latin1.decode(bytes), isNot(contains('SQLite format 3')));
    expect(latin1.decode(bytes), isNot(contains(marker)));
    expect(latin1.decode(bytes), isNot(contains('create table notes')));
  });

  test('the key it was written with opens it', () {
    final path = '${directory.path}/notes.sqlite';
    writeDatabase(path, key, 'text');

    final database = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      EncryptedDatabase.unlock(database, key);
      expect(database.select('select text from notes').single['text'], 'text');
    } finally {
      database.close();
    }
  });

  group('isWrongKey', () {
    test('recognizes another key', () {
      final path = '${directory.path}/notes.sqlite';
      writeDatabase(path, key, 'text');

      expect(EncryptedDatabase.isWrongKey(openError(path, otherKey)!), isTrue);
    });

    test('recognizes a file that is not a database', () {
      final path = '${directory.path}/notes.json';
      File(path).writeAsStringSync('{"app": "docket"}' * 100);

      expect(EncryptedDatabase.isWrongKey(openError(path, key)!), isTrue);
    });

    test('does not mistake other errors for a wrong key', () {
      expect(EncryptedDatabase.isWrongKey(StateError('closed')), isFalse);
      expect(
        EncryptedDatabase.isWrongKey(
          SqliteException(extendedResultCode: 5, message: 'busy'),
        ),
        isFalse,
      );
    });
  });

  group('isWrongKeyFor', () {
    /// A file at [path] that a crash left in the middle of rewriting its
    /// notes, with the journal that undoes the rewrite beside it.
    String interruptedFile() {
      final path = '${directory.path}/notes.sqlite';
      writeDatabase(path, key, 'text' * 5000);
      interruptChange(path, key, "update notes set text = 'uncommitted'");
      return path;
    }

    test('recognizes another key on a file a crash left with its journal, '
        'changing neither file as it checks', () async {
      final path = interruptedFile();
      final error = openError(path, otherKey)!;
      final file = File(path).readAsBytesSync();
      final journal = File('$path-journal').readAsBytesSync();

      expect(EncryptedDatabase.isWrongKey(error), isFalse);
      expect(
        await EncryptedDatabase.isWrongKeyFor(File(path), otherKey, error),
        isTrue,
      );
      expect(File(path).readAsBytesSync(), file);
      expect(File('$path-journal').readAsBytesSync(), journal);
      expect(openError(path, key), isNull);
    });

    test('recognizes damage in a file the key opens, when the journal a '
        'crash left fails its check', () async {
      final path = interruptedFile();
      // The first page in the journal, past its header, with a byte that
      // SQLite's own checksum of the page leaves out.
      final journal = File('$path-journal');
      final bytes = journal.readAsBytesSync();
      final header = ByteData.sublistView(bytes);
      bytes[header.getUint32(20) + 4 + 1] ^= 0xff;
      journal.writeAsBytesSync(bytes);
      final error = openError(path, key)!;

      expect(EncryptedDatabase.isDamaged(error), isTrue);
      expect(
        await EncryptedDatabase.isWrongKeyFor(File(path), key, error),
        isFalse,
      );
    });

    test('recognizes another key on a file without a journal', () async {
      final path = '${directory.path}/notes.sqlite';
      writeDatabase(path, key, 'text');

      expect(
        await EncryptedDatabase.isWrongKeyFor(
          File(path),
          otherKey,
          openError(path, otherKey)!,
        ),
        isTrue,
      );
    });
  });

  group('isDamaged', () {
    test('recognizes a page after the first that fails its check', () {
      final path = '${directory.path}/notes.sqlite';
      writeDatabase(path, key, 'text' * 5000);
      damagePagesAfterFirst(File(path), key);

      final database = sqlite3.open(path);
      addTearDown(database.close);
      Object? error;
      try {
        EncryptedDatabase.unlock(database, key);
        database.select('select text from notes');
      } on SqliteException catch (e) {
        error = e;
      }

      expect(error, isNotNull);
      expect(EncryptedDatabase.isDamaged(error!), isTrue);
      expect(EncryptedDatabase.isWrongKey(error), isFalse);
    });

    test('does not mistake a wrong key for damage', () {
      final path = '${directory.path}/notes.sqlite';
      writeDatabase(path, key, 'text');

      expect(EncryptedDatabase.isDamaged(openError(path, otherKey)!), isFalse);
    });
  });

  test('rekey re-encrypts the file with the replacement key', () {
    final path = '${directory.path}/notes.sqlite';
    writeDatabase(path, key, 'text');

    final database = sqlite3.open(path);
    try {
      EncryptedDatabase.unlock(database, key);
      EncryptedDatabase.rekey(database, otherKey);
    } finally {
      database.close();
    }

    expect(openError(path, otherKey), isNull);
    expect(EncryptedDatabase.isWrongKey(openError(path, key)!), isTrue);
  });
}
