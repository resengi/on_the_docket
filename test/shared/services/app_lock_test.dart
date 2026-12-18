import 'dart:async';

import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/models/user_settings.dart';
import 'package:docket/data/repositories/settings_repository.dart';
import 'package:docket/shared/services/app_lock.dart';
import 'package:docket/shared/services/device_owner_check.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/refused_writes.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late SettingsRepository settings;

  /// The elapsed clock's time.
  var elapsed = const Duration(hours: 30);

  /// What the owner check answers next, and the reasons it was asked with.
  /// While [heldCheck] is set, the check waits for it instead.
  var checkResult = OwnerCheckResult.passed;
  Completer<OwnerCheckResult>? heldCheck;
  final checkReasons = <String>[];

  setUp(() async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    database = AppDatabase(NativeDatabase.memory());
    settings = await SettingsRepository.create(database);
    elapsed = const Duration(hours: 30);
    checkResult = OwnerCheckResult.passed;
    heldCheck = null;
    checkReasons.clear();
  });

  tearDown(() async {
    settings.dispose();
    await database.close();
  });

  Future<void> setLock({
    required bool enabled,
    AppLockGrace grace = AppLockGrace.immediately,
  }) => settings.saveSettings(
    settings.currentSettings.copyWith(
      appLockEnabled: enabled,
      appLockGrace: grace,
    ),
  );

  AppLock newLock() {
    final lock = AppLock(
      ownerCheck: (reason) {
        checkReasons.add(reason);
        return heldCheck?.future ?? Future.value(checkResult);
      },
      clock: () async => elapsed,
    );
    addTearDown(lock.dispose);
    return lock;
  }

  /// A lock following a planner whose lock setting is [enabled], with the
  /// owner confirmed unless [lockedAtStart].
  Future<AppLock> lockWith({
    required bool enabled,
    AppLockGrace grace = AppLockGrace.immediately,
    bool lockedAtStart = false,
  }) async {
    await setLock(enabled: enabled, grace: grace);
    return newLock()..attach(settings, ownerConfirmed: !lockedAtStart);
  }

  void drawFrame() => binding
    ..handleBeginFrame(null)
    ..handleDrawFrame();

  /// The states iOS reports as the app leaves the foreground.
  Future<void> leave() async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await pumpEventQueue();
  }

  /// The states iOS reports as the app comes back after [after].
  Future<void> comeBack({required Duration after}) async {
    elapsed += after;
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await pumpEventQueue();
  }

  test('covers the planner as the app leaves the foreground', () async {
    final lock = await lockWith(enabled: true, grace: AppLockGrace.fiveMinutes);

    await leave();

    expect(lock.locked, isTrue);
  });

  test('uncovers it when the app comes back within the grace period', () async {
    final lock = await lockWith(enabled: true, grace: AppLockGrace.oneMinute);

    await leave();
    await comeBack(after: const Duration(seconds: 59));

    expect(lock.locked, isFalse);
    expect(checkReasons, isEmpty);
  });

  test('stays locked and asks when the app comes back after the grace '
      'period', () async {
    final lock = await lockWith(enabled: true, grace: AppLockGrace.oneMinute);
    checkResult = OwnerCheckResult.notPassed;

    await leave();
    await comeBack(after: const Duration(minutes: 1));

    expect(lock.locked, isTrue);
    expect(checkReasons, ['Unlock On the Docket']);
  });

  test('with no grace period, stays locked after any time away', () async {
    final lock = await lockWith(enabled: true);
    checkResult = OwnerCheckResult.notPassed;

    await leave();
    await comeBack(after: Duration.zero);

    expect(lock.locked, isTrue);
  });

  test('stays locked when the elapsed clock cannot be read', () async {
    final errors = <FlutterErrorDetails>[];
    final reportError = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = reportError);
    await setLock(enabled: true, grace: AppLockGrace.fiveMinutes);
    checkResult = OwnerCheckResult.notPassed;
    final lock = AppLock(
      ownerCheck: (_) async => checkResult,
      clock: () async => throw PlatformException(code: 'no-clock'),
    )..attach(settings, ownerConfirmed: true);
    addTearDown(lock.dispose);

    await leave();
    await comeBack(after: const Duration(seconds: 1));

    expect(lock.locked, isTrue);
    expect(errors, hasLength(2));
    expect(errors.first.exception, isA<PlatformException>());
  });

  test('a lock that was on before the app left stays on', () async {
    final lock = await lockWith(
      enabled: true,
      grace: AppLockGrace.fiveMinutes,
      lockedAtStart: true,
    );
    checkResult = OwnerCheckResult.notPassed;

    await leave();
    await comeBack(after: const Duration(seconds: 1));

    expect(lock.locked, isTrue);
  });

  test('does nothing while the setting is off', () async {
    final lock = await lockWith(enabled: false, lockedAtStart: true);
    expect(lock.locked, isFalse);

    await leave();
    expect(lock.locked, isFalse);
    await comeBack(after: const Duration(hours: 1));
    expect(lock.locked, isFalse);
  });

  test('turning the setting off uncovers the planner', () async {
    final lock = await lockWith(enabled: true, lockedAtStart: true);

    await setLock(enabled: false);
    await pumpEventQueue();

    expect(lock.locked, isFalse);
  });

  test('a system prompt making the app inactive does not lock it', () async {
    final lock = await lockWith(enabled: true);

    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpEventQueue();

    expect(lock.locked, isFalse);
  });

  group('a planner starting', () {
    test('is covered when the setting is on', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      expect(lock.locked, isTrue);
    });

    test('is uncovered when the user just entered its key in the '
        'foreground', () async {
      final lock = await lockWith(enabled: true);
      expect(lock.locked, isFalse);
    });

    test('is covered when the user entered its key, then left', () async {
      await setLock(enabled: true);
      final lock = newLock();
      await leave();

      lock.attach(settings, ownerConfirmed: true);

      expect(lock.locked, isTrue);
    });

    test('covered, asks once, after the frame that shows it', () async {
      checkResult = OwnerCheckResult.notPassed;
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      expect(checkReasons, isEmpty);

      drawFrame();
      await pumpEventQueue();
      expect(checkReasons, hasLength(1));

      // The prompt makes the app inactive; its end resumes it.
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      drawFrame();
      await pumpEventQueue();
      expect(checkReasons, hasLength(1));
      expect(lock.locked, isTrue);
    });

    test('while a planner is followed already is refused', () async {
      final lock = await lockWith(enabled: true);

      expect(
        () => lock.attach(settings, ownerConfirmed: true),
        throwsStateError,
      );
    });
  });

  group('between planners', () {
    test('time away past the grace period covers the next planner', () async {
      final lock = await lockWith(enabled: true, grace: AppLockGrace.oneMinute);
      checkResult = OwnerCheckResult.notPassed;
      await lock.detach();

      await leave();
      await comeBack(after: const Duration(hours: 2));
      expect(checkReasons, isEmpty);
      lock.attach(settings, ownerConfirmed: false);
      drawFrame();
      await pumpEventQueue();

      expect(lock.locked, isTrue);
      expect(checkReasons, hasLength(1));
    });

    test('a return within the grace period leaves the next planner '
        'uncovered', () async {
      final lock = await lockWith(enabled: true, grace: AppLockGrace.oneMinute);
      await lock.detach();

      await leave();
      await comeBack(after: const Duration(seconds: 30));
      lock.attach(settings, ownerConfirmed: false);

      expect(lock.locked, isFalse);
    });

    test('a planner that starts while the app is away is judged on the '
        'return', () async {
      final lock = await lockWith(enabled: true, grace: AppLockGrace.oneMinute);
      checkResult = OwnerCheckResult.notPassed;
      await lock.detach();

      await leave();
      lock.attach(settings, ownerConfirmed: false);
      drawFrame();
      await pumpEventQueue();
      expect(lock.locked, isTrue);
      expect(checkReasons, isEmpty);

      await comeBack(after: const Duration(minutes: 3));
      expect(lock.locked, isTrue);
      expect(checkReasons, hasLength(1));
    });
  });

  group('unlock', () {
    test('uncovers the planner when the check confirms the owner', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);

      await lock.unlock();

      expect(checkReasons, ['Unlock On the Docket']);
      expect(lock.locked, isFalse);
    });

    test('stays locked when the check does not confirm the owner', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      checkResult = OwnerCheckResult.notPassed;

      await lock.unlock();

      expect(lock.locked, isTrue);
      expect(lock.passcodeRemoved, isFalse);
    });

    test('does not check while the planner is uncovered', () async {
      final lock = await lockWith(enabled: true);

      await lock.unlock();

      expect(checkReasons, isEmpty);
    });

    test('runs one check at a time', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      final check = heldCheck = Completer();

      final first = lock.unlock();
      final second = lock.unlock();
      check.complete(OwnerCheckResult.passed);
      await Future.wait([first, second]);

      expect(checkReasons, hasLength(1));
      expect(lock.locked, isFalse);
    });

    test('a check that passes while the app is away leaves the planner '
        'covered, and the lock asks again on the return', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      final check = heldCheck = Completer();
      final unlocking = lock.unlock();

      await leave();
      check.complete(OwnerCheckResult.passed);
      await unlocking;
      expect(lock.locked, isTrue);

      heldCheck = null;
      checkResult = OwnerCheckResult.notPassed;
      await comeBack(after: const Duration(seconds: 1));
      expect(checkReasons, hasLength(2));
      expect(lock.locked, isTrue);
    });

    test('a check that passes after the app left and came back is not for '
        'that return', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      final check = heldCheck = Completer();
      final unlocking = lock.unlock();

      await leave();
      await comeBack(after: const Duration(seconds: 1));
      check.complete(OwnerCheckResult.passed);
      heldCheck = null;
      checkResult = OwnerCheckResult.notPassed;
      await unlocking;
      await pumpEventQueue();

      expect(lock.locked, isTrue);
      expect(checkReasons, hasLength(2));
    });

    test('reports a removed passcode until a check finds one again', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      checkResult = OwnerCheckResult.noPasscode;

      await lock.unlock();
      expect(lock.passcodeRemoved, isTrue);
      expect(lock.locked, isTrue);

      checkResult = OwnerCheckResult.passed;
      await lock.unlock();
      expect(lock.passcodeRemoved, isFalse);
      expect(lock.locked, isFalse);
    });
  });

  group('continueWithoutLock', () {
    test('turns the setting off and uncovers the planner', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      checkResult = OwnerCheckResult.noPasscode;
      await lock.unlock();

      expect(await lock.continueWithoutLock(), isTrue);

      expect(lock.locked, isFalse);
      expect(lock.passcodeRemoved, isFalse);
      expect(settings.currentSettings.appLockEnabled, isFalse);
    });

    test('stays locked when the setting cannot be saved', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);
      checkResult = OwnerCheckResult.noPasscode;
      await lock.unlock();
      await refuseTableWrites(
        database,
        database.userSettingsTable,
        TableWrite.update,
      );

      expect(await lock.continueWithoutLock(), isFalse);

      expect(lock.locked, isTrue);
      expect(lock.passcodeRemoved, isTrue);
    });

    test('is refused unless a check found the passcode removed', () async {
      final lock = await lockWith(enabled: true, lockedAtStart: true);

      await expectLater(lock.continueWithoutLock(), throwsStateError);
      expect(settings.currentSettings.appLockEnabled, isTrue);
    });
  });
}
