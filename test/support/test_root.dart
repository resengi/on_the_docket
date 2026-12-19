import 'dart:io';

import 'package:docket/app_root.dart';
import 'package:docket/data/security/database_vault.dart';
import 'package:docket/data/security/recovery_key_store.dart';
import 'package:docket/shared/navigation/notification_tap_router.dart';
import 'package:docket/shared/services/app_lock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'fake_notification_service.dart';

/// Readies what a planner's launch needs from the platform, once for a
/// test file: the device's zone, and the notification plugin.
void prepareLaunches(TestWidgetsFlutterBinding binding) {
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
}

/// A root controller as the app starts, on the planner files in
/// [directory] and the keys in [keyStore], with [appLock].
RootController startTestApp({
  required Directory directory,
  required RecoveryKeyStore keyStore,
  required AppLock appLock,
}) {
  final notifications = FakeNotificationService();
  return RootController(
    vault: DatabaseVault(directory: directory, keyStore: keyStore),
    keyStore: keyStore,
    notificationService: notifications,
    tapRouter: NotificationTapRouter(notifications),
    appLock: appLock,
  );
}
