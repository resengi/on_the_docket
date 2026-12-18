import 'dart:io';

import 'package:docket/app.dart';
import 'package:docket/app_root.dart';
import 'package:docket/data/security/database_vault.dart';
import 'package:docket/pages/security/recovery_page.dart';
import 'package:docket/shared/navigation/notification_tap_router.dart';
import 'package:docket/shared/services/app_lock.dart';
import 'package:docket/shared/widgets/action_row.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_notification_service.dart';
import '../../support/fake_recovery_key_store.dart';

void main() {
  late Directory directory;

  setUp(() => directory = Directory.systemTemp.createTempSync('recovery_'));
  tearDown(() => directory.deleteSync(recursive: true));

  /// Shows the recovery screen for a planner that is [damaged] or whose
  /// key is missing.
  Future<RootController> showRecovery(
    WidgetTester tester, {
    required bool damaged,
  }) async {
    final store = FakeRecoveryKeyStore();
    final notifications = FakeNotificationService();
    final lock = AppLock(clock: () async => Duration.zero);
    addTearDown(lock.dispose);
    final root = RootController(
      vault: DatabaseVault(directory: directory, keyStore: store),
      keyStore: store,
      notificationService: notifications,
      tapRouter: NotificationTapRouter(notifications),
      appLock: lock,
    );
    await tester.pumpWidget(
      GateApp(
        home: RecoveryPage(controller: root, damaged: damaged),
      ),
    );
    return root;
  }

  List<String> offered(WidgetTester tester) => [
    for (final row in tester.widgetList<ActionRow>(find.byType(ActionRow)))
      row.label,
  ];

  testWidgets(
    'for a planner whose key is missing, offers the key, a backup and a '
    'fresh start',
    (tester) async {
      await showRecovery(tester, damaged: false);

      expect(find.text('Unlock your planner'), findsOneWidget);
      expect(offered(tester), [
        'Enter your recovery key',
        'Restore an encrypted backup',
        'Start over',
      ]);
    },
  );

  testWidgets('for a damaged planner, offers a backup and a fresh start, '
      'not the key', (tester) async {
    await showRecovery(tester, damaged: true);

    expect(find.text('Your planner can’t be read'), findsOneWidget);
    expect(offered(tester), ['Restore an encrypted backup', 'Start over']);
  });

  testWidgets('cancelling Start over changes nothing', (tester) async {
    final root = await showRecovery(tester, damaged: false);

    await tester.tap(find.text('Start over'));
    await tester.pumpAndSettle();
    expect(find.text('Start over?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Start over?'), findsNothing);
    expect(root.stage, isA<BusyStage>());
    expect(directory.listSync(), isEmpty);
  });

  group('starting over says where the planner goes', () {
    const whereItGoes =
        'its file stays on this phone as an old planner, under Settings > '
        'Privacy & Security > Old Planners.';
    const bringBack = 'you can bring its data back from there';

    Future<void> askToStartOver(WidgetTester tester) async {
      await tester.tap(find.text('Start over'));
      await tester.pumpAndSettle();
    }

    testWidgets('and how its data comes back with its key', (tester) async {
      await showRecovery(tester, damaged: false);

      await askToStartOver(tester);

      expect(find.textContaining(whereItGoes), findsOneWidget);
      expect(find.textContaining(bringBack), findsOneWidget);
    });

    testWidgets('and, when it is damaged, does not offer its data back', (
      tester,
    ) async {
      await showRecovery(tester, damaged: true);

      await askToStartOver(tester);

      expect(find.textContaining(whereItGoes), findsOneWidget);
      expect(find.textContaining(bringBack), findsNothing);
    });
  });
}
