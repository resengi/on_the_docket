import 'dart:io';
import 'dart:math';

import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/security/database_vault.dart';
import 'package:docket/data/security/encrypted_database.dart';
import 'package:docket/data/security/old_planners.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/shared/utils/date_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/fake_recovery_key_store.dart';
import '../../support/planner_files.dart';

void main() {
  late Directory directory;
  late FakeRecoveryKeyStore store;
  late DatabaseVault vault;
  final random = Random(21);
  final otherKey = RecoveryKey.generate(random);

  setUp(() {
    directory = Directory.systemTemp.createTempSync('vault_');
    store = FakeRecoveryKeyStore();
    vault = DatabaseVault(directory: directory, keyStore: store);
  });

  tearDown(() => directory.deleteSync(recursive: true));

  Future<List<String>> notes(AppDatabase database) async => [
    for (final row
        in await database
            .customSelect('select content from day_notes order by content')
            .get())
      row.read<String>('content'),
  ];

  /// Creates the database with one note and closes it, returning its key.
  Future<RecoveryKey> createWithNote(String content) async {
    final opened = (await vault.open())!;
    await addNote(opened.database, content);
    await opened.database.close();
    return opened.key;
  }

  /// The notes in the database file at [path], read with [key].
  List<String> notesInFile(String path, RecoveryKey key) {
    final database = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      EncryptedDatabase.unlock(database, key);
      return [
        for (final row in database.select('select content from day_notes'))
          row['content'] as String,
      ];
    } finally {
      database.close();
    }
  }

  /// Re-encrypts the closed database from [current] to [otherKey], running
  /// [prepare] on the re-encrypted database.
  Future<void> replaceKey(
    RecoveryKey current, {
    Future<void> Function(AppDatabase replacement)? prepare,
  }) => vault.replaceKey(
    current: current,
    replacement: otherKey,
    prepare: prepare ?? (_) async {},
  );

  group('open', () {
    test('creates the database with a new key when there is no file', () async {
      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(store.deviceKey, opened.key);
      expect(vault.databaseFile.existsSync(), isTrue);
    });

    test('creates a new key even when the store holds one from an earlier '
        'install', () async {
      store.deviceKey = otherKey;

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, isNot(otherKey));
      expect(store.deviceKey, opened.key);
    });

    test('stores the key before creating the database', () async {
      store.refuseWrites = true;

      await expectLater(vault.open(), throwsA(isA<KeyStoreRefused>()));
      expect(vault.databaseFile.existsSync(), isFalse);
    });

    test('opens an existing database with the device key', () async {
      final key = await createWithNote('kept');

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, key);
      expect(await notes(opened.database), ['kept']);
    });

    test('opens with a synced copy when the device key is gone, and keeps '
        'it as the device key', () async {
      final key = await createWithNote('kept');
      store
        ..deviceKey = null
        ..syncedKeys.addAll([otherKey, key]);

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, key);
      expect(store.deviceKey, key);
    });

    test('opens with the pending key when the device key does not open '
        'the file, and makes it the device key', () async {
      final key = await createWithNote('kept');
      await replaceKey(key);
      store
        ..deviceKey = key
        ..pendingKey = otherKey;

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, otherKey);
      expect(store.deviceKey, otherKey);
      expect(store.pendingKey, isNull);
      expect(await notes(opened.database), ['kept']);
    });

    test('opens with the pending key when the device key does not open a '
        'file a crash left in the middle of a change, as it was before the '
        'change', () async {
      final key = await createWithNote('kept');
      interruptNotesRewrite(vault.databaseFile.path, key);
      store
        ..deviceKey = otherKey
        ..pendingKey = key;

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, key);
      expect(store.deviceKey, key);
      final kept = await notes(opened.database);
      expect(kept, contains('kept'));
      expect(kept, isNot(contains('uncommitted')));
    });

    test('clears a pending key once the device key opens the file', () async {
      final key = await createWithNote('kept');
      store.pendingKey = otherKey;

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, key);
      expect(store.deviceKey, key);
      expect(store.pendingKey, isNull);
    });

    test('still opens when the store refuses to update the keys', () async {
      final key = await createWithNote('kept');
      store
        ..deviceKey = null
        ..pendingKey = key
        ..refuseWrites = true;

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, key);
      expect(store.deviceKey, isNull);
      expect(store.pendingKey, key);
    });

    test('is locked when no stored key opens the file', () async {
      await createWithNote('kept');
      store
        ..deviceKey = otherKey
        ..syncedKeys.add(otherKey);

      expect(await vault.open(), isNull);
      expect(vault.databaseFile.existsSync(), isTrue);
    });

    test('ignores synced copies where the platform has none', () async {
      final key = await createWithNote('kept');
      store = FakeRecoveryKeyStore(syncedCopiesSupported: false);
      vault = DatabaseVault(directory: directory, keyStore: store);

      expect(await vault.open(), isNull);
      store.deviceKey = key;
      final opened = (await vault.open())!;
      await opened.database.close();
    });

    test(
      'throws, changing nothing, when the key store cannot be read',
      () async {
        final key = await createWithNote('kept');
        store.refuseReads = true;

        await expectLater(vault.open(), throwsA(isA<KeyStoreUnreadable>()));

        expect(store.deviceKey, key);
        expect(fileNames(directory), [DatabaseVault.databaseFileName]);
        expect(notesInFile(vault.databaseFile.path, key), ['kept']);
      },
    );

    test('reads the synced copies only when no key of the device opens the '
        'file', () async {
      await createWithNote('kept');
      store.refuseSyncedReads = true;

      final opened = (await vault.open())!;
      await opened.database.close();

      store.deviceKey = otherKey;
      await expectLater(vault.open(), throwsA(isA<KeyStoreUnreadable>()));
    });

    test('deletes a replacement an interruption left unfinished', () async {
      final key = await createWithNote('kept');
      File('${vault.databaseFile.path}.next').writeAsStringSync('partial');

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, key);
      expect(fileNames(directory), [DatabaseVault.databaseFileName]);
    });

    test(
      'deletes the copy an unfinished read of an old planner left',
      () async {
        final key = await createWithNote('kept');
        for (final suffix in ['', '-journal']) {
          File(
            '${directory.path}/${OldPlanners.readingCopyName}$suffix',
          ).writeAsStringSync('partial');
        }

        final opened = (await vault.open())!;
        addTearDown(opened.database.close);

        expect(opened.key, key);
        expect(fileNames(directory), [DatabaseVault.databaseFileName]);
      },
    );
  });

  group('openWith', () {
    test(
      'opens with the supplied key and keeps it as the device key',
      () async {
        final key = await createWithNote('kept');
        store
          ..deviceKey = null
          ..pendingKey = otherKey;

        final opened = (await vault.openWith(key))!;
        addTearDown(opened.database.close);

        expect(store.deviceKey, key);
        expect(store.pendingKey, isNull);
        expect(await notes(opened.database), ['kept']);
      },
    );

    test('returns null for a key that does not open the file', () async {
      final key = await createWithNote('kept');

      expect(await vault.openWith(otherKey), isNull);
      expect(store.deviceKey, key);
    });

    test('returns null for a key that does not open a file a crash left in '
        'the middle of a change, which its own key then opens as it was '
        'before the change', () async {
      final key = await createWithNote('kept');
      interruptNotesRewrite(vault.databaseFile.path, key);

      expect(await vault.openWith(otherKey), isNull);

      final opened = (await vault.openWith(key))!;
      addTearDown(opened.database.close);
      final kept = await notes(opened.database);
      expect(kept, contains('kept'));
      expect(kept, isNot(contains('uncommitted')));
    });

    test('throws, keeping nothing, when the store refuses the key', () async {
      final key = await createWithNote('kept');
      store
        ..deviceKey = null
        ..refuseWrites = true;

      await expectLater(vault.openWith(key), throwsA(isA<KeyStoreRefused>()));
      expect(store.deviceKey, isNull);
    });

    test('throws, creating nothing, when there is no database file', () async {
      await expectLater(
        vault.openWith(otherKey),
        throwsA(isA<PathNotFoundException>()),
      );
      expect(fileNames(directory), isEmpty);
    });
  });

  group('startOver', () {
    test('sets the database aside and puts an empty one with a new key in '
        'its place', () async {
      final oldKey = await createWithNote('kept');

      await vault.startOver();
      final newKey = store.pendingKey!;
      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(newKey, isNot(oldKey));
      expect(opened.key, newKey);
      expect(store.deviceKey, newKey);
      expect(store.pendingKey, isNull);
      expect(await notes(opened.database), isEmpty);

      final setAside = fileNames(
        directory,
      ).where((n) => n != DatabaseVault.databaseFileName);
      expect(setAside, hasLength(1));
      expect(
        setAside.single,
        matches(RegExp(r'^docket-set-aside-\d{14}Z\.sqlite$')),
      );
      expect(notesInFile('${directory.path}/${setAside.single}', oldKey), [
        'kept',
      ]);
    });

    test('numbers a set-aside name that is already taken', () async {
      AppDateUtils.now = () => DateTime.utc(2026, 12, 11, 9);
      addTearDown(() => AppDateUtils.now = DateTime.now);
      await createWithNote('first');
      await vault.startOver();
      await vault.startOver();

      expect(fileNames(directory), [
        'docket-set-aside-20261211090000Z-2.sqlite',
        'docket-set-aside-20261211090000Z.sqlite',
        DatabaseVault.databaseFileName,
      ]);
    });

    test('encrypts the empty database with a supplied key', () async {
      await createWithNote('kept');

      await vault.startOver(key: otherKey);
      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(opened.key, otherKey);
      expect(store.deviceKey, otherKey);
      expect(await notes(opened.database), isEmpty);
    });

    test('leaves the database in place when the store refuses the new '
        'key', () async {
      final key = await createWithNote('kept');
      store.refuseWrites = true;

      await expectLater(vault.startOver(), throwsA(isA<KeyStoreRefused>()));

      expect(fileNames(directory), [DatabaseVault.databaseFileName]);
      expect(notesInFile(vault.databaseFile.path, key), ['kept']);
      store.refuseWrites = false;
      final opened = (await vault.openWith(key))!;
      addTearDown(opened.database.close);
      expect(await notes(opened.database), ['kept']);
    });

    test('a launch after the database moved aside, before the empty one '
        'took its place, creates a new database', () async {
      await createWithNote('kept');
      await vault.databaseFile.rename(
        '${directory.path}/docket-set-aside-20261211090000Z.sqlite',
      );
      File('${vault.databaseFile.path}.next').writeAsStringSync('finished');

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);

      expect(await notes(opened.database), isEmpty);
      expect(fileNames(directory), [
        'docket-set-aside-20261211090000Z.sqlite',
        DatabaseVault.databaseFileName,
      ]);
    });
  });

  group('replaceKey', () {
    test('re-encrypts the database with the replacement key, which the next '
        'open makes the device key', () async {
      final key = await createWithNote('kept');

      await replaceKey(key);

      expect(store.pendingKey, otherKey);
      expect(fileNames(directory), [DatabaseVault.databaseFileName]);
      expect(notesInFile(vault.databaseFile.path, otherKey), ['kept']);

      final opened = (await vault.open())!;
      addTearDown(opened.database.close);
      expect(opened.key, otherKey);
      expect(store.deviceKey, otherKey);
      expect(store.pendingKey, isNull);
    });

    test(
      'leaves the database, the keys and no copy behind when it fails',
      () async {
        final key = await createWithNote('kept');
        final wrongCurrent = RecoveryKey.generate(random);

        await expectLater(replaceKey(wrongCurrent), throwsA(anything));

        expect(store.deviceKey, key);
        expect(store.pendingKey, isNull);
        expect(fileNames(directory), [DatabaseVault.databaseFileName]);
        expect(notesInFile(vault.databaseFile.path, key), ['kept']);
      },
    );

    test('stores the running key as the device key before the replacement '
        'takes the pending slot', () async {
      final key = await createWithNote('kept');
      // As after an opening with the pending key whose write as the device
      // key was refused.
      store
        ..deviceKey = null
        ..pendingKey = key
        ..writes.clear();

      await replaceKey(key);

      expect(store.writes, [
        (KeyStoreWrite.device, key),
        (KeyStoreWrite.pending, otherKey),
      ]);
    });

    test('leaves the database as it was when the store refuses the '
        'replacement', () async {
      final key = await createWithNote('kept');
      store.refuseWrites = true;

      await expectLater(replaceKey(key), throwsA(isA<KeyStoreRefused>()));

      expect(fileNames(directory), [DatabaseVault.databaseFileName]);
      expect(notesInFile(vault.databaseFile.path, key), ['kept']);
    });

    group('synced copies', () {
      final otherPlanner = RecoveryKey.generate(random);

      /// Creates the database with a synced copy of its key, beside the
      /// copy of another planner's key, returning its key.
      Future<RecoveryKey> createWithSyncedCopy() async {
        final key = await createWithNote('kept');
        store.syncedKeys.addAll([otherPlanner, key]);
        return key;
      }

      /// Expects the database and its device key as before a replacement
      /// from [key], with the [synced] copies.
      void expectAsBefore(
        RecoveryKey key, {
        required List<RecoveryKey> synced,
      }) {
        expect(fileNames(directory), [DatabaseVault.databaseFileName]);
        expect(notesInFile(vault.databaseFile.path, key), ['kept']);
        expect(store.deviceKey, key);
        expect(store.syncedKeys, unorderedEquals(synced));
      }

      test("the current key's copy moves to the replacement", () async {
        final key = await createWithSyncedCopy();

        await replaceKey(key);

        expect(store.syncedKeys, unorderedEquals([otherPlanner, otherKey]));
      });

      test('a key without a copy gives its replacement none', () async {
        final key = await createWithNote('kept');
        store.syncedKeys.add(otherPlanner);

        await replaceKey(key);

        expect(store.syncedKeys, [otherPlanner]);
      });

      test(
        'a copy the store refuses to remove stops the replacement',
        () async {
          final key = await createWithSyncedCopy();
          store.refusedWrites.add(KeyStoreWrite.removeSynced);

          await expectLater(replaceKey(key), throwsA(isA<KeyStoreRefused>()));

          // The replacement's copy stays as well, as its removal is refused
          // too: it opens nothing.
          expectAsBefore(key, synced: [otherPlanner, key, otherKey]);
        },
      );

      test(
        'a replacement that fails after the copy moved moves it back',
        () async {
          final key = await createWithSyncedCopy();
          store.refusedWrites.add(KeyStoreWrite.pending);

          await expectLater(replaceKey(key), throwsA(isA<KeyStoreRefused>()));

          expectAsBefore(key, synced: [otherPlanner, key]);
        },
      );

      test('copies the store cannot read stop the replacement', () async {
        final key = await createWithSyncedCopy();
        store.refuseSyncedReads = true;

        await expectLater(replaceKey(key), throwsA(isA<KeyStoreUnreadable>()));

        store.refuseSyncedReads = false;
        expectAsBefore(key, synced: [otherPlanner, key]);
      });
    });

    test('prepares the re-encrypted database before it takes the current '
        "one's place", () async {
      final key = await createWithNote('kept');

      await replaceKey(
        key,
        prepare: (replacement) async {
          expect(store.pendingKey, isNull);
          expect(notesInFile(vault.databaseFile.path, key), ['kept']);
          await addNote(replacement, 'prepared');
        },
      );

      expect(notesInFile(vault.databaseFile.path, otherKey)..sort(), [
        'kept',
        'prepared',
      ]);
    });

    test('leaves the database and the keys as they were when preparing '
        'fails', () async {
      final key = await createWithNote('kept');

      await expectLater(
        replaceKey(
          key,
          prepare: (_) async => throw const FileSystemException('full'),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(store.deviceKey, key);
      expect(store.pendingKey, isNull);
      expect(fileNames(directory), [DatabaseVault.databaseFileName]);
      expect(notesInFile(vault.databaseFile.path, key), ['kept']);
    });
  });
}
