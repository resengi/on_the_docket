import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import 'app_session.dart';
import 'data/models/user_settings.dart';
import 'data/repositories/settings_repository.dart';
import 'data/security/database_vault.dart';
import 'data/security/encrypted_database.dart';
import 'data/security/recovery_key.dart';
import 'data/security/recovery_key_store.dart';
import 'data/services/notification_service.dart';
import 'shared/navigation/notification_tap_router.dart';
import 'shared/services/app_lock.dart';

/// Why the app cannot start.
enum StartupFailure {
  /// The SQLite library cannot encrypt. The app never opens a database
  /// without encryption, so it stops.
  encryptionUnavailable,

  /// The database or the key store could not be read or written just now;
  /// trying again may work.
  cannotOpen,
}

/// What the planner is closed for while the app is busy.
enum BusyReason {
  /// The database is opening, at launch.
  opening,

  /// The database is being re-encrypted with a new key.
  replacingKey,
}

/// What the planner shows over its home screen as it starts.
sealed class PlannerIntro {
  const PlannerIntro();
}

/// The recovery key, which the user has not been shown yet, to save.
final class ShowNewKey extends PlannerIntro {
  const ShowNewKey({required this.replacement});

  /// Whether the key replaced the planner's previous key, which the
  /// backups made before still need.
  final bool replacement;
}

/// The change review for a full backup the user chose on the recovery
/// screen.
final class ReviewBackup extends PlannerIntro {
  const ReviewBackup(this.document);

  /// The backup's JSON document, already read from its file.
  final Map<String, dynamic> document;
}

/// A replacement of the recovery key that failed and changed nothing.
final class KeyNotReplaced extends PlannerIntro {
  const KeyNotReplaced();
}

/// What the app shows at its top level.
sealed class RootStage {
  const RootStage();
}

/// The planner is running.
final class PlannerStage extends RootStage {
  const PlannerStage(this.session, {this.intro});

  final AppSession session;
  final PlannerIntro? intro;
}

/// The database exists, but no key this device holds opens it.
final class LockedStage extends RootStage {
  const LockedStage();
}

/// The database opens with its key, but it is damaged and the planner
/// cannot read it.
final class DamagedStage extends RootStage {
  const DamagedStage();
}

/// The planner is closed while its database opens or changes.
final class BusyStage extends RootStage {
  const BusyStage(this.reason);

  final BusyReason reason;
}

/// The app cannot start.
final class FailedStage extends RootStage {
  const FailedStage(this.failure);

  final StartupFailure failure;
}

/// How restoring a backup from the recovery screen went.
enum BackupRestoreOutcome {
  /// The backup's key also opens this device's database, which is now
  /// open; the backup is reviewed against it.
  openedExisting,

  /// The backup's key does not open this device's database. Restoring it
  /// means setting that database aside: [RootController.restoreBackupReplacing]
  /// does that once the user confirms.
  needsReplacing,

  /// The backup's key opens this device's database, which is damaged.
  /// Restoring it means setting that database aside, as for
  /// [needsReplacing].
  damaged,
}

/// The app's top-level state and every move between its stages: launching,
/// unlocking with a recovery key, starting over, restoring a backup, and
/// replacing the key.
class RootController extends ChangeNotifier {
  RootController({
    required DatabaseVault vault,
    required RecoveryKeyStore keyStore,
    required NotificationService notificationService,
    required NotificationTapRouter tapRouter,
    required AppLock appLock,
  }) : _vault = vault,
       _keyStore = keyStore,
       _notificationService = notificationService,
       _tapRouter = tapRouter,
       _appLock = appLock;

  final DatabaseVault _vault;
  final RecoveryKeyStore _keyStore;
  final NotificationService _notificationService;
  final NotificationTapRouter _tapRouter;
  final Random _random = Random.secure();

  /// The app lock, over every planner this controller starts.
  final AppLock _appLock;

  RootStage _stage = const BusyStage(BusyReason.opening);

  /// Whether a move between stages is running; see [_exclusive].
  bool _moving = false;

  RootStage get stage => _stage;

  /// Opens the database with the keys the device holds, creating it on a
  /// fresh install, and starts the planner on it.
  Future<void> launch() => _exclusive(() async {
    _show(const BusyStage(BusyReason.opening));
    await _openPlanner();
  });

  /// Opens the locked database with [key], which the user entered, and
  /// starts the planner; or, when the database turns out damaged, shows
  /// [DamagedStage]. False when [key] does not open it.
  Future<bool> unlockWith(RecoveryKey key) => _exclusive(() async {
    try {
      final opened = await _vault.openWith(key);
      if (opened == null) return false;
      await _startPlanner(opened, keyEntered: true);
    } on Exception catch (error) {
      if (!EncryptedDatabase.isDamaged(error)) rethrow;
      _show(const DamagedStage());
    }
    return true;
  });

  /// Sets the locked or damaged database aside, keeping its file, and
  /// starts the planner on a new, empty database with a new key.
  ///
  /// Throws, with the database as it was, when the new database cannot be
  /// put in place.
  Future<void> startOver() => _exclusive(() async {
    await _vault.startOver();
    await _openPlanner();
  });

