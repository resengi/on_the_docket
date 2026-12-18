import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../data/json_reader.dart';
import '../../data/services/notification_service.dart';
import '../utils/date_utils.dart';
import 'pending_navigation.dart';

/// Sends notification taps to the running planner, which opens the day a
/// reminder is about.
///
/// One router serves the whole process: the planner it routes to is
/// attached when it starts and detached when it closes, and the last tap
/// that arrives in between waits in the [NotificationService] for the next
/// one.
class NotificationTapRouter {
  NotificationTapRouter(this._service);

  final NotificationService _service;

  /// Whether a tap has been routed. Some platforms deliver the tap that
  /// launched the app both through the live callback and through the
  /// launch details; this keeps the launch details from routing it twice.
  bool _tapRouted = false;

  /// Whether the launch details have been read: they describe the launch,
  /// so only the first planner to start reads them.
  bool _launchDetailsRead = false;

  /// Routes taps to the planner whose pages [navigatorKey] holds: the open
  /// pages are left through their own pop guards and, at the root,
  /// [openDayRequest] is set, which switches the planner to the Home tab and
  /// opens the day from its calendar cell.
  void attach({
    required GlobalKey<NavigatorState> navigatorKey,
    required ValueNotifier<DateTime?> openDayRequest,
    required PendingNavigations requests,
  }) {
    void route(String? payload) =>
        _route(payload, navigatorKey, openDayRequest, requests);

    _service.configureNotificationTapHandler(route);
    if (_launchDetailsRead) return;
    _launchDetailsRead = true;
    // Read after the next frame: a tap the live callback has routed by then
    // isn't routed again, and a planner not yet showing its home screen
    // takes the request when it does.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (_tapRouted) return;
      final launchDetails = await _service.plugin
          .getNotificationAppLaunchDetails();
      if (launchDetails == null || !launchDetails.didNotificationLaunchApp) {
        return;
      }
      route(launchDetails.notificationResponse?.payload);
    });
  }

  /// Holds the last tap until the next [attach].
  void detach() => _service.configureNotificationTapHandler(null);

  void _route(
    String? payload,
    GlobalKey<NavigatorState> navigatorKey,
    ValueNotifier<DateTime?> openDayRequest,
    PendingNavigations requests,
  ) {
    if (payload == null) return;
    final date = _dateOf(payload);
    if (date == null) return;

    _tapRouted = true;
    // Before the navigator exists (a cold start's replayed tap) nothing is
    // open to leave: the request waits for the home screen.
    unawaited(
      PendingNavigation.route(
        navigatorKey.currentState,
        requests,
        () => openDayRequest.value = date,
      ),
    );
  }

  /// The day a notification payload names, read through the reader: its
  /// `date` as the planner writes it (an ISO instant), or now when absent;
  /// null when the payload cannot be read, and the tap does nothing.
  static DateTime? _dateOf(String payload) {
    try {
      final data = JsonReader.element(json.decode(payload), 'payload');
      return JsonReader.optionalInstant(data, 'date', 'payload') ??
          AppDateUtils.now();
    } on FormatException {
      return null;
    }
  }
}
