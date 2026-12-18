import '../models/user_settings.dart';
import '../repositories/settings_repository.dart';
import 'recovery_key.dart';
import 'recovery_key_store.dart';

/// The running planner's recovery key, and what the user can do with it:
/// see it, confirm they saved it, keep a synced copy, or replace it.
class RecoveryKeyController {
  RecoveryKeyController({
    required this.key,
    required RecoveryKeyStore store,
    required SettingsRepository settings,
    required Future<void> Function() replace,
  }) : _store = store,
       _settings = settings,
       _replace = replace;

  /// The key that opens the planner's database.
  final RecoveryKey key;

  final RecoveryKeyStore _store;
  final SettingsRepository _settings;
  final Future<void> Function() _replace;

  /// Whether this platform can keep a synced copy (iCloud Keychain).
  bool get syncedCopiesSupported => _store.syncedCopiesSupported;

  /// Where the user is with [key].
  RecoveryKeyStatus get status => _settings.currentSettings.recoveryKeyStatus;

  /// Records that the user keeps a copy of [key]. False when the setting
  /// could not be saved.
  Future<bool> confirmSaved() => _saveStatus(RecoveryKeyStatus.saved);

  /// Records that the user has been shown [key], once its page has closed,
  /// unless they confirmed keeping a copy there. False when the setting
  /// could not be saved: the key is then shown again at the next start.
  Future<bool> markShown() async => switch (status) {
    RecoveryKeyStatus.newKeyNotShown || RecoveryKeyStatus.replacementNotShown =>
      _saveStatus(RecoveryKeyStatus.notSaved),
    RecoveryKeyStatus.notSaved || RecoveryKeyStatus.saved => true,
  };

  /// Whether the key store holds a synced copy of [key]. Throws when the
  /// store cannot be read.
  ///
  /// The store is the only record of the copy: where iCloud Keychain is on,
  /// it syncs the copy, so every device whose planner has [key] sees the
  /// same answer once the keychain has synced.
  Future<bool> hasSyncedCopy() async =>
      (await _store.readSyncedKeys()).contains(key);

  /// Adds or removes the synced copy of [key]. False when the key store
  /// refused.
  Future<bool> setSyncedCopy({required bool keep}) async {
    try {
      if (keep) {
        await _store.addSyncedKey(key);
      } else {
        await _store.removeSyncedKey(key);
      }
      return true;
    } on Exception {
      return false;
    }
  }

  /// Re-encrypts the planner's database with a new key. The planner closes
  /// and starts again on the new key, showing it to the user; or, when the
  /// replacement fails, on the old key, saying nothing changed.
  Future<void> replace() => _replace();

  Future<bool> _saveStatus(RecoveryKeyStatus status) => _settings.saveSettings(
    _settings.currentSettings.copyWith(recoveryKeyStatus: status),
  );
}