  /// Restores the backup [document], which [key] decrypted, onto the
  /// locked database when [key] opens it too.
  Future<BackupRestoreOutcome> restoreBackup(
    Map<String, dynamic> document,
    RecoveryKey key,
  ) => _exclusive(() async {
    try {
      final opened = await _vault.openWith(key);
      if (opened == null) return BackupRestoreOutcome.needsReplacing;
      await _startPlanner(
        opened,
        intro: ReviewBackup(document),
        keyEntered: true,
      );
    } on Exception catch (error) {
      if (!EncryptedDatabase.isDamaged(error)) rethrow;
      return BackupRestoreOutcome.damaged;
    }
    return BackupRestoreOutcome.openedExisting;
  });

  /// Sets the locked or damaged database aside, keeping its file, and
  /// restores the backup [document] onto a new database encrypted with the
  /// backup's [key].
  ///
  /// Throws, with the database as it was, when the new database cannot be
  /// put in place.
  Future<void> restoreBackupReplacing(
    Map<String, dynamic> document,
    RecoveryKey key,
  ) => _exclusive(() async {
    await _vault.startOver(key: key);
    await _openPlanner(intro: ReviewBackup(document), keyEntered: true);
  });

  /// Re-encrypts the running planner's database with a new key and starts
  /// the planner again on it, showing the new key. When the re-encryption
  /// fails, the planner starts again on the old key and says nothing
  /// changed.
  ///
  /// The re-encrypted database records that its key has not been shown
  /// before it takes the current one's place, so the new key shows at the
  /// next start should the app stop before the planner is back.
  Future<void> replaceKey() => _exclusive(() async {
    final running = _stage;
    if (running is! PlannerStage) {
      throw StateError('The planner is not running.');
    }
    final current = running.session.recoveryKey.key;
    final replacement = RecoveryKey.generate(_random);

    _show(const BusyStage(BusyReason.replacingKey));
    // The planner's widgets leave with this frame; then nothing uses the
    // database while it closes.
    await WidgetsBinding.instance.endOfFrame;
    try {
      await running.session.close();
      await _vault.replaceKey(
        current: current,
        replacement: replacement,
        prepare: (database) => SettingsRepository.writeKeyStatus(
          database,
          RecoveryKeyStatus.replacementNotShown,
        ),
      );
    } on Exception {
      await _openPlanner(intro: const KeyNotReplaced());
      return;
    }
    await _openPlanner();
  });

  /// Runs [move], one of the public moves between stages. Moves never
  /// overlap: the screens that start one take no input until it ends. A
  /// [StateError] says one started while another was running.
  Future<T> _exclusive<T>(Future<T> Function() move) async {
    if (_moving) {
      throw StateError('A move between stages is running already.');
    }
    _moving = true;
    try {
      return await move();
    } finally {
      _moving = false;
    }
  }

  /// Opens the database with the keys the device holds and starts the
  /// planner on it; [_startPlanner] says what the other arguments do.
  Future<void> _openPlanner({
    PlannerIntro? intro,
    bool keyEntered = false,
  }) async {
    try {
      final opened = await _vault.open();
      if (opened == null) {
        _show(const LockedStage());
        return;
      }
      await _startPlanner(opened, intro: intro, keyEntered: keyEntered);
    } on EncryptionUnavailableException {
      _show(const FailedStage(StartupFailure.encryptionUnavailable));
    } on Exception catch (error) {
      _show(
        EncryptedDatabase.isDamaged(error)
            ? const DamagedStage()
            : const FailedStage(StartupFailure.cannotOpen),
      );
    }
  }

  /// Starts the planner on [opened], showing [intro] over it; without one,
  /// a key the user has not been shown shows.
  ///
  /// [AppSession.start] says what the other arguments do. The planner
  /// shows as soon as it has started: the app lock asks for the owner
  /// after the frame that shows it.
  Future<void> _startPlanner(
    OpenedVault opened, {
    PlannerIntro? intro,
    bool keyEntered = false,
  }) async {
    final session = await AppSession.start(
      vault: opened,
      oldPlanners: _vault.oldPlanners,
      notificationService: _notificationService,
      tapRouter: _tapRouter,
      keyStore: _keyStore,
      replaceKey: replaceKey,
      appLock: _appLock,
      keyEntered: keyEntered,
    );
    _show(
      PlannerStage(
        session,
        intro: intro ?? _unseenKeyIntro(session.recoveryKey.status),
      ),
    );
  }

  /// The intro showing a key the user has not been shown; null once they
  /// have.
  static PlannerIntro? _unseenKeyIntro(RecoveryKeyStatus status) =>
      switch (status) {
        RecoveryKeyStatus.newKeyNotShown => const ShowNewKey(
          replacement: false,
        ),
        RecoveryKeyStatus.replacementNotShown => const ShowNewKey(
          replacement: true,
        ),
        RecoveryKeyStatus.notSaved || RecoveryKeyStatus.saved => null,
      };

  void _show(RootStage stage) {
    _stage = stage;
    notifyListeners();
  }
}
