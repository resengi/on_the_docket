import 'dart:math';

import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/data/security/recovery_key_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.resengi.docket/key-store');

  final random = Random(41);
  final key = RecoveryKey.generate(random);
  final otherKey = RecoveryKey.generate(random);
  late SecureRecoveryKeyStore store;

  /// The native side's this-device-only and synced items, by name.
  final deviceItems = <String, String>{};
  final syncedItems = <String, String>{};

  /// The calls the native side received.
  final calls = <MethodCall>[];

  setUp(() {
    deviceItems.clear();
    syncedItems.clear();
    calls.clear();
    store = SecureRecoveryKeyStore();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      final arguments = call.arguments as Map<Object?, Object?>?;
      final item = arguments?['item'] as String?;
      final value = arguments?['value'] as String?;
      switch (call.method) {
        case 'read':
          return deviceItems[item];
        case 'write':
          deviceItems[item!] = value!;
        case 'delete':
          deviceItems.remove(item);
        case 'readSynced':
          return Map.of(syncedItems);
        case 'writeSynced':
          syncedItems[item!] = value!;
        case 'deleteSynced':
          syncedItems.remove(item);
        default:
          throw MissingPluginException(call.method);
      }
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('keeps the device key and the pending key apart', () async {
    await store.writeDeviceKey(key);
    await store.writePendingKey(otherKey);

    expect(await store.readDeviceKey(), key);
    expect(await store.readPendingKey(), otherKey);

    await store.deletePendingKey();
    expect(await store.readPendingKey(), isNull);
    expect(await store.readDeviceKey(), key);
  });

  test(
    'sends each item to the native side by name, as its passphrase',
    () async {
      await store.writeDeviceKey(key);
      await store.readPendingKey();
      await store.deletePendingKey();

      expect(calls.map((call) => call.method), ['write', 'read', 'delete']);
      expect(calls.map((call) => call.arguments), [
        {'item': 'device', 'value': key.passphrase},
        {'item': 'pending'},
        {'item': 'pending'},
      ]);
    },
  );

  test('reads nothing when nothing is stored', () async {
    expect(await store.readDeviceKey(), isNull);
    expect(await store.readPendingKey(), isNull);
  });

  test('reads a stored value that is not a valid key as no key', () async {
    deviceItems['device'] = 'not a key';

    expect(await store.readDeviceKey(), isNull);
  });

  test('a read the native side refuses throws', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'keychain'),
    );

    await expectLater(store.readDeviceKey(), throwsA(isA<PlatformException>()));
  });

  group('on iOS', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);

    test('keeps one synced copy per key, apart from the device key', () async {
      await store.writeDeviceKey(key);
      await store.addSyncedKey(key);
      await store.addSyncedKey(key);
      await store.addSyncedKey(otherKey);

      expect(syncedItems, hasLength(2));
      expect(syncedItems.keys, everyElement(startsWith('synced.')));
      expect(await store.readSyncedKeys(), unorderedEquals([key, otherKey]));
      expect(deviceItems.keys, ['device']);
    });

    test('removes only the copies of the key it is given', () async {
      syncedItems
        ..['synced.0001'] = key.passphrase
        ..['synced.0002'] = key.passphrase
        ..['synced.0003'] = otherKey.passphrase;

      await store.removeSyncedKey(key);

      expect(syncedItems.keys, ['synced.0003']);
    });

    test('reads past synced values that are not valid keys', () async {
      syncedItems
        ..['synced.0001'] = 'not a key'
        ..['synced.0002'] = key.passphrase;

      expect(await store.readSyncedKeys(), [key]);
    });
  });

  test(
    'elsewhere, refuses synced copies without asking the native side',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      expect(store.syncedCopiesSupported, isFalse);
      await expectLater(store.readSyncedKeys(), throwsStateError);
      await expectLater(store.addSyncedKey(key), throwsStateError);
      expect(calls, isEmpty);
    },
  );
}
