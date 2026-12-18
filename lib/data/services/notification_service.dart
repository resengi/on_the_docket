import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../../core/constants/app_strings.dart';
import '../../domain/reminder_plan_builder.dart';
import '../../shared/utils/date_utils.dart';

class NotificationService with WidgetsBindingObserver {
  NotificationService._({required this.plugin}) {
    WidgetsBinding.instance.addObserver(this);
  }

  final FlutterLocalNotificationsPlugin plugin;

  static Future<NotificationService> create() async {
    final plugin = FlutterLocalNotificationsPlugin();
    final service = NotificationService._(plugin: plugin);
    await service._initialize();
    return service;
  }

  Future<void> _initialize() async {
    tz.initializeTimeZones();
    await _syncZone();

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await plugin.initialize(
      settings: const InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      ),
      onDidReceiveNotificationResponse: _onNotificationTap,
    );
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    super.didChangeLocales(locales);
    _syncZone();
  }

  /// The phone's zone as the local one. What is set stays on failure:
  /// UTC, which loading the time zone database sets, until the first
  /// success.
  Future<void> _syncZone() async {
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
    } on Exception catch (_) {
      // Best effort; the zone already set stays.
    }
  }

  /// A notification's id from its key: FNV-1a over the key's code units,
  /// in 31 bits. The OS keeps a scheduled notification's id across app
  /// updates, so the id must not depend on `String.hashCode`, which the
  /// SDK does not promise to keep stable.
  static int _notificationId(String key) {
    var hash = 0x811C9DC5;
    for (final unit in key.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }

  void Function(String?)? _notificationTapCallback;

  /// The latest tap payload delivered while no handler was configured.
  ///
  /// On a cold start the plugin can invoke [_onNotificationTap] as soon
  /// as it is initialized — before the app has wired a handler — and no
  /// handler is configured while the planner is not running. The payload
  /// is held here and replayed once a handler is configured; a later tap
  /// in the meantime replaces it.
  String? _pendingTapPayload;

  /// Sends notification taps to [callback]; a null [callback] holds the
  /// latest tap until a handler is configured again.
  void configureNotificationTapHandler(void Function(String?)? callback) {
    _notificationTapCallback = callback;
    final pending = _pendingTapPayload;
    if (callback != null && pending != null) {
      _pendingTapPayload = null;
      callback(pending);
    }
  }

  void _onNotificationTap(NotificationResponse response) {
    final callback = _notificationTapCallback;
    if (callback == null) {
      _pendingTapPayload = response.payload;
      return;
    }
    callback(response.payload);
  }

  /// Asks the system to let the app show notifications, and says whether
  /// it may. False on a platform other than iOS and Android.
  Future<bool> requestPermissions() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final androidPlugin = plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await androidPlugin?.requestNotificationsPermission() ?? false;
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      final iosPlugin = plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      return await iosPlugin?.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
    }
    return false;
  }

  /// Whether the system lets the app show notifications. False on a
  /// platform other than iOS and Android.
  Future<bool> arePermissionsGranted() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final androidPlugin = plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      return await androidPlugin?.areNotificationsEnabled() ?? false;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final iosPlugin = plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      final perms = await iosPlugin?.checkPermissions();
      return perms?.isEnabled ?? false;
    }
    return false;
  }

  Future<void> scheduleReminder({
    required String id,
    required String title,
    required String body,
    required DateTime dateTime,
    required NotificationChannel channel,
    String? payload,
  }) async {
    final scheduledDate = tz.TZDateTime.from(dateTime, tz.local);
    if (scheduledDate.isBefore(
      tz.TZDateTime.from(AppDateUtils.now(), tz.local),
    )) {
      return;
    }

    await plugin.zonedSchedule(
      id: _notificationId(id),
      title: title,
      body: body,
      scheduledDate: scheduledDate,
      notificationDetails: _details(channel),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      payload: payload,
    );
  }

  static const _ios = DarwinNotificationDetails(
    presentAlert: true,
    presentBadge: true,
    presentSound: true,
  );

  static NotificationDetails _details(NotificationChannel channel) =>
      NotificationDetails(
        android: switch (channel) {
          NotificationChannel.reminders => AndroidNotificationDetails(
            channel.id,
            AppStrings.reminders,
            channelDescription: 'Event and task reminders',
            importance: Importance.high,
            priority: Priority.high,
            playSound: true,
            enableVibration: true,
            icon: '@mipmap/ic_launcher',
          ),
          NotificationChannel.nudges => AndroidNotificationDetails(
            channel.id,
            "What's on the Docket & Overdue Nudges",
            channelDescription: "What's on the Docket & overdue nudges",
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
            playSound: true,
            icon: '@mipmap/ic_launcher',
          ),
        },
        iOS: _ios,
      );

  Future<void> cancelAllNotifications() => plugin.cancelAll();

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
  }
}
