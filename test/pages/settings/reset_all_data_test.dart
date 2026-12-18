import 'package:docket/app.dart';
import 'package:docket/core/constants/app_strings.dart';
import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/models/task_label.dart';
import 'package:docket/data/repositories/docket_repository.dart';
import 'package:docket/data/security/old_planners.dart';
import 'package:docket/domain/reminder_plan_builder.dart';
import 'package:docket/pages/settings/controllers/data_transfer_controller.dart';
import 'package:docket/providers/notification_provider.dart';
import 'package:docket/providers/settings_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:timezone/data/latest.dart' as tz;

import '../../support/fake_notification_service.dart';
import '../../support/fake_old_planners.dart';
import '../../support/home_label.dart';
import '../../support/refused_writes.dart';
import '../../support/test_planner.dart';

void main() {
  late List<OldPlanner> setAside;
  late FakeOldPlanners oldPlanners;
  late FakeNotificationService notificationService;
  late NotificationProvider notifications;
  late TestPlanner planner;
  late AppDatabase database;
  late DocketRepository repository;
  late SettingsProvider settings;

  setUpAll(() async {
    tz.initializeTimeZones();
    setAside = await twoOldPlanners();
  });

  setUp(() async {
    notificationService = FakeNotificationService();
    notifications = NotificationProvider(
      notificationService: notificationService,
    );
    planner = await TestPlanner.open(
      notificationService: notifications.service,
    );
    database = planner.database;
    repository = planner.repository;
    settings = planner.settings;
  });

  /// Shows a button that starts Settings' Reset All Data, with [planners]
  /// set aside on the phone, and a planner holding a label, a setting
  /// changed from its default and a reminder.
  Future<void> showReset(WidgetTester tester, List<OldPlanner> planners) async {
    oldPlanners = FakeOldPlanners(planners);
    final controller = DataTransferController(repository: repository);
    addTearDown(controller.dispose);
    await repository.saveLabel(TaskLabel.fromJson(homeLabel));
    await settings.updateSettings((s) => s.copyWith(animationsEnabled: false));
    notificationService.scheduled.add((
      title: 'Reminder',
      body: '',
      channel: NotificationChannel.reminders,
    ));

    await tester.pumpWidget(
      Provider<OldPlanners>.value(
        value: oldPlanners,
        child: GateApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => controller.resetAllData(
                  context,
                  settings,
                  notifications,
                  () {},
                ),
                child: const Text(AppStrings.resetAllData),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Resets, typing RESET, before the planner's reminder sync after the
  /// change has run.
  Future<void> confirmReset(WidgetTester tester) async {
    await tester.tap(find.text(AppStrings.resetAllData));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'RESET');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, AppStrings.reset));
    await tester.pumpAndSettle();
  }

  /// Resets, typing RESET, then lets the planner's reload and reminder
  /// sync after the change run.
  Future<void> reset(WidgetTester tester) async {
    await confirmReset(tester);
    await letChangesSettle(tester);
  }

  List<String> labelNames() => [
    for (final label in repository.getAllLabels()) label.name,
  ];

  testWidgets('names the old planners, and deletes them with the data, the '
      'settings and the reminders', (tester) async {
    await showReset(tester, setAside);

    await tester.tap(find.text(AppStrings.resetAllData));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This will permanently delete all tasks, events, notes, labels and '
        'settings, empty the Trash, and delete the 2 old planners set aside '
        'on this phone. This cannot be undone: to keep anything, first '
        'bring back what you want from them, then export a backup.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text(AppStrings.cancel));
    await tester.pumpAndSettle();
    expect(oldPlanners.planners, setAside);
    expect(labelNames(), ['Home']);

    await confirmReset(tester);
    // The reset cancels the reminders itself, before the reminder sync.
    expect(notificationService.scheduled, isEmpty);
    await letChangesSettle(tester);

    expect(oldPlanners.planners, isEmpty);
    expect(labelNames(), isEmpty);
    expect(settings.settings.animationsEnabled, isTrue);
    expect(notificationService.scheduled, isEmpty);
    expect(find.text('All data has been reset'), findsOneWidget);
  });

  testWidgets('keeps the Analytics widgets', (tester) async {
    await showReset(tester, setAside);
    await database
        .into(database.analyticsWidgets)
        .insert(
          AnalyticsWidgetsCompanion.insert(
            id: '3f9b6a52-1c7e-4d2b-9a41-8e0f5c2d7b63',
            title: 'Tasks done',
            queryJson: '{}',
            displayJson: '{}',
            dateRangeModeJson: '{}',
            createdAt: DateTime(2026, 12, 1, 9),
            updatedAt: DateTime(2026, 12, 1, 9),
          ),
        );

    await reset(tester);

    expect(labelNames(), isEmpty);
    expect(
      [
        for (final widget
            in await database.select(database.analyticsWidgets).get())
          widget.title,
      ],
      ['Tasks done'],
    );
    expect(find.text('All data has been reset'), findsOneWidget);
  });

  testWidgets('names the one old planner', (tester) async {
    await showReset(tester, [setAside.first]);

    await tester.tap(find.text(AppStrings.resetAllData));
    await tester.pumpAndSettle();

    expect(
      find.textContaining(
        'and delete the old planner set aside on this phone. This cannot be '
        'undone: to keep anything, first bring back what you want from it, '
        'then export a backup.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('names no old planners when the phone has none', (tester) async {
    await showReset(tester, []);

    await tester.tap(find.text(AppStrings.resetAllData));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This will permanently delete all tasks, events, notes, labels and '
        'settings, and empty the Trash. This cannot be undone: export a '
        'backup first if you want to keep anything.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('resets nothing when the old planners cannot be listed', (
    tester,
  ) async {
    await showReset(tester, setAside);
    oldPlanners.refuseListing = true;

    await tester.tap(find.text(AppStrings.resetAllData));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Could not reset the data.'), findsOneWidget);
    expect(labelNames(), ['Home']);
    expect(settings.settings.animationsEnabled, isFalse);
    expect(notificationService.scheduled, isNotEmpty);
    expect(oldPlanners.planners, setAside);
  });

  testWidgets('keeps the data, the settings, the reminders and the old '
      'planners when the data cannot be cleared', (tester) async {
    await showReset(tester, setAside);
    await refuseTableWrites(database, database.taskLabels, TableWrite.delete);

    await reset(tester);

    expect(find.text('Could not reset the data.'), findsOneWidget);
    expect(labelNames(), ['Home']);
    expect(settings.settings.animationsEnabled, isFalse);
    expect(notificationService.scheduled, isNotEmpty);
    expect(oldPlanners.planners, setAside);
  });

  testWidgets('says when the settings could not be reset', (tester) async {
    await showReset(tester, setAside);
    await refuseTableWrites(
      database,
      database.userSettingsTable,
      TableWrite.update,
    );

    await reset(tester);

    expect(labelNames(), isEmpty);
    expect(oldPlanners.planners, isEmpty);
    expect(
      find.text('The data was cleared, but the settings could not be reset.'),
      findsOneWidget,
    );
  });

  testWidgets('says when the old planners could not be deleted', (
    tester,
  ) async {
    await showReset(tester, setAside);
    oldPlanners.refuseDeletes = true;

    await reset(tester);

    expect(labelNames(), isEmpty);
    expect(notificationService.scheduled, isEmpty);
    expect(
      find.text(
        'The data was cleared, but the old planners could not all be '
        'deleted.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('says when neither the settings could be reset nor the old '
      'planners deleted', (tester) async {
    await showReset(tester, setAside);
    await refuseTableWrites(
      database,
      database.userSettingsTable,
      TableWrite.update,
    );
    oldPlanners.refuseDeletes = true;

    await reset(tester);

    expect(labelNames(), isEmpty);
    expect(
      find.text(
        'The data was cleared, but the settings could not be reset and the '
        'old planners could not all be deleted.',
      ),
      findsOneWidget,
    );
  });
}
