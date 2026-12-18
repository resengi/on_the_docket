import 'dart:math' show max, min;

import 'package:flip_calendar/flip_calendar.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/scaled_layout.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence_records.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/services/ui_clock.dart';
import '../../../../shared/utils/task_status_utils.dart';

// ── Layout heights for the cell-fitting algorithm ───────────────────────────
// Text heights are MEASURED (TextPainter) with the same inherited style and
// app-root textScaler the render uses, so the fit computation stays correct
// for any body font, sizeFactor, and UI Scale combination — fonts with tall
// line metrics would overflow hand-tuned estimates. Pure-geometry values
// (event bars) scale with the layout factor because the render sizes them
// from these same fields; paddings are the widgets' unscaled constants.

class _CellMetrics {
  factory _CellMetrics.of(BuildContext context) {
    final key = (
      ScaledLayout.of(context).factor,
      MediaQuery.textScalerOf(context),
      DefaultTextStyle.of(context).style,
    );
    // All cells in a grid share identical inputs; memoize so a full-month
    // rebuild performs one measurement pass instead of 42.
    if (_cached != null && key == _cacheKey) return _cached!;

    final (s, scaler, baseStyle) = key;

    double lineHeight(double fontSize, {FontWeight? fontWeight}) {
      final painter = TextPainter(
        text: TextSpan(
          text: '0',
          style: baseStyle.copyWith(fontSize: fontSize, fontWeight: fontWeight),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final metrics = _CellMetrics._(
      // _buildHeader: Padding(top: spacingHairline) + Row(date text w500, an
      // iconSizeXXS icon).
      headerHeight:
          UIConstants.spacingHairline +
          max(
            lineHeight(UIConstants.fontSizeSmall, fontWeight: FontWeight.w500),
            UIConstants.iconSizeXXS,
          ),
      // _buildTaskSection: Padding(top: spacingHairline).
      taskSectionTopPad: UIConstants.spacingHairline,
      // _buildTaskRow: Padding(bottom: spacingHairline) + Row(status icon,
      // fontSizeMicro text). The status icon scales itself by
      // ScaledLayout.factor (see _TaskStatusIcon), so its iconSizeXXS base must
      // scale here too.
      taskRowHeight:
          max(
            lineHeight(UIConstants.fontSizeMicro),
            UIConstants.iconSizeXXS * s,
          ) +
          UIConstants.spacingHairline,
      // Task-section '… / N' text (fontSizeCellOverflow).
      overflowTextHeight: lineHeight(UIConstants.fontSizeCellOverflow),
      eventBarHeight: UIConstants.cellEventBarHeight * s,
      eventBarSpacing: UIConstants.spacingHairline * s,
      // Event-section '… / N' text (fontSizeCellOverflowCompact).
      eventOverflowHeight: lineHeight(UIConstants.fontSizeCellOverflowCompact),
      // _buildEventBars: Padding(bottom: spacingHairline).
      eventSectionPad: UIConstants.spacingHairline,
    );
    _cacheKey = key;
    _cached = metrics;
    return metrics;
  }

  const _CellMetrics._({
    required this.headerHeight,
    required this.taskSectionTopPad,
    required this.taskRowHeight,
    required this.overflowTextHeight,
    required this.eventBarHeight,
    required this.eventBarSpacing,
    required this.eventOverflowHeight,
    required this.eventSectionPad,
  });

  static _CellMetrics? _cached;
  static (double, TextScaler, TextStyle)? _cacheKey;

  final double headerHeight;
  final double taskSectionTopPad;
  final double taskRowHeight;
  final double overflowTextHeight;
  final double eventBarHeight;
  final double eventBarSpacing;
  final double eventOverflowHeight;
  final double eventSectionPad;

  double eventBarsHeight(int count) {
    if (count <= 0) return 0;
    return count * eventBarHeight + (count - 1) * eventBarSpacing;
  }

  int maxBarsForBudget(double budget) {
    if (budget < eventBarHeight) return 0;
    return ((budget + eventBarSpacing) / (eventBarHeight + eventBarSpacing))
        .floor();
  }
}

class DocketCalendarDayCell extends StatelessWidget {
  const DocketCalendarDayCell({
    required this.data,
    required this.summary,
    required this.clock,
    required this.onTap,
    this.showCompletedOnCalendar = true,
    super.key,
  });

  final CalendarDayData data;
  final DaySummary? summary;

  /// The clock the rows' overdue colour and order are judged by: today's cell
  /// follows the minute, any other cell the day.
  final UIClock clock;
  final VoidCallback onTap;
  final bool showCompletedOnCalendar;

  // ── Helpers ────────────────────────────────────────────────────────────
  //
  // Cancelled occurrences are listed after the live ones of their kind and
  // fitted the same way; "… / N" counts the live ones and shows only when one
  // of them does not fit.

  List<CellTaskInfo> get _filteredTasks {
    final all = summary?.tasks ?? const [];
    if (showCompletedOnCalendar) return all;
    return all.where((t) => t.status != TaskStatus.completed).toList();
  }

  int get _liveTaskCount => _filteredTasks.where((t) => !t.isCancelled).length;

  /// The rows at [now]: overdue first, then pending, completed, skipped,
  /// and the cancelled ones last.
  List<CellTaskInfo> _tasksAt(DateTime now) =>
      [..._filteredTasks]
        ..sort((a, b) => _priority(a, now).compareTo(_priority(b, now)));

  static int _priority(CellTaskInfo t, DateTime now) {
    if (t.isCancelled) return 4;
    if (t.isOverdue(now)) return 0;
    return switch (t.status) {
      TaskStatus.pending => 1,
      TaskStatus.completed => 2,
      TaskStatus.skipped => 3,
    };
  }

  /// The bars in order: the live events, then the cancelled ones.
  List<CellEventInfo> get _events {
    final all = summary?.events ?? const [];
    return [
      ...all.where((e) => !e.isCancelled),
      ...all.where((e) => e.isCancelled),
    ];
  }

  int get _liveEventCount =>
      (summary?.events ?? const []).where((e) => !e.isCancelled).length;

  // ── Layout computation ────────────────────────────────────────────────

  (int, int) _computeLayout(double cellHeight, _CellMetrics m) {
    final taskCount = _filteredTasks.length;
    final liveTasks = _liveTaskCount;
    final eventCount = _events.length;
    final liveEvents = _liveEventCount;

    final remaining = cellHeight - m.headerHeight;
    if (remaining <= 0) return (0, 0);

    if (eventCount == 0) {
      return (_fitTasks(taskCount, liveTasks, remaining, m), 0);
    }

    if (taskCount == 0) {
      return (
        0,
        _fitEvents(eventCount, liveEvents, remaining - m.eventSectionPad, m),
      );
    }

    // ── Step 1: Reserve event floor ─────────────────────────────────
    int startingBars = min(eventCount, 3);
    double eventFloor = _eventFloorHeight(startingBars, liveEvents, m);

    double taskBudget = remaining - eventFloor;
    if (taskBudget < m.taskSectionTopPad + m.taskRowHeight &&
        startingBars > 1) {
      startingBars = 1;
      eventFloor = _eventFloorHeight(startingBars, liveEvents, m);
      taskBudget = remaining - eventFloor;
    }

    // ── Step 2: Fill tasks greedily ─────────────────────────────────
    final visibleTasks = _fitTasks(taskCount, liveTasks, taskBudget, m);

    // ── Step 3: Expand events into leftover space ───────────────────
    final taskHeight = _taskSectionHeight(visibleTasks, liveTasks, m);
    final totalEventBudget = remaining - taskHeight - m.eventSectionPad;
    final visibleEvents = _fitEvents(
      eventCount,
      liveEvents,
      totalEventBudget,
      m,
    );

    return (visibleTasks, max(visibleEvents, startingBars));
  }

  /// The floor kept for [barCount] bars, with the "… / N" line when they
  /// leave a live event out.
  static double _eventFloorHeight(
    int barCount,
    int liveEvents,
    _CellMetrics m,
  ) {
    final needsOverflow = liveEvents > barCount;
    return m.eventSectionPad +
        m.eventBarsHeight(barCount) +
        (needsOverflow ? m.eventOverflowHeight : 0);
  }

  /// How many of [taskCount] rows, the [liveTasks] first, fit [budget];
  /// the "… / N" line is kept only when a live row does not fit.
  static int _fitTasks(
    int taskCount,
    int liveTasks,
    double budget,
    _CellMetrics m,
  ) {
    if (taskCount <= 0 || budget <= 0) return 0;
    final rawBudget = budget - m.taskSectionTopPad;
    if (rawBudget <= 0) return 0;
    int visible = min(taskCount, (rawBudget / m.taskRowHeight).floor());
    if (visible < liveTasks && visible > 0) {
      final withOverflow =
          ((rawBudget - m.overflowTextHeight) / m.taskRowHeight).floor();
      visible = max(0, min(liveTasks, withOverflow));
    }
    if (visible <= 0 && rawBudget >= m.taskRowHeight) visible = 1;
    return visible;
  }

  static double _taskSectionHeight(int visible, int liveTasks, _CellMetrics m) {
    if (visible <= 0) return 0;
    final overflow = liveTasks > visible;
    return m.taskSectionTopPad +
        visible * m.taskRowHeight +
        (overflow ? m.overflowTextHeight : 0);
  }

  /// How many of [eventCount] bars, the [liveEvents] first, fit [budget];
  /// the "… / N" line is kept only when a live bar does not fit.
  static int _fitEvents(
    int eventCount,
    int liveEvents,
    double budget,
    _CellMetrics m,
  ) {
    if (eventCount <= 0 || budget <= 0) return 0;
    int visible = min(eventCount, m.maxBarsForBudget(budget));
    if (visible < liveEvents && visible > 0) {
      visible = max(
        0,
        min(liveEvents, m.maxBarsForBudget(budget - m.eventOverflowHeight)),
      );
    }
    return visible;
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final m = _CellMetrics.of(context);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(UIConstants.spacingXXS),
        child: Opacity(
          opacity: data.isCurrentMonth ? 1.0 : UIConstants.opacityOtherMonth,
          child: data.isToday
              ? ValueListenableBuilder<DateTime>(
                  valueListenable: clock.minute,
                  builder: (_, now, _) => _buildBody(m, now),
                )
              : _buildBody(m, clock.day.value),
        ),
      ),
    );
  }

  Widget _buildBody(_CellMetrics m, DateTime now) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final (visibleTasks, visibleEvents) = _computeLayout(
          constraints.maxHeight,
          m,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(),
            Expanded(
              // OverflowBox hands the task section unbounded height so
              // it lays out at its natural size and ClipRect crops any
              // excess. Under the Expanded's tight constraints a
              // too-tall Column would throw the debug overflow
              // assertion even though ClipRect already hides the
              // spill; a cropped borderline row is the intended
              // behaviour, not an error.
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  maxHeight: double.infinity,
                  child: _buildTaskSection(visibleTasks, now),
                ),
              ),
            ),
            if (visibleEvents > 0) _buildEventBars(visibleEvents, m),
          ],
        );
      },
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.only(
        left: UIConstants.spacingXXS,
        top: UIConstants.spacingHairline,
      ),
      child: Row(
        children: [
          Text(
            '${data.date.day}',
            style: TextStyle(
              fontSize: UIConstants.fontSizeSmall,
              fontWeight: FontWeight.w500,
              color: !data.isEnabled
                  ? AppColors.calendarDayDisabledText
                  : AppColors.calendarDayText,
            ),
          ),
          const Spacer(),
          if (summary?.hasNotes ?? false)
            const Padding(
              padding: EdgeInsets.only(right: UIConstants.spacingXXS),
              child: Icon(
                Icons.sticky_note_2_outlined,
                size: UIConstants.iconSizeXXS,
                color: AppColors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTaskSection(int visibleCount, DateTime now) {
    final tasks = _tasksAt(now);
    if (tasks.isEmpty || visibleCount <= 0) return const SizedBox.shrink();

    final visible = tasks.take(visibleCount).toList();
    final liveCount = _liveTaskCount;

    return Padding(
      padding: const EdgeInsets.only(top: UIConstants.spacingHairline),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final task in visible) _buildTaskRow(task, now),
          if (visibleCount < liveCount)
            Padding(
              padding: const EdgeInsets.only(left: UIConstants.spacingXXS),
              child: Text(
                '… / $liveCount',
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeCellOverflow,
                  color: AppColors.textSecondary,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTaskRow(CellTaskInfo task, DateTime now) {
    final overdue = task.isOverdue(now);
    return Padding(
      padding: const EdgeInsets.only(bottom: UIConstants.spacingHairline),
      child: Row(
        children: [
          _TaskStatusIcon(
            status: task.status,
            isCancelled: task.isCancelled,
            isOverdue: overdue,
            hasNote: task.hasNote,
            size: UIConstants.iconSizeXXS,
          ),
          const SizedBox(width: UIConstants.spacingXXS),
          Expanded(
            child: Text(
              task.name,
              style: AppTypography.title(
                fontSize: UIConstants.fontSizeMicro,
                struck: task.status == TaskStatus.completed || task.isCancelled,
                color: task.isArchived
                    ? AppColors.textSecondary
                    : (overdue ? AppColors.overdue : AppColors.textPrimary),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEventBars(int visibleCount, _CellMetrics m) {
    final events = _events;
    final liveCount = _liveEventCount;

    return Padding(
      padding: const EdgeInsets.only(
        bottom: UIConstants.spacingHairline,
        left: UIConstants.spacingHairline,
        right: UIConstants.spacingHairline,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < visibleCount; i++)
            Padding(
              padding: EdgeInsets.only(top: i > 0 ? m.eventBarSpacing : 0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(UIConstants.radiusTiny),
                child: SizedBox(
                  height: m.eventBarHeight,
                  child: Row(
                    children: [
                      Expanded(child: Container(color: _barColor(events[i]))),
                    ],
                  ),
                ),
              ),
            ),
          if (visibleCount < liveCount)
            Text(
              '… / $liveCount',
              style: const TextStyle(
                fontSize: UIConstants.fontSizeCellOverflowCompact,
                color: AppColors.textSecondary,
                fontStyle: FontStyle.italic,
              ),
            ),
        ],
      ),
    );
  }

  /// A bar's colour: its event's.
  static Color _barColor(CellEventInfo event) => AppColors.eventColor(
    event.labelColor == null ? null : Color(event.labelColor!),
    isCancelled: event.isCancelled,
  );
}

/// A task row's mark: its status, or a grey ✕ when it is cancelled.
class _TaskStatusIcon extends StatelessWidget {
  const _TaskStatusIcon({
    required this.status,
    required this.isCancelled,
    this.isOverdue = false,
    this.hasNote = false,
    this.size = UIConstants.iconSizeS,
  });

  final TaskStatus status;
  final bool isCancelled;
  final bool isOverdue;
  final bool hasNote;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scaledSize = size * ScaledLayout.of(context).factor;
    final color = isCancelled
        ? AppColors.cancelled
        : TaskStatusColor.of(status, isOverdue: isOverdue);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildIcon(color, scaledSize),
        if (hasNote)
          Text(
            '*',
            style: TextStyle(
              fontSize: scaledSize * 0.75,
              fontWeight: FontWeight.bold,
              color: color,
              height: UIConstants.lineHeightSingle,
            ),
          ),
      ],
    );
  }

  Widget _buildIcon(Color color, double s) {
    if (isCancelled) {
      return Icon(Icons.close, size: s, color: color);
    }
    switch (status) {
      case TaskStatus.completed:
        return Icon(Icons.check, size: s, color: color);
      case TaskStatus.skipped:
        return Icon(Icons.remove, size: s, color: color);
      case TaskStatus.pending:
        return Icon(Icons.check_box_outline_blank, size: s, color: color);
    }
  }
}
