import 'dart:convert';

import '../core/constants/app_strings.dart';
import '../data/models/definition_base.dart';
import '../data/models/occurrence.dart';
import '../data/models/reminder.dart';
import '../data/models/task_definition.dart';
import '../data/models/user_settings.dart';
import '../shared/utils/date_utils.dart';
import '../shared/utils/day_order.dart';
import 'occurrence/in_force.dart';

/// The channel a notification posts on, by its platform id.
enum NotificationChannel {
  reminders('docket_reminders'),
  nudges('docket_nudges');

  const NotificationChannel(this.id);

  final String id;
}

/// A notification to schedule: stable id, content, fire time, channel.
class PlannedNotification {
  const PlannedNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.fireTime,
    required this.channel,
    this.payload,
  });

  final String id;
  final String title;
  final String body;
  final DateTime fireTime;
  final String? payload;
  final NotificationChannel channel;
}

/// Reminder policy over canonical occurrences. The scheduler decides
/// which occurrences to consider (the next few eligible per definition,
/// one-offs, moved anchors) and hands them here; this decides what fires.
///
/// - An absolute reminder fires once at its own instant: the definition's
///   own are planned once at the definition level and are not part of
///   what an occurrence inherits; one pinned on an occurrence fires
///   through the occurrence path. A one-off's own fire only while its
///   occurrence is reminder-eligible: not once it is cancelled, completed
///   or skipped.
/// - Relative and day-of reminders fire for reminder-eligible occurrences:
///   generated, not cancelled, for tasks not completed or skipped. A
///   relative reminder under an all-day placement is dormant, not deleted.
/// - The scheduler's definition set excludes archived definitions, so
///   nothing here reads the archive.
abstract final class ReminderPlanBuilder {
  /// Occurrences per definition that get occurrence reminders — a
  /// notification-slot policy, not a semantic bound.
  static const int recurringOccurrenceLimit = 3;

  /// Days of daily notifications scheduled ahead.
  static const int dailyNotificationDays = 7;

  /// Items listed by name in the docket notification.
  static const int docketItemLimit = 3;

  // ── Eligibility ─────────────────────────────────────────────────────

  static bool isReminderEligible(Occurrence o) {
    if (!o.isLive) return false;
    if (o.existenceSource == ExistenceSource.fact) return false;
    if (o is TaskOccurrence && o.isHandled) {
      return false;
    }
    return true;
  }

  // ── Occurrence reminders ────────────────────────────────────────────

  static List<PlannedNotification> collectOccurrenceReminders({
    required Iterable<Occurrence> occurrences,
    required DateTime now,
  }) {
    final result = <PlannedNotification>[];
    for (final o in occurrences) {
      if (!isReminderEligible(o)) continue;
      final reminders = o.reminders;
      for (var i = 0; i < reminders.length; i++) {
        final fireTime = computeFireTime(reminders[i], o.placement);
        if (fireTime == null || fireTime.isBefore(now)) continue;
        result.add(
          PlannedNotification(
            id: '${o.identity.key}_$i',
            title: o.title,
            body: formatReminderBody(reminders[i]),
            fireTime: fireTime,
            payload: buildPayload(
              type: o is TaskOccurrence ? 'task' : 'event',
              id: o.definitionId,
              date: o.placement.startDay,
            ),
            channel: NotificationChannel.reminders,
          ),
        );
      }
    }
    return result;
  }

  /// A relative reminder counts back from a timed placement's instant
  /// (dormant under an all-day one); a day-of reminder is its clock in its
  /// zone on the day the occurrence falls on there; an absolute reminder
  /// (one pinned on this occurrence) fires at its own instant.
  static DateTime? computeFireTime(Reminder reminder, Placement placement) =>
      switch (reminder) {
        RelativeReminder(:final minutesBefore) =>
          placement.isAllDay
              ? null
              : placement.startInstant.subtract(
                  Duration(minutes: minutesBefore),
                ),
        // A floating reminder counts the day in the phone's zone.
        DayOfReminder r => r.fireTimeFor(
          placement.dayIn(r.zone ?? AppDateUtils.deviceZone),
        ),
        AbsoluteReminder(:final fireTime) => fireTime,
      };

  // ── Absolute reminders ──────────────────────────────────────────────

  /// [oneOffOccurrences] holds each one-off's own occurrence, by
  /// definition id.
  static List<PlannedNotification> collectAbsoluteReminders({
    required Iterable<DefinitionBase> definitions,
    required Map<String, Occurrence> oneOffOccurrences,
    required DateTime now,
  }) {
    final result = <PlannedNotification>[];
    for (final d in definitions) {
      if (d.isOneOff) {
        final own = oneOffOccurrences[d.id];
        if (own == null || !isReminderEligible(own)) {
          continue;
        }
      }
      for (var i = 0; i < d.reminders.length; i++) {
        final r = d.reminders[i];
        if (r is! AbsoluteReminder || r.fireTime.isBefore(now)) continue;
        result.add(
          PlannedNotification(
            id: '${d.id}_abs_$i',
            title: InForce.on(d, now).title,
            body: AppStrings.reminder,
            fireTime: r.fireTime,
            payload: buildPayload(
              type: d is TaskDefinition ? 'task' : 'event',
              id: d.id,
              date: d.oneOff?.date,
            ),
            channel: NotificationChannel.reminders,
          ),
        );
      }
    }
    return result;
  }

