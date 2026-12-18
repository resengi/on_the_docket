import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:hand_drawn_analytics/hand_drawn_analytics.dart'
    show BridgeError, BridgeResult, SingleResult, WidgetQueryRunner;

import '../../../shared/utils/date_utils.dart';
import '../docket_source_catalog.dart';

/// Immutable view model the OverviewCard renders. The service produces
/// these; the card consumes them. No Flutter types live here.
class OverviewSummary {
  const OverviewSummary({
    required this.completed,
    required this.completedDelta,
    required this.skipped,
    required this.overdue,
    required this.events,
    required this.completionRate,
    required this.bestStreak,
  });

  final int completed;
  final int completedDelta;
  final int skipped;
  final int overdue;
  final int events;
  final double completionRate;
  final int bestStreak;
}

/// Composes the fixed "Last 7 Days" overview: issues the summary
/// queries against the shared `WidgetQueryRunner` and reduces the
/// results into a single [OverviewSummary]. No Flutter, no lifecycle —
/// the card owns load-state and discards a stale result.
///
/// The window is the last seven days; the overview does not follow the
/// page-level date range. The card reloads it on the controller's data
/// changes.
class OverviewAnalyticsService {
  OverviewAnalyticsService(this._runner);

  final WidgetQueryRunner _runner;

  /// Runs the full overview composition. Returns `Ok(summary)` on
  /// success, or `Err(error)` if a query failed or another [Exception]
  /// was thrown; an [Error] propagates. The card renders these as two
  /// distinct UI states: the `Ok` branch shows metrics (including
  /// honest zeros), the `Err` branch shows the failed-read widget
  /// (`LoadFailure`) — keeping "query ran and counters happen to be zero"
  /// distinct from "something threw."
  Future<Result<OverviewSummary, Object>> load() async {
    // Compute the two windows. "Current" is a rolling 7-day window
    // ending today; "prior" is the 7-day window immediately before.
    //
    // Both ranges are in toolkit half-open form `(startInclusive,
    // endExclusive)`, matching what the runner expects for `pageRange`
    // and what the executor expects for `dateRange`. `tomorrow` is the
    // exclusive end of the current window — start-of-day after today —
    // so the current window is `[sevenAgo, tomorrow)` and includes
    // today. The prior window's exclusive end is `sevenAgo` itself,
    // so the two windows tile cleanly with no day overlap or gap.
    //
    // Calendar arithmetic via `DateTime(y, m, d+/-N)` rather than
    // `Duration` math: `Duration(days: N)` is N×24 hours of real time,
    // which mis-counts across DST transitions. Calendar arithmetic is
    // DST-agnostic by construction.
    final today = AppDateUtils.today;
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final sevenAgo = DateTime(today.year, today.month, today.day - 6);
    final fourteenAgo = DateTime(today.year, today.month, today.day - 13);

    final currentRange = (sevenAgo, tomorrow);
    final priorRange = (fourteenAgo, sevenAgo);

    try {
      // Current period counts: completions on their completed-on day, skipped
      // and overdue days on their shown day.
      final currentCompletedF = _countTasks(
        source: DocketSourceCatalog.completionsSourceId,
        range: currentRange,
        today: today,
        status: 'completed',
      );
      final currentSkippedF = _countTasks(
        source: DocketSourceCatalog.tasksSourceId,
        range: currentRange,
        today: today,
        status: 'skipped',
      );
      final currentOverdueF = _countTasks(
        source: DocketSourceCatalog.tasksSourceId,
        range: currentRange,
        today: today,
        status: 'overdue',
      );

      // Prior period — only completed, for the delta.
      final priorCompletedF = _countTasks(
        source: DocketSourceCatalog.completionsSourceId,
        range: priorRange,
        today: today,
        status: 'completed',
      );

      // Current period event count, the cancelled events left out.
      final eventsF = _count(
        AnalyticsQuerySpec(
          source: DocketSourceCatalog.eventsSourceId,
          measures: const [CountMeasure()],
          filters: [DocketSourceCatalog.eventsTakingPlace],
        ),
        range: currentRange,
        today: today,
      );

      // Streak summary — `NoDateRange` because `StreakMeasure`
      // operates against the full task history. Pinned to live series
      // (`seriesActive`) so an archived or ended task's frozen final run
      // can't masquerade as the best current streak.
      final streakF = _runner.runSingle(
        AnalyticsQuerySpec(
          source: DocketSourceCatalog.tasksSourceId,
          measures: [DocketSourceCatalog.taskStreak()],
          filters: DocketSourceCatalog.liveStreakFilters,
        ),
        dateRangeMode: const NoDateRange(),
        pageRange: currentRange,
        today: today,
      );

      final results = await Future.wait([
        currentCompletedF,
        currentSkippedF,
        currentOverdueF,
        priorCompletedF,
        eventsF,
      ]);
      final streakResult = await streakF;

      final curCompleted = results[0];
      final curSkipped = results[1];
      final curOverdue = results[2];
      final priorCompleted = results[3];
      final eventCount = results[4];
      final curResolved = curCompleted + curSkipped + curOverdue;

      // Best streak: the max `currentStreak` across the streak table's
      // column. The `TableResult` is column-oriented.
      var bestStreak = 0;
      final streakTable = _single(streakResult);
      if (streakTable is TableResult) {
        final current = streakTable.columnByLabel('currentStreak');
        if (current != null) {
          for (final v in current.values) {
            if (v is IntValue && v.value > bestStreak) bestStreak = v.value;
          }
        }
      }

      return Ok(
        OverviewSummary(
          completed: curCompleted,
          completedDelta: curCompleted - priorCompleted,
          skipped: curSkipped,
          overdue: curOverdue,
          events: eventCount,
          completionRate: curResolved == 0 ? 0 : curCompleted / curResolved,
          bestStreak: bestStreak,
        ),
      );
    } on Exception catch (e) {
      return Err(e);
    }
  }

  /// The single result of a run; a failed run throws an [Exception], so that
  /// [load] reports it as an [Err] instead of a count of zero. The overview
  /// issues single (non-paired) queries alone.
  AnalyticsResult _single(Result<BridgeResult, BridgeError> r) => switch (r) {
    Ok(value: SingleResult(:final result)) => result,
    Ok() => throw StateError('Overview query returned a paired result.'),
    Err(:final error) => throw Exception(
      'Overview query failed: ${error.humanMessage}',
    ),
  };

  /// Task days with [status] in [source] whose date falls in [range]: the
  /// shown day on the tasks source, the day marked done on completions.
  Future<int> _countTasks({
    required String source,
    required (DateTime, DateTime) range,
    required DateTime today,
    required String status,
  }) => _count(
    AnalyticsQuerySpec(
      source: source,
      measures: const [CountMeasure()],
      filters: [
        Filter(
          fieldRef: FieldRef(
            sourceId: source,
            fieldId: DocketSourceCatalog.statusField.fieldId,
          ),
          operator: FilterOperator.equals,
          value: EnumValue(status),
        ),
      ],
    ),
    range: range,
    today: today,
  );

  /// The count [query] gives over [range].
  Future<int> _count(
    AnalyticsQuerySpec query, {
    required (DateTime, DateTime) range,
    required DateTime today,
  }) async {
    final result = await _runner.runSingle(
      query,
      dateRangeMode: const UsePageRange(),
      pageRange: range,
      today: today,
    );
    // `CountMeasure` emits an `IntValue` scalar.
    if (_single(result) case ScalarResult(value: IntValue(:final value))) {
      return value;
    }
    throw StateError('Overview count query returned no count.');
  }
}
