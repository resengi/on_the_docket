import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/data/security/recovery_key_store.dart';

/// A write to a [RecoveryKeyStore].
enum KeyStoreWrite { device, pending, deletePending, addSynced, removeSynced }

/// A [RecoveryKeyStore] in memory, which can be told to refuse reads or
/// writes.
final class FakeRecoveryKeyStore implements RecoveryKeyStore {
  FakeRecoveryKeyStore({this.syncedCopiesSupported = true});

  RecoveryKey? deviceKey;
  RecoveryKey? pendingKey;
  final List<RecoveryKey> syncedKeys = [];

  /// When true, every write and delete throws, as a store that refuses
  /// them does; otherwise, the ones in [refusedWrites] do.
  bool refuseWrites = false;
  final Set<KeyStoreWrite> refusedWrites = {};

  /// When true, every read throws, as a store that cannot be read does;
  /// with [refuseSyncedReads], only reads of the synced copies do.
  bool refuseReads = false;
  bool refuseSyncedReads = false;

  /// The device and pending keys written, in order.
  final List<(KeyStoreWrite, RecoveryKey)> writes = [];

  @override
  final bool syncedCopiesSupported;

  @override
  Future<RecoveryKey?> readDeviceKey() async {
    _checkReadable();
    return deviceKey;
  }

  @override
  Future<void> writeDeviceKey(RecoveryKey key) async {
    _checkWritable(KeyStoreWrite.device);
    deviceKey = key;
    writes.add((KeyStoreWrite.device, key));
  }

  @override
  Future<RecoveryKey?> readPendingKey() async {
    _checkReadable();
    return pendingKey;
  }

  @override
  Future<void> writePendingKey(RecoveryKey key) async {
    _checkWritable(KeyStoreWrite.pending);
    pendingKey = key;
    writes.add((KeyStoreWrite.pending, key));
  }

  @override
  Future<void> deletePendingKey() async {
    _checkWritable(KeyStoreWrite.deletePending);
    pendingKey = null;
  }

  @override
  Future<List<RecoveryKey>> readSyncedKeys() async {
    _checkSynced();
    return syncedKeys.toSet().toList();
  }

  // Like the platform's store, adding and removing a copy reads the
  // copies first.
  @override
  Future<void> addSyncedKey(RecoveryKey key) async {
    _checkSynced();
    _checkWritable(KeyStoreWrite.addSynced);
    if (!syncedKeys.contains(key)) syncedKeys.add(key);
  }

  @override
  Future<void> removeSyncedKey(RecoveryKey key) async {
    _checkSynced();
    _checkWritable(KeyStoreWrite.removeSynced);
    syncedKeys.removeWhere((k) => k == key);
  }

  void _checkWritable(KeyStoreWrite write) {
    if (refuseWrites || refusedWrites.contains(write)) {
      throw const KeyStoreRefused();
    }
  }

  void _checkReadable() {
    if (refuseReads) throw const KeyStoreUnreadable();
  }

  void _checkSynced() {
    if (!syncedCopiesSupported) {
      throw StateError('Synced copies are not supported.');
    }
    _checkReadable();
    if (refuseSyncedReads) throw const KeyStoreUnreadable();
  }
}

/// What [FakeRecoveryKeyStore] throws when it refuses a write.
final class KeyStoreRefused implements Exception {
  const KeyStoreRefused();
}

/// What [FakeRecoveryKeyStore] throws when it cannot be read.
final class KeyStoreUnreadable implements Exception {
  const KeyStoreUnreadable();
}
