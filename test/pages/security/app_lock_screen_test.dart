import 'dart:async';

import 'package:docket/app.dart';
import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/repositories/settings_repository.dart';
import 'package:docket/pages/security/app_lock_screen.dart';
import 'package:docket/shared/services/app_lock.dart';
import 'package:docket/shared/services/device_owner_check.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../support/refused_writes.dart';

void main() {
  late AppDatabase database;
  late SettingsRepository settings;
  late FocusNode appFocus;

  /// The answers the owner check gives, in the order it is asked.
  late List<Completer<OwnerCheckResult>> checks;

  /// Shows [AppLockScreen] over a stand-in for the app, with the lock on
  /// and covering it from the start, as at launch.
  Future<AppLock> showLocked(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() async {
      database = AppDatabase(NativeDatabase.memory());
      settings = await SettingsRepository.create(database);
      await settings.saveSettings(
        settings.currentSettings.copyWith(appLockEnabled: true),
      );
    });
    addTearDown(() async {
      settings.dispose();
      await database.close();
    });
    appFocus = FocusNode();
    addTearDown(appFocus.dispose);
    checks = [];
    final lock = AppLock(
      ownerCheck: (_) {
        final check = Completer<OwnerCheckResult>();
        checks.add(check);
        return check.future;
      },
      clock: () async => Duration.zero,
    )..attach(settings, ownerConfirmed: false);
    addTearDown(lock.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppLock>.value(
        value: lock,
        child: GateApp(
          home: AppLockScreen(
            child: Semantics(
              label: 'The planner',
              child: Focus(focusNode: appFocus, child: const SizedBox.expand()),
            ),
          ),
        ),
      ),
    );
    return lock;
  }

  /// Gives [result] as the answer to the check the lock is waiting on.
  Future<void> answer(WidgetTester tester, OwnerCheckResult result) async {
    checks.last.complete(result);
    await tester.pumpAndSettle();
  }

  /// Whether the stand-in for the app can take focus now.
  Future<bool> appTakesFocus(WidgetTester tester) async {
    appFocus.requestFocus();
    await tester.pump();
    return appFocus.hasFocus;
  }

  testWidgets(
    'keeps focus and assistive technologies off the app while it covers it',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await showLocked(tester);

      expect(find.text('On the Docket is locked'), findsOneWidget);
      expect(await appTakesFocus(tester), isFalse);
      expect(find.bySemanticsLabel('The planner'), findsNothing);

      // The lock asked by itself as the cover showed.
      await answer(tester, OwnerCheckResult.passed);

      expect(find.text('On the Docket is locked'), findsNothing);
      expect(await appTakesFocus(tester), isTrue);
      expect(find.bySemanticsLabel('The planner'), findsOneWidget);
      semantics.dispose();
    },
  );

  testWidgets(
    'asks again when Unlock is tapped after a check that did not pass',
    (tester) async {
      await showLocked(tester);
      await answer(tester, OwnerCheckResult.notPassed);

      await tester.tap(find.text('Unlock'));
      await tester.pump();
      expect(checks, hasLength(2));
      await answer(tester, OwnerCheckResult.passed);

      expect(find.text('On the Docket is locked'), findsNothing);
    },
  );

  group('with the passcode removed', () {
    testWidgets('turns the app lock off and shows the app', (tester) async {
      await showLocked(tester);
      await answer(tester, OwnerCheckResult.noPasscode);
      expect(find.text('Unlock'), findsNothing);

      await tester.tap(find.text('Turn off the app lock and continue'));
      await tester.pumpAndSettle();

      expect(settings.currentSettings.appLockEnabled, isFalse);
      expect(find.text('On the Docket is locked'), findsNothing);
      expect(await appTakesFocus(tester), isTrue);
    });

    testWidgets('says so, and stays, when the lock cannot be turned off', (
      tester,
    ) async {
      await showLocked(tester);
      await answer(tester, OwnerCheckResult.noPasscode);
      await tester.runAsync(
        () => refuseTableWrites(
          database,
          database.userSettingsTable,
          TableWrite.update,
        ),
      );

      await tester.tap(find.text('Turn off the app lock and continue'));
      await tester.pumpAndSettle();

      expect(
        find.text('The app lock couldn’t be turned off. Try again.'),
        findsOneWidget,
      );
      expect(find.text('On the Docket is locked'), findsOneWidget);
      expect(await appTakesFocus(tester), isFalse);
    });
  });
}
