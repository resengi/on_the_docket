import 'package:docket/core/constants/app_strings.dart';
import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/models/event_definition.dart';
import 'package:docket/data/models/occurrence_state.dart';
import 'package:docket/data/models/reminder.dart';
import 'package:docket/data/models/schedule.dart';
import 'package:docket/data/models/user_settings.dart';
import 'package:docket/data/services/reminder_scheduler.dart';
import 'package:docket/data/services/storage_service.dart';
import 'package:docket/domain/reminder_plan_builder.dart';
import 'package:docket/shared/utils/date_utils.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;

import '../../support/fake_notification_service.dart';

void main() {
  late AppDatabase database;
  late FakeNotificationService notifications;

  /// The details an event in the planner holds, none of which may show
  /// with Hide Details on.
  const details = ['Dentist with Sam', 'Bring the forms', 'Elm Street'];

  setUpAll(tz.initializeTimeZones);

  setUp(() async {
    AppDateUtils.now = () => DateTime(2027, 3, 1, 7);
    database = AppDatabase(NativeDatabase.memory());
    notifications = FakeNotificationService();
    // An event tomorrow at 10:00, with a reminder half an hour before.
    await StorageService(db: database).saveEvent(
      EventDefinition.create(
        fields: EventFields(
          title: details[0],
          description: details[1],
          labelId: null,
          location: details[2],
        ),
        timing: TimedTiming(startMinutes: 600, durationMinutes: 60, zone: null),
        schedule: OneOffSchedule(date: DateTime(2027, 3, 2)),
        reminders: [RelativeReminder(minutesBefore: 30)],
      ),
    );
  });

  tearDown(() async {
    AppDateUtils.now = DateTime.now;
    await database.close();
  });

  /// Schedules every notification with the morning summary and the
  /// overdue nudge on, and Hide Details as [hideDetails] says.
  Future<List<ScheduledNotification>> schedule({
    required bool hideDetails,
  }) async {
    await ReminderScheduler(
      notificationService: notifications,
      storageService: StorageService(db: database),
      getSettings: () => UserSettings(
        hideNotificationDetails: hideDetails,
        whatsOnTheDocketEnabled: true,
        whatsOnTheDocketTimeMinutes: 8 * 60,
        overdueNudgeEnabled: true,
        overdueNudgeTimeMinutes: 18 * 60,
      ),
      overdueCount: (_) async => 2,
    ).syncAllReminders();
    return notifications.scheduled;
  }

  bool showsADetail(ScheduledNotification n) =>
      details.any((d) => n.title.contains(d) || n.body.contains(d));

  test('without Hide Details, the notifications name the event', () async {
    final scheduled = await schedule(hideDetails: false);

    expect(
      scheduled.map((n) => n.channel).toSet(),
      NotificationChannel.values.toSet(),
    );
    expect(scheduled.where(showsADetail), isNotEmpty);
  });

  test('Hide Details keeps every detail out of every notification', () async {
    final scheduled = await schedule(hideDetails: true);

    expect(
      scheduled.map((n) => n.channel).toSet(),
      NotificationChannel.values.toSet(),
    );
    expect(scheduled.where(showsADetail), isEmpty);
    for (final n in scheduled) {
      expect(n.body, AppStrings.hiddenNotificationBody);
    }
    expect(
      scheduled
          .where((n) => n.channel == NotificationChannel.reminders)
          .map((n) => n.title)
          .toSet(),
      {AppStrings.hiddenReminderTitle},
    );
    expect(
      scheduled
          .where((n) => n.channel == NotificationChannel.nudges)
          .map((n) => n.title)
          .toSet(),
      {"What's on the Docket", AppStrings.overdueTasks},
    );
  });
}
