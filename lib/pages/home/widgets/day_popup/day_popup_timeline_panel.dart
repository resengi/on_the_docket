import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/scaled_layout.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/services/ui_clock.dart';
import '../../../../shared/utils/date_utils.dart';
import 'timeline.dart';

/// Bordered notebook insert showing the day's events: the all-day ones as rows
/// above the timeline's box, then the timeline, always.
class DayPopupTimelinePanel extends StatelessWidget {
  const DayPopupTimelinePanel({
    required this.events,
    required this.tasks,
    required this.repository,
    required this.date,
    required this.clock,
    super.key,
  });

  final List<EventOccurrence> events;

  /// The day's tasks; the timed ones are the timeline's tabs.
  final List<TaskOccurrence> tasks;
  final DocketRepository repository;
  final DateTime date;
  final UIClock clock;

  int get _liveCount => events.where((e) => e.isLive).length;
  List<EventOccurrence> get _allDay =>
      events.where((e) => e.placement.isAllDay).toList();
  List<EventOccurrence> get _timed =>
      events.where((e) => !e.placement.isAllDay).toList();

  @override
  Widget build(BuildContext context) {
    final scaled = ScaledLayout.of(context);

    return HandDrawnContainer(
      strokeColor: AppColors.borderSubtle,
      backgroundColor: Colors.transparent,
      strokeWidth: UIConstants.strokeThin,
      irregularity: UIConstants.cardIrregularity,
      padding: const EdgeInsets.all(UIConstants.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Header ────────────────────────────────────────────────────
          // "Today's" follows the day: the popup may stay open past midnight. A
          // cancelled event is listed but not counted.
          ValueListenableBuilder<DateTime>(
            valueListenable: clock.day,
            builder: (_, today, _) => Text(
              AppDateUtils.isSameDay(date, today)
                  ? 'Today\'s Events ($_liveCount)'
                  : 'Events ($_liveCount)',
              style: AppTypography.of(context).sectionHeader,
            ),
          ),
          const SizedBox(height: UIConstants.spacingS),

          // ── The all-day events, above the box so the grid keeps its height.
          if (_allDay.isNotEmpty)
            AllDayRows(events: _allDay, date: date, repository: repository),

          // ── The timeline, always: the day's grid with its timed events,
          // its timed tasks and, on today, the current clock.
          SizedBox(
            height: scaled.timelineMaxHeight,
            child: Timeline(
              events: _timed,
              tasks: tasks,
              repository: repository,
              date: date,
              minute: clock.minute,
              hourSlotHeight: scaled.hourSlotHeight,
            ),
          ),
        ],
      ),
    );
  }
}
