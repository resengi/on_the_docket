import '../../core/constants/app_strings.dart';
import '../../domain/occurrence/occurrence_projector.dart';
import '../../domain/reminder_plan_builder.dart';
import '../../shared/utils/date_utils.dart';
import '../models/definition_base.dart';
import '../models/occurrence.dart';
import '../models/occurrence_records.dart';
import '../models/user_settings.dart';
import 'notification_service.dart';
import 'occurrence_loader.dart';
import 'storage_service.dart';

/// Bridges persisted state and the OS notification system. The single
/// public method [syncAllReminders] is idempotent: it cancels every
/// pending notification and re-schedules from current state, the overdue
/// count the nudge states asked of [overdueCount] at that instant.
///
/// Which occurrences are considered is decided here, without a horizon:
/// for each definition the next [ReminderPlanBuilder.recurringOccurrenceLimit]
/// eligible occurrences from today by the schedule's own walk, among them
/// the one-off's occurrence and past anchors their own records place in the
/// future. What fires is decided by [ReminderPlanBuilder].
class ReminderScheduler {
  ReminderScheduler({
    required NotificationService notificationService,
    required StorageService storageService,
    required UserSettings Function() getSettings,
    required Future<int> Function(DateTime now) overdueCount,
  }) : _notifications = notificationService,
       _storage = storageService,
       _loader = OccurrenceLoader(storage: storageService),
       _getSettings = getSettings,
       _overdueCount = overdueCount;

  final NotificationService _notifications;
  final StorageService _storage;
  final OccurrenceLoader _loader;
  final UserSettings Function() _getSettings;
  final Future<int> Function(DateTime now) _overdueCount;

  bool _syncing = false;
  bool _syncPending = false;

  /// iOS caps pending notifications at 64; leave a margin.
  static const int _maxTotalSlots = 62;

  /// Concurrent calls are serialized: a sync requested during a sync
  /// queues one follow-up pass so the latest state is always applied.
  Future<void> syncAllReminders() async {
    if (_syncing) {
      _syncPending = true;
      return;
    }
    _syncing = true;
    try {
      await _doSync();
    } finally {
      _syncing = false;
      if (_syncPending) {
        _syncPending = false;
        await syncAllReminders();
      }
    }
  }

  /// Plans every notification from the current state, then replaces the
  /// scheduled ones with the plan: a read that fails throws before anything
  /// is cancelled, so the scheduled notifications stay as they were.
  Future<void> _doSync() async {
    final now = AppDateUtils.now();
    final today = AppDateUtils.normalizeDate(now);
    final settings = _getSettings();
    final overdueCount = await _overdueCount(now);

    final definitions = (await _loader.loadDefinitions())
        .where((d) => !d.isArchived)
        .toList();

    final upcoming = await _upcomingOccurrences(definitions, today);
    final week = await _loader.occurrencesBetween(
      today,
      AppDateUtils.addDays(
        today,
        ReminderPlanBuilder.dailyNotificationDays - 1,
      ),
      definitions: definitions,
    );

    final pending = <PlannedNotification>[
      ...ReminderPlanBuilder.collectOccurrenceReminders(
        occurrences: upcoming,
        now: now,
      ),
      ...ReminderPlanBuilder.collectAbsoluteReminders(
        definitions: definitions,
        oneOffOccurrences: await _loader.oneOffOccurrences(definitions),
        now: now,
      ),
      ...ReminderPlanBuilder.collectDailyNotifications(
        settings,
        now: now,
        occurrencesByDay: OccurrenceProjector.byDay(
          week,
          today,
          AppDateUtils.addDays(
            today,
            ReminderPlanBuilder.dailyNotificationDays - 1,
          ),
        ),
        overdueCount: overdueCount,
      ),
    ]..sort((a, b) => a.fireTime.compareTo(b.fireTime));

    final hideDetails = settings.hideNotificationDetails;
    await _notifications.cancelAllNotifications();
    for (final n in pending.take(_maxTotalSlots)) {
      var title = n.title;
      var body = n.body;
      if (hideDetails) {
        body = AppStrings.hiddenNotificationBody;
        if (n.channel != NotificationChannel.nudges) {
          title = AppStrings.hiddenReminderTitle;
        }
      }
      await _notifications.scheduleReminder(
        id: n.id,
        title: title,
        body: body,
        dateTime: n.fireTime,
        payload: n.payload,
        channel: n.channel,
      );
    }
  }

  /// The occurrences that can carry an occurrence reminder from [today]
  /// on, per definition: the next few eligible scheduled anchors — walked
  /// from the earliest anchor a series rule could place on or after today,
  /// so a forward-shifted past anchor is not missed — the one-off's
  /// occurrence, and past anchors their own records place in the future.
  /// Records are fetched once from that earliest anchor forward, plus every
  /// row that places its occurrence itself.
  Future<List<Occurrence>> _upcomingOccurrences(
    List<DefinitionBase> definitions,
    DateTime today,
  ) async {
    final (walkStart, _) = OccurrenceProjector.anchorFetchWindow(
      definitions,
      today,
      today,
    );
    final recordsByDefinition = <String, Map<DateTime, OccurrenceRecord>>{};
    for (final r in await _storage.fetchRecords(start: walkStart)) {
      (recordsByDefinition[r.definitionId] ??= {})[r.anchorDate] = r;
    }

    final out = <Occurrence>[];
    for (final d in definitions) {
      // The next few scheduled and one-off occurrences that start today or
      // later and can carry a reminder.
      out.addAll(
        OccurrenceProjector.walkFrom(
              d,
              from: today,
              records: recordsByDefinition[d.id] ?? const {},
              zone: AppDateUtils.deviceZone,
            )
            .where(
              (o) =>
                  !o.placement.startDay.isBefore(today) &&
                  ReminderPlanBuilder.isReminderEligible(o),
            )
            .take(ReminderPlanBuilder.recurringOccurrenceLimit),
      );
    }
    return out;
  }
}
