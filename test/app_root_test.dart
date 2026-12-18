import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:docket/app_root.dart';
import 'package:docket/data/models/user_settings.dart';
import 'package:docket/data/repositories/settings_repository.dart';
import 'package:docket/data/security/database_vault.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/shared/navigation/notification_tap_router.dart';
import 'package:docket/shared/services/app_lock.dart';
import 'package:docket/shared/services/device_owner_check.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'support/damaged_file.dart';
import 'support/fake_notification_service.dart';
import 'support/fake_recovery_key_store.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const platform = MethodChannel('io.resengi.docket/platform');

  late Directory directory;
  late FakeRecoveryKeyStore store;
  late RootController root;

  /// The app lock's elapsed clock and owner check, and the platform calls
  /// the planner made.
  var elapsed = Duration.zero;
  var checkResult = OwnerCheckResult.notPassed;
  final platformCalls = <MethodCall>[];
  final otherKey = RecoveryKey.generate(Random(8));

  /// A backup document, and the intro that reviews it.
  const document = <String, dynamic>{'restored': true};
  final reviews = isA<ReviewBackup>().having(
    (intro) => intro.document,
    'document',
    document,
  );

  setUpAll(() {
    // The planner reads the device's zone, which loading the zone database
    // sets to UTC.
    tz.initializeTimeZones();
    // The planner's notification taps reach the Android plugin, whose
    // launch details say no notification launched the app.
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (_) async => null,
    );
  });

  /// A root controller as the app starts, on the test's directory and key
  /// store.
  RootController startApp() {
    final lock = AppLock(
      ownerCheck: (_) async => checkResult,
      clock: () async => elapsed,
    );
    addTearDown(lock.dispose);
    final notifications = FakeNotificationService();
    return RootController(
      vault: DatabaseVault(directory: directory, keyStore: store),
      keyStore: store,
      notificationService: notifications,
      tapRouter: NotificationTapRouter(notifications),
      appLock: lock,
    );
  }

  setUp(() {
    platformCalls.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, (
      call,
    ) async {
      platformCalls.add(call);
      return null;
    });
    elapsed = Duration.zero;
    checkResult = OwnerCheckResult.notPassed;
    directory = Directory.systemTemp.createTempSync('root_');
    store = FakeRecoveryKeyStore();
    root = startApp();
  });

  tearDown(() async {
    if (root.stage case PlannerStage(:final session)) await session.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, null);
    directory.deleteSync(recursive: true);
  });

  PlannerStage planner() => root.stage as PlannerStage;

  RecoveryKeyStatus keyStatus() => planner().session.recoveryKey.status;

  /// The planner's intro, as a [ShowNewKey] showing a [replacement] key or
  /// a key the database was created with.
  Matcher showsKey({required bool replacement}) => isA<ShowNewKey>().having(
    (intro) => intro.replacement,
    'replacement',
    replacement,
  );

  /// Launches, adds a note to the new planner, and closes it again with
  /// the key marked saved, returning the key. With [lockOn], the app lock
  /// is on, with a grace period of a minute.
  Future<RecoveryKey> createPlannerWithNote({bool lockOn = false}) async {
    await root.launch();
    final session = planner().session;
    await session.recoveryKey.confirmSaved();
    if (lockOn) {
      final settings = session.settingsRepository;
      await settings.saveSettings(
        settings.currentSettings.copyWith(
          appLockEnabled: true,
          appLockGrace: AppLockGrace.oneMinute,
        ),
      );
    }
    await session.repository.addDayNote(DateTime(2026, 12, 11), 'kept note');
    await session.close();
    return session.recoveryKey.key;
  }

  /// The files beside the database: the ones set aside.
  List<String> setAside() => [
    for (final entity in directory.listSync())
      if (entity.uri.pathSegments.last != DatabaseVault.databaseFileName)
        entity.uri.pathSegments.last,
  ];

  Future<bool> hasNote() async =>
      (await planner().session.repository.exportAsJson()).contains('kept note');

  /// Runs [replacing], drawing frames until it ends: it waits for one, at
  /// a point that depends on how long its storage work takes.
  Future<void> drawingFrames(Future<void> replacing) async {
    var running = true;
    void stop() => running = false;
    unawaited(replacing.then((_) => stop(), onError: (Object _) => stop()));
    while (running) {
      await pumpEventQueue();
      binding
        ..handleBeginFrame(null)
        ..handleDrawFrame();
    }
    return replacing;
  }

  test('a fresh install starts the planner and shows the new key', () async {
    await root.launch();

    expect(planner().intro, showsKey(replacement: false));
    expect(planner().session.recoveryKey.key, store.deviceKey);
    expect(keyStatus(), RecoveryKeyStatus.newKeyNotShown);
  });

  test('a new key shows again at the next start until the user has been '
      'shown it', () async {
    await root.launch();
    await planner().session.close();

    await root.launch();
    expect(planner().intro, showsKey(replacement: false));

    expect(await planner().session.recoveryKey.markShown(), isTrue);
    expect(keyStatus(), RecoveryKeyStatus.notSaved);
    await planner().session.close();

    await root.launch();
    expect(planner().intro, isNull);
  });

  test('a database no stored key opens is locked until the user enters '
      'its key', () async {
    final key = await createPlannerWithNote();
    store.deviceKey = otherKey;

    await root.launch();
    expect(root.stage, isA<LockedStage>());

    expect(await root.unlockWith(otherKey), isFalse);
    expect(root.stage, isA<LockedStage>());

    expect(await root.unlockWith(key), isTrue);
    expect(planner().intro, isNull);
    expect(await hasNote(), isTrue);
    expect(store.deviceKey, key);
  });

  test('starting over that fails leaves the locked database to unlock with '
      'its key', () async {
    final key = await createPlannerWithNote();
    store.deviceKey = otherKey;
    await root.launch();

    store.refuseWrites = true;
    await expectLater(root.startOver(), throwsA(isA<KeyStoreRefused>()));
    expect(root.stage, isA<LockedStage>());

    store.refuseWrites = false;
    expect(await root.unlockWith(key), isTrue);
    expect(await hasNote(), isTrue);
  });

  test('starting over shows the new, empty planner its new key', () async {
    final key = await createPlannerWithNote();
    store.deviceKey = otherKey;
    await root.launch();

    await root.startOver();

    expect(planner().intro, showsKey(replacement: false));
    expect(planner().session.recoveryKey.key, isNot(key));
    expect(await hasNote(), isFalse);
    expect(keyStatus(), RecoveryKeyStatus.newKeyNotShown);
  });

  test('a key store that cannot be read stops the launch, which can be '
      'tried again', () async {
    await createPlannerWithNote();
    store.refuseReads = true;

    await root.launch();
    expect(
      root.stage,
      isA<FailedStage>().having(
        (stage) => stage.failure,
        'failure',
        StartupFailure.cannotOpen,
      ),
    );

    store.refuseReads = false;
    await root.launch();
    expect(await hasNote(), isTrue);
  });

  group('restoring a backup onto a locked database', () {
    test('reviews it against that database when its key opens it', () async {
      final key = await createPlannerWithNote();
      store.deviceKey = otherKey;
      await root.launch();

      expect(
        await root.restoreBackup(document, key),
        BackupRestoreOutcome.openedExisting,
      );

      expect(planner().intro, reviews);
      expect(await hasNote(), isTrue);
      expect(keyStatus(), RecoveryKeyStatus.saved);
    });

    test('changes nothing until the user confirms setting the database '
        'aside, when its key does not open it', () async {
      await createPlannerWithNote();
      store.deviceKey = otherKey;
      await root.launch();

      expect(
        await root.restoreBackup(document, otherKey),
        BackupRestoreOutcome.needsReplacing,
      );
      expect(root.stage, isA<LockedStage>());

      await root.restoreBackupReplacing(document, otherKey);
      expect(planner().intro, reviews);
      expect(planner().session.recoveryKey.key, otherKey);
      expect(await hasNote(), isFalse);
      expect(keyStatus(), RecoveryKeyStatus.saved);
      expect(setAside(), hasLength(1));
    });
  });

  test('a move between stages cannot start while another runs', () async {
    final launching = root.launch();

    await expectLater(root.launch(), throwsStateError);
    await expectLater(root.startOver(), throwsStateError);

    await launching;
    expect(root.stage, isA<PlannerStage>());
  });

  group('a damaged database', () {
    File databaseFile() =>
        File('${directory.path}/${DatabaseVault.databaseFileName}');

    /// Creates a planner with a note and damages its file, returning its
    /// key.
    Future<RecoveryKey> createDamaged() async {
      final key = await createPlannerWithNote();
      damagePagesAfterFirst(databaseFile(), key);
      return key;
    }

    test('opens to the damaged screen', () async {
      await createDamaged();

      await root.launch();

      expect(root.stage, isA<DamagedStage>());
    });

    test('starting over from it keeps the damaged file aside', () async {
      await createDamaged();
      await root.launch();

      await root.startOver();

      expect(planner().intro, showsKey(replacement: false));
      expect(await hasNote(), isFalse);
      expect(setAside(), hasLength(1));
    });

    test('shows the damaged screen once the key entered opens it', () async {
      final key = await createDamaged();
      store.deviceKey = otherKey;
      await root.launch();
      expect(root.stage, isA<LockedStage>());

      expect(await root.unlockWith(key), isTrue);

      expect(root.stage, isA<DamagedStage>());
    });

    test('a backup whose key opens it restores only by setting it '
        'aside', () async {
      final key = await createDamaged();
      store.deviceKey = otherKey;
      await root.launch();

      expect(
        await root.restoreBackup(document, key),
        BackupRestoreOutcome.damaged,
      );
      expect(root.stage, isA<LockedStage>());

      await root.restoreBackupReplacing(document, key);
      expect(planner().intro, reviews);
      expect(setAside(), hasLength(1));
    });
  });

  group('replaceKey', () {
    test('re-encrypts the planner and shows the new key, unsaved', () async {
      final key = await createPlannerWithNote();
      await root.launch();
      await planner().session.recoveryKey.setSyncedCopy(keep: true);

      await drawingFrames(root.replaceKey());

      final replacement = planner().session.recoveryKey.key;
      expect(replacement, isNot(key));
      expect(planner().intro, showsKey(replacement: true));
      expect(keyStatus(), RecoveryKeyStatus.replacementNotShown);
      expect(await hasNote(), isTrue);
      expect(store.deviceKey, replacement);
      expect(store.syncedKeys, [replacement]);
    });

    test('a launch after a replacement the app stopped in shows the new '
        'key', () async {
      final current = await createPlannerWithNote();
      // The replacement as far as the database swap, with no planner after.
      await DatabaseVault(directory: directory, keyStore: store).replaceKey(
        current: current,
        replacement: otherKey,
        prepare: (database) => SettingsRepository.writeKeyStatus(
          database,
          RecoveryKeyStatus.replacementNotShown,
        ),
      );

      await root.launch();

      expect(planner().session.recoveryKey.key, otherKey);
      expect(planner().intro, showsKey(replacement: true));
      expect(await hasNote(), isTrue);
    });

    test('a replacement that fails restarts the planner on the old key, '
        'as it was', () async {
      final key = await createPlannerWithNote();
      await root.launch();

      store.refuseWrites = true;
      await drawingFrames(root.replaceKey());
      store.refuseWrites = false;

      expect(planner().intro, isA<KeyNotReplaced>());
      expect(planner().session.recoveryKey.key, key);
      expect(keyStatus(), RecoveryKeyStatus.saved);
      expect(await hasNote(), isTrue);
    });

    test('a replacement that fails says so over a key the next start still '
        'shows', () async {
      await root.launch();

      store.refuseWrites = true;
      await drawingFrames(root.replaceKey());
      store.refuseWrites = false;

      expect(planner().intro, isA<KeyNotReplaced>());
      expect(keyStatus(), RecoveryKeyStatus.newKeyNotShown);
    });
  });

  group('app lock', () {
    bool locked() => planner().session.appLock.locked;

    test('covers a planner that opens with a stored key', () async {
      await createPlannerWithNote(lockOn: true);

      root = startApp();
      await root.launch();

      expect(locked(), isTrue);
    });

    test('uncovers a planner the user just entered the key of', () async {
      final key = await createPlannerWithNote(lockOn: true);
      store.deviceKey = otherKey;
      root = startApp();
      await root.launch();

      expect(await root.unlockWith(key), isTrue);

      expect(locked(), isFalse);
    });

    /// Launches a planner with the app lock on, and unlocks it.
    Future<void> launchUnlocked() async {
      await createPlannerWithNote(lockOn: true);
      root = startApp();
      await root.launch();
      expect(locked(), isTrue);
      checkResult = OwnerCheckResult.passed;
      await planner().session.appLock.unlock();
      checkResult = OwnerCheckResult.notPassed;
      expect(locked(), isFalse);
    }

    test(
      'a replacement in the foreground leaves the planner uncovered',
      () async {
        await launchUnlocked();

        await drawingFrames(root.replaceKey());

        expect(locked(), isFalse);
      },
    );

    test('a replacement the app was away for past the grace period ends '
        'covered', () async {
      await launchUnlocked();

      final replacing = root.replaceKey();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      elapsed += const Duration(hours: 2);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await drawingFrames(replacing);

      expect(locked(), isTrue);
    });
  });

  test('tells the platform what to hide as the app leaves, as the settings '
      'change', () async {
    await root.launch();
    final settings = planner().session.settingsRepository;
    await settings.saveSettings(
      settings.currentSettings.copyWith(appLockEnabled: true),
    );
    await pumpEventQueue();

    final leaving = platformCalls
        .where((call) => call.method == 'setLeavingBehaviour')
        .map((call) => call.arguments);
    expect(leaving, [
      {'coverAppSwitcher': false, 'closeSheets': false},
      {'coverAppSwitcher': true, 'closeSheets': true},
    ]);
  });
}