  // ── Daily notifications ─────────────────────────────────────────────

  /// The daily summary lists the canonical day's occurrences, excluding
  /// cancelled events and handled or cancelled tasks; archived definitions are
  /// excluded by the caller's definition set. The overdue nudge repeats
  /// daily while any task is overdue.
  static List<PlannedNotification> collectDailyNotifications(
    UserSettings settings, {
    required DateTime now,
    required Map<DateTime, List<Occurrence>> occurrencesByDay,
    required int overdueCount,
  }) {
    final result = <PlannedNotification>[];
    final today = AppDateUtils.normalizeDate(now);

    if (settings.whatsOnTheDocketEnabled) {
      final hour = settings.whatsOnTheDocketTimeMinutes ~/ 60;
      final minute = settings.whatsOnTheDocketTimeMinutes % 60;
      for (var d = 0; d < dailyNotificationDays; d++) {
        final date = AppDateUtils.addDays(today, d);
        final fireTime = DateTime(
          date.year,
          date.month,
          date.day,
          hour,
          minute,
        );
        if (fireTime.isBefore(now)) continue;
        final events = <EventOccurrence>[];
        final tasks = <TaskOccurrence>[];
        for (final o in occurrencesByDay[date] ?? const <Occurrence>[]) {
          if (!o.isLive) continue;
          switch (o) {
            case EventOccurrence e:
              events.add(e);
            case TaskOccurrence t:
              if (!t.isHandled) tasks.add(t);
          }
        }
        if (events.isEmpty && tasks.isEmpty) continue;
        final dateStr = '${date.year}-${date.month}-${date.day}';
        result.add(
          PlannedNotification(
            id: 'wotd_$dateStr',
            title: "What's on the Docket",
            body: buildDocketBody(events, tasks, date),
            fireTime: fireTime,
            payload: buildPayload(type: 'whats_on_the_docket', date: date),
            channel: NotificationChannel.nudges,
          ),
        );
      }
    }

    if (settings.overdueNudgeEnabled && overdueCount > 0) {
      final hour = settings.overdueNudgeTimeMinutes ~/ 60;
      final minute = settings.overdueNudgeTimeMinutes % 60;
      for (var d = 0; d < dailyNotificationDays; d++) {
        final date = AppDateUtils.addDays(today, d);
        final fireTime = DateTime(
          date.year,
          date.month,
          date.day,
          hour,
          minute,
        );
        if (fireTime.isBefore(now)) continue;
        final dateStr = '${date.year}-${date.month}-${date.day}';
        result.add(
          PlannedNotification(
            id: 'overdue_$dateStr',
            title: AppStrings.overdueTasks,
            body:
                'You have ${AppStrings.plural(overdueCount, 'overdue task')}.',
            fireTime: fireTime,
            payload: buildPayload(type: 'overdue_nudge', date: today),
            channel: NotificationChannel.nudges,
          ),
        );
      }
    }
    return result;
  }

  // ── Formatting ──────────────────────────────────────────────────────

  static String formatReminderBody(Reminder reminder) => switch (reminder) {
    RelativeReminder(minutesBefore: 0) => 'Starting now',
    RelativeReminder(:final minutesBefore) =>
      'In ${Reminder.relativeLabel(minutesBefore)}',
    DayOfReminder(daysBefore: 0) => 'Reminder for today',
    DayOfReminder(daysBefore: 1) => 'Reminder for tomorrow',
    DayOfReminder(:final daysBefore) => 'Reminder in $daysBefore days',
    AbsoluteReminder() => AppStrings.reminder,
  };

  static String buildPayload({
    required String type,
    String? id,
    DateTime? date,
  }) {
    final map = <String, dynamic>{'type': type};
    if (id != null) map['id'] = id;
    if (date != null) map['date'] = date.toIso8601String();
    return json.encode(map);
  }

  static String buildDocketBody(
    List<EventOccurrence> events,
    List<TaskOccurrence> tasks,
    DateTime date,
  ) {
    final parts = <String>[];
    if (events.isNotEmpty) {
      final sorted = DayOrder.agenda(
        date,
        events,
        const [],
      ).whereType<EventOccurrence>().toList();
      final lines = <String>[
        for (final e in sorted.take(docketItemLimit))
          e.placement.isAllDay
              ? '${e.displayTitle(date)} (All Day)'
              : '${e.displayTitle(date)} (${AppDateUtils.formatTime(e.placement.startMinutes!)})',
      ];
      final overflow = sorted.length - docketItemLimit;
      if (overflow > 0) lines.add('+ $overflow more');
      parts.add('Events: ${lines.join(', ')}');
    }
    if (tasks.isNotEmpty) {
      final names = tasks.take(docketItemLimit).map((t) => t.title).toList();
      final overflow = tasks.length - docketItemLimit;
      if (overflow > 0) names.add('+ $overflow more');
      parts.add('Tasks: ${names.join(', ')}');
    }
    return parts.join('\n');
  }
}
