import 'dart:io';

import 'package:docket/app.dart';
import 'package:docket/app_root.dart';
import 'package:docket/pages/security/recovery_key_page.dart';
import 'package:docket/providers/notification_provider.dart';
import 'package:docket/shared/services/age_check.dart';
import 'package:docket/shared/services/app_lock.dart';
import 'package:docket/shared/services/device_owner_check.dart';
import 'package:docket/shared/services/platform_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_notification_service.dart';
import 'support/fake_recovery_key_store.dart';
import 'support/test_root.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const platform = MethodChannel('io.resengi.docket/platform');

  late Directory directory;
  late FakeRecoveryKeyStore store;

  /// The answer the app lock's owner check gives.
  var checkResult = OwnerCheckResult.notPassed;

  /// How many times the age check asked the system.
  var ageRequests = 0;

  setUpAll(() => prepareLaunches(binding));

  setUp(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      platform,
      (_) async => null,
    );
    checkResult = OwnerCheckResult.notPassed;
    ageRequests = 0;
    directory = Directory.systemTemp.createTempSync('app_');
    store = FakeRecoveryKeyStore();
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(platform, null);
    directory.deleteSync(recursive: true);
  });

  /// A root controller as the app starts, on the test's directory and key
  /// store.
  RootController startApp() {
    final lock = AppLock(
      ownerCheck: (_) async => checkResult,
      clock: () async => Duration.zero,
    );
    addTearDown(lock.dispose);
    return startTestApp(directory: directory, keyStore: store, appLock: lock);
  }

  /// Creates a planner whose key is saved, with the app lock on when
  /// [lockOn], and closes it, so that the next launch shows no intro.
  Future<void> createPlanner(WidgetTester tester, {bool lockOn = false}) =>
      tester.runAsync(() async {
        final root = startApp();
        await root.launch();
        final session = (root.stage as PlannerStage).session;
        await session.recoveryKey.confirmSaved();
        if (lockOn) {
          final settings = session.settingsRepository;
          await settings.saveSettings(
            settings.currentSettings.copyWith(appLockEnabled: true),
          );
        }
        await session.close();
      });

  /// Launches the planner and shows the app, with an age check whose every
  /// request finds no age range shared, so that each find asks the system
  /// again. Returns the planner's stage.
  Future<PlannerStage> showApp(WidgetTester tester) async {
    final root = startApp();
    await tester.runAsync(root.launch);
    final planner = root.stage as PlannerStage;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(planner.session.close);
    });
    await tester.pumpWidget(
      DocketRoot(
        controller: root,
        notificationProvider: NotificationProvider(
          notificationService: FakeNotificationService(),
        ),
        ageCheck: AgeCheck(
          request: (_) async {
            ageRequests++;
            return const AgeRangeDeclined();
          },
        ),
      ),
    );
    await tester.pump();
    return planner;
  }

  /// Pumps frames, letting the planner's database, which runs in its own
  /// isolate, answer between them, until [done] holds.
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    while (!done()) {
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
    }
  }

  testWidgets('starts the age check once the intro ends, even when the app '
      'comes back to the foreground during it', (tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await showApp(tester);
    await tester.pumpAndSettle();
    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(find.byType(RecoveryKeyPage), findsOneWidget);
    expect(ageRequests, 0);

    final notNow = find.text('Not now');
    await tester.scrollUntilVisible(
      notNow,
      200,
      scrollable: find
          .descendant(
            of: find.byType(RecoveryKeyPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(notNow);
    await pumpUntil(tester, () => ageRequests > 0);

    expect(ageRequests, 1);
  });

  testWidgets('with the app lock on, starts the age check once the lock '
      'opens', (tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await createPlanner(tester, lockOn: true);
    final planner = await showApp(tester);

    expect(planner.session.appLock.locked, isTrue);
    expect(ageRequests, 0);

    checkResult = OwnerCheckResult.passed;
    await tester.runAsync(planner.session.appLock.unlock);
    await tester.pump();

    expect(planner.session.appLock.locked, isFalse);
    expect(ageRequests, 1);
  });

  testWidgets('starts the age check once the app is in the foreground', (
    tester,
  ) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await createPlanner(tester);
    await showApp(tester);

    expect(ageRequests, 0);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(ageRequests, 1);
  });

  testWidgets('starts the age check once for the planner, even when it finds '
      'no age range shared', (tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await createPlanner(tester);
    await showApp(tester);
    expect(ageRequests, 1);

    binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(ageRequests, 1);
  });
}
