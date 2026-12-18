import 'dart:math';

import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/models/user_settings.dart';
import 'package:docket/data/repositories/settings_repository.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/data/security/recovery_key_controller.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_recovery_key_store.dart';
import '../../support/refused_writes.dart';

void main() {
  final key = RecoveryKey.generate(Random(5));
  final otherPlanner = RecoveryKey.generate(Random(6));
  late AppDatabase database;
  late SettingsRepository settings;
  late FakeRecoveryKeyStore store;
  late RecoveryKeyController controller;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    settings = await SettingsRepository.create(database);
    store = FakeRecoveryKeyStore();
    controller = RecoveryKeyController(
      key: key,
      store: store,
      settings: settings,
      replace: () async {},
    );
  });

  tearDown(() async {
    settings.dispose();
    await database.close();
  });

  test('confirming the key is saved records it', () async {
    expect(await controller.confirmSaved(), isTrue);
    expect(controller.status, RecoveryKeyStatus.saved);
  });

  test('keeping a synced copy adds it', () async {
    expect(await controller.setSyncedCopy(keep: true), isTrue);
    expect(store.syncedKeys, [key]);
    expect(await controller.hasSyncedCopy(), isTrue);
  });

  test("dropping the synced copy removes the key's copies and no "
      'other', () async {
    store.syncedKeys.addAll([key, otherPlanner, key]);

    expect(await controller.setSyncedCopy(keep: false), isTrue);
    expect(store.syncedKeys, [otherPlanner]);
    expect(await controller.hasSyncedCopy(), isFalse);
  });

  test('a refused change leaves the copies as they were', () async {
    store.syncedKeys.add(key);
    store.refuseWrites = true;

    expect(await controller.setSyncedCopy(keep: false), isFalse);
    expect(store.syncedKeys, [key]);
  });

  test('the copy is read from the store, as another device left it', () async {
    store.syncedKeys.add(key);
    expect(await controller.hasSyncedCopy(), isTrue);

    store.syncedKeys.clear();
    expect(await controller.hasSyncedCopy(), isFalse);
  });

  test('a store that cannot be read throws rather than answering', () async {
    store.refuseSyncedReads = true;

    await expectLater(
      controller.hasSyncedCopy(),
      throwsA(isA<KeyStoreUnreadable>()),
    );
  });

  test(
    'a new key, once shown, is not saved until the user confirms it',
    () async {
      expect(controller.status, RecoveryKeyStatus.newKeyNotShown);

      expect(await controller.markShown(), isTrue);
      expect(controller.status, RecoveryKeyStatus.notSaved);

      expect(await controller.confirmSaved(), isTrue);
      expect(await controller.markShown(), isTrue);
      expect(controller.status, RecoveryKeyStatus.saved);
    },
  );

  test('a replacement key, once shown, is not saved', () async {
    await settings.saveSettings(
      settings.currentSettings.copyWith(
        recoveryKeyStatus: RecoveryKeyStatus.replacementNotShown,
      ),
    );

    expect(await controller.markShown(), isTrue);
    expect(controller.status, RecoveryKeyStatus.notSaved);
  });

  test('a key status the settings refuse stays as it was', () async {
    await refuseTableWrites(
      database,
      database.userSettingsTable,
      TableWrite.update,
    );

    expect(await controller.markShown(), isFalse);
    expect(await controller.confirmSaved(), isFalse);
    expect(controller.status, RecoveryKeyStatus.newKeyNotShown);
  });
}
