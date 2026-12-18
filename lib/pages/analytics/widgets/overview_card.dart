import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:hand_drawn_analytics/hand_drawn_analytics.dart'
    show WidgetQueryRunner;
import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/constants/ui_constants.dart';
import '../../../shared/widgets/load_failure.dart';
import '../analytics_controller.dart';
import '../services/overview_analytics_service.dart';

/// Fixed "Last 7 Days" overview card shown at top of analytics page.
///
/// This widget does not own query composition —
/// that lives in [OverviewAnalyticsService]. The card's responsibilities
/// are:
///
///   1. Subscribing to [AnalyticsController] so the overview refreshes
///      off the *same* signal the dashboard widget cards use —
///      listening only to tab activation would silently go stale when
///      the user changes state while the tab is already active.
///   2. Discarding a stale load's result via a monotonic epoch counter.
///   3. Rendering an [OverviewSummary] into the "Last 7 Days" strip.
class OverviewCard extends StatefulWidget {
  const OverviewCard({
    required this.runner,
    required this.controller,
    super.key,
  });

  final WidgetQueryRunner runner;
  final AnalyticsController controller;

  @override
  State<OverviewCard> createState() => _OverviewCardState();
}

class _OverviewCardState extends State<OverviewCard> {
  late final OverviewAnalyticsService _service;
  // Holds the latest load outcome — either `Ok(summary)` (render
  // metrics) or `Err(error)` (render the failed read, `LoadFailure`).
  // Null while a load is in flight (the spinner).
  Result<OverviewSummary, Object>? _result;

  /// Monotonic id so a stale fetch can't overwrite a fresh one if the
  /// controller fires twice in quick succession.
  int _loadEpoch = 0;

  @override
  void initState() {
    super.initState();
    _service = OverviewAnalyticsService(widget.runner);
    widget.controller.lastChange.addListener(_onAnalyticsChange);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant OverviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Handle the (rare) case of being rebuilt with a different
    // controller instance — re-point the subscription so we don't
    // leak a listener on the old controller or miss notifies on the
    // new one.
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.lastChange.removeListener(_onAnalyticsChange);
      widget.controller.lastChange.addListener(_onAnalyticsChange);
      _loadData();
    }
  }

  @override
  void dispose() {
    widget.controller.lastChange.removeListener(_onAnalyticsChange);
    super.dispose();
  }

  /// Selective-reload dispatch. The overview owns its own fixed date
  /// range (per `OverviewAnalyticsService`) and is independent of the
  /// dashboard widget set, so it ignores everything except actual data
  /// mutations — reloading on every controller notify (date-range
  /// tweak, widget add, reorder, restore) would be pure waste.
  void _onAnalyticsChange() {
    final change = widget.controller.lastChange.value;
    if (change == null) return;
    if (change.kind == AnalyticsChangeKind.sourceData) _loadData();
  }

  Future<void> _loadData() async {
    final epoch = ++_loadEpoch;
    // Show the spinner while the reload is in flight. Without this
    // guard, a reload triggered by a `sourceData` event (e.g. a bulk
    // import while the user was on another tab) would keep showing the
    // previous summary until the fresh one arrived — stale render
    // followed by an atomic swap, which looks like a flash. On the
    // initial load `_result` starts null (see field declaration),
    // so the `if` skips a redundant setState during initState.
    if (_result != null) {
      setState(() {
        _result = null;
      });
    }
    final result = await _service.load();
    if (epoch != _loadEpoch || !mounted) return;
    setState(() {
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    return HandDrawnContainer(
      child: Padding(
        padding: const EdgeInsets.all(UIConstants.spacingML),
        child: _buildResult(_result),
      ),
    );
  }

  /// Renders the three cases:
  ///   - `null` — a load in flight: the spinner.
  ///   - `Err` — the failed read, with its Try again.
  ///   - `Ok` — the metrics row. Zero counters render honestly as
  ///     zero — that's "query ran, no rows," not "query failed."
  Widget _buildResult(Result<OverviewSummary, Object>? result) {
    switch (result) {
      case null:
        return const SizedBox(
          height: UIConstants.overviewCardHeight,
          child: Center(
            child: SizedBox(
              width: UIConstants.progressIndicatorSize,
              height: UIConstants.progressIndicatorSize,
              child: CircularProgressIndicator(
                strokeWidth: UIConstants.progressStrokeWidth,
              ),
            ),
          ),
        );
      case Err():
        return LoadFailure(what: 'the overview', onRetry: _loadData);
      case Ok(value: final s):
        return _buildSummary(s);
    }
  }

  Widget _buildSummary(OverviewSummary s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Last 7 Days',
          style: TextStyle(
            fontSize: UIConstants.fontSizeCompact,
            fontWeight: FontWeight.w600,
            color: AppColors.analyticsTextMuted,
          ),
        ),
        const SizedBox(height: UIConstants.spacingM),
        // Primary tier: the three KPIs a user looks at first — how
        // well they're doing (completion rate), how long they've kept
        // the habit (best streak), and absolute throughput with a WoW
        // delta (completed). Each takes a third of the row; `Expanded`
        // keeps them aligned even on narrow screens.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _metric(
                'Completion',
                '${(s.completionRate * 100).round()}%',
                color: AppColors.completed,
                primary: true,
              ),
            ),
            Expanded(
              child: _metric(
                'Best streak',
                '${s.bestStreak}',
                color: AppColors.streakHighlight,
                primary: true,
              ),
            ),
            Expanded(
              child: _metric(
                AppStrings.completed,
                '${s.completed}',
                delta: s.completedDelta,
                color: AppColors.completed,
                primary: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: UIConstants.spacingM),
        // Secondary tier: supporting counts. Compact `Wrap` so they
        // stay on one row on wide screens and fall to a second line
        // gracefully on narrow ones — no fixed-width tiles that clip.
        Wrap(
          spacing: UIConstants.spacingXL,
          runSpacing: UIConstants.spacingS,
          children: [
            _metric(
              AppStrings.skipped,
              '${s.skipped}',
              color: AppColors.skipped,
            ),
            _metric('Overdue', '${s.overdue}', color: AppColors.overdue),
            _metric(
              AppStrings.events,
              '${s.events}',
              color: AppColors.seriesPrimary,
            ),
          ],
        ),
      ],
    );
  }

  /// Renders a single value+label pair. `primary` controls the size
  /// tier; the two tiers share layout so the scorecard reads as a
  /// cohesive grid rather than two disconnected rows.
  Widget _metric(
    String label,
    String value, {
    int? delta,
    Color color = AppColors.analyticsTextDefault,
    bool primary = false,
  }) {
    final valueSize = primary
        ? UIConstants.fontSizeOverviewValue
        : UIConstants.fontSizeMedium;
    final labelSize = primary
        ? UIConstants.fontSizeSmall
        : UIConstants.fontSizeXS;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: valueSize,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
            if (delta != null && delta != 0) ...[
              const SizedBox(width: UIConstants.spacingXS),
              Text(
                '(${delta > 0 ? '+' : ''}$delta WoW)',
                style: TextStyle(
                  fontSize: UIConstants.fontSizeXS,
                  color: delta > 0 ? AppColors.completed : AppColors.overdue,
                ),
              ),
            ],
          ],
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: labelSize,
            color: AppColors.analyticsTextFaint,
          ),
        ),
      ],
    );
  }
}
