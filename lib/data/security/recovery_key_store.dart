import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'recovery_key.dart';

/// Where the device keeps recovery keys between launches.
///
/// A read returns null when nothing is stored, and also when the stored
/// value is not a valid key, which opens nothing. A read the store cannot
/// do throws: it says nothing about what the store holds. Writes and
/// deletes throw when the store refuses them.
abstract interface class RecoveryKeyStore {
  /// The key this device opens its database with.
  Future<RecoveryKey?> readDeviceKey();

  Future<void> writeDeviceKey(RecoveryKey key);

  /// The key of a database built to replace the current one, held from
  /// just before it moves into place until [writeDeviceKey] records it.
  Future<RecoveryKey?> readPendingKey();

  Future<void> writePendingKey(RecoveryKey key);

  Future<void> deletePendingKey();

  /// Whether this platform can keep copies that sync to the user's other
  /// devices (iCloud Keychain). The synced-copy methods throw a
  /// [StateError] where it can't.
  bool get syncedCopiesSupported;

  /// Every synced copy this device can see, possibly written by another of
  /// the user's devices for its own database.
  Future<List<RecoveryKey>> readSyncedKeys();

  /// Adds a synced copy of [key] unless one already exists.
  Future<void> addSyncedKey(RecoveryKey key);

  /// Deletes every synced copy of [key], leaving the copies of other keys.
  Future<void> removeSyncedKey(RecoveryKey key);
}

/// The [RecoveryKeyStore] in the platform's secure storage, through the
/// app's own native code on the `io.resengi.docket/key-store` channel.
///
/// - **iOS:** Keychain items. The device and pending keys are
///   this-device-only items: they never sync, and a backup restored onto
///   another device doesn't bring them. Synced copies are separate iCloud
///   Keychain items, each under its own random name, so the copies of
///   different databases on the user's devices never overwrite one another.
/// - **Android:** files in the app's no-backup directory, each encrypted
///   under a key the Android Keystore holds and never releases. Android
///   has no synced copies.
///
/// A call the native code refuses throws a [PlatformException].
final class SecureRecoveryKeyStore implements RecoveryKeyStore {
  final Random _random = Random.secure();

  static const MethodChannel _channel = MethodChannel(
    'io.resengi.docket/key-store',
  );

  static const String _deviceItem = 'device';
  static const String _pendingItem = 'pending';
  static const String _syncedItemPrefix = 'synced.';

  @override
  Future<RecoveryKey?> readDeviceKey() => _read(_deviceItem);

  @override
  Future<void> writeDeviceKey(RecoveryKey key) => _write(_deviceItem, key);

  @override
  Future<RecoveryKey?> readPendingKey() => _read(_pendingItem);

  @override
  Future<void> writePendingKey(RecoveryKey key) => _write(_pendingItem, key);

  @override
  Future<void> deletePendingKey() =>
      _channel.invokeMethod<void>('delete', {'item': _pendingItem});

  @override
  bool get syncedCopiesSupported => defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Future<List<RecoveryKey>> readSyncedKeys() async =>
      (await _readSyncedItems()).values.toSet().toList();

  @override
  Future<void> addSyncedKey(RecoveryKey key) async {
    final items = await _readSyncedItems();
    if (items.containsValue(key)) return;
    await _channel.invokeMethod<void>('writeSynced', {
      'item': _newSyncedItemName(),
      'value': key.passphrase,
    });
  }

  @override
  Future<void> removeSyncedKey(RecoveryKey key) async {
    final items = await _readSyncedItems();
    for (final entry in items.entries) {
      if (entry.value != key) continue;
      await _channel.invokeMethod<void>('deleteSynced', {'item': entry.key});
    }
  }

  Future<RecoveryKey?> _read(String item) async {
    final value = await _channel.invokeMethod<String>('read', {'item': item});
    return value == null ? null : _parse(value);
  }

  Future<void> _write(String item, RecoveryKey key) => _channel
      .invokeMethod<void>('write', {'item': item, 'value': key.passphrase});

  /// The synced items by name, holding only the valid keys.
  Future<Map<String, RecoveryKey>> _readSyncedItems() async {
    if (!syncedCopiesSupported) {
      throw StateError('Synced copies are not supported on this platform.');
    }
    final all = await _channel.invokeMapMethod<String, String>('readSynced');
    if (all == null) {
      throw PlatformException(
        code: 'bad-reply',
        message: 'readSynced returned nothing.',
      );
    }
    return {
      for (final entry in all.entries)
        if (entry.key.startsWith(_syncedItemPrefix))
          entry.key: ?_parse(entry.value),
    };
  }

  String _newSyncedItemName() {
    final suffix = [
      for (var i = 0; i < 8; i++)
        _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    return '$_syncedItemPrefix$suffix';
  }

  static RecoveryKey? _parse(String value) {
    try {
      return RecoveryKey.parse(value);
    } on RecoveryKeyFormatException {
      return null;
    }
  }
}
