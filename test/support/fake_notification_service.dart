import 'package:docket/data/services/notification_service.dart';
import 'package:docket/domain/reminder_plan_builder.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

/// A notification as it was handed to the system.
typedef ScheduledNotification = ({
  String title,
  String body,
  NotificationChannel channel,
});

/// A [NotificationService] that schedules nothing, for a planner started in
/// a test, and records what it was asked to schedule.
class FakeNotificationService extends Fake implements NotificationService {
  /// The notifications asked for since the last cancel.
  final scheduled = <ScheduledNotification>[];

  /// The plugin the planner's notification taps reach.
  @override
  final FlutterLocalNotificationsPlugin plugin =
      FlutterLocalNotificationsPlugin();

  @override
  void configureNotificationTapHandler(void Function(String?)? callback) {}

  @override
  Future<void> cancelAllNotifications() async => scheduled.clear();

  @override
  Future<void> scheduleReminder({
    required String id,
    required String title,
    required String body,
    required DateTime dateTime,
    required NotificationChannel channel,
    String? payload,
  }) async => scheduled.add((title: title, body: body, channel: channel));
}
