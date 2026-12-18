import 'package:recurrence_kit/recurrence_kit.dart';

import '../../core/constants/app_strings.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/schedule.dart';
import '../../domain/draft_timing.dart';
import '../../domain/occurrence/schedule_chain.dart';
import 'date_utils.dart';
import 'field_change.dart';

/// The words a surface uses for a timing, a recurrence, a series' count
/// line and a date field.
abstract final class EditorText {
  /// FieldState for a nullable date: short display, normalized-ISO
  /// signature (year-safe). Shared by both editors' dirty-check maps.
  static FieldState dateFieldState(DateTime? value) => (
    display: value == null ? null : AppDateUtils.formatShortDate(value),
    signature: value == null
        ? ''
        : AppDateUtils.normalizeDate(value).toIso8601String(),
  );

  /// A timing in words: "All Day", "5:00 PM" for a point, "9:00 AM – 10:00 AM";
  /// [withDays] adds the days it covers ("All Day · 3 days", "(+1 day)"),
  /// which a row placed on its day leaves out.
  static String describeTiming(
    OccurrenceTiming timing, {
    bool withDays = true,
  }) => switch (timing) {
    AllDayTiming(:final spanDays) =>
      spanDays == 0 || !withDays
          ? AppStrings.allDay
          : '${AppStrings.allDay} · ${spanDays + 1} days',
    // A point in time (a task's due time) is one clock, not a range.
    TimedTiming(:final startMinutes, isPoint: true) => AppDateUtils.formatTime(
      startMinutes,
    ),
    TimedTiming(:final startMinutes, :final endMinutes, :final endDayOffset) =>
      '${AppDateUtils.formatTime(startMinutes)} – ${AppDateUtils.formatTime(endMinutes)}'
          '${withDays && endDayOffset > 0 ? ' (+${AppStrings.plural(endDayOffset, 'day')})' : ''}',
  };

  /// A draft's length in words: "1 hour", "1 hour 30 min", "2 days 1 hour",
  /// "3 days" (the Duration row).
  static String describeLength(DraftTiming draft) {
    if (draft.allDay) {
      return AppStrings.plural(draft.spanDays + 1, 'day');
    }
    final minutes = draft.durationMinutes;
    final days = minutes ~/ minutesPerDay;
    final hours = minutes % minutesPerDay ~/ 60;
    final rest = minutes % 60;
    return [
      if (days > 0) AppStrings.plural(days, 'day'),
      if (hours > 0) AppStrings.plural(hours, 'hour'),
      if (rest > 0) '$rest min',
    ].join(' ');
  }

  /// The kit's own description of [rule], which includes its end.
  static String describeRecurrence(RecurrenceRule rule) => rule.displayText;

  // ── Occurrence counts for the series editor ─────────────────────────

  /// The "N total · M remaining" line under the recurrence picker and its
  /// per-window breakdown, for the chain the save would write.
  static ({String line, String tooltip}) describeChainCounts(
    RecurringSchedule draft,
  ) {
    final today = AppDateUtils.today;
    final counts = ScheduleChain.counts(draft, today);
    final line = counts.total == null
        ? 'Ongoing${counts.remaining == null ? '' : ' · ${counts.remaining} remaining'}'
        : '${counts.total} total · ${counts.remaining} remaining';
    final tooltip = [
      for (final w in counts.windows)
        '${AppDateUtils.describeInterval(w.window.start, w.window.end)}: '
            '${w.window.rule.displayText}'
            '${w.total == null ? '' : ' · ${AppStrings.plural(w.total!, 'occurrence')}'}'
            '${w.remaining == null ? '' : ' (${w.remaining} remaining)'}',
    ].join('\n');
    return (line: line, tooltip: tooltip);
  }

  /// How many scheduled anchors [draft] has in `[start, end]`, pause not
  /// consulted — what the pause editor reports for a range.
  static int countScheduledAnchors(
    RecurringSchedule draft,
    DateTime start,
    DateTime end,
  ) => ScheduleChain.generatedAnchorsInRange(draft, start, end).length;
}
