import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/widgets/swipe_reveal_actions.dart';
import '../../../home/widgets/overdue/overdue_task_row.dart';

/// Pinned overdue section at the top of the agenda view.
///
/// Displays overdue tasks grouped by day. Each day group has a header
/// with the date and a single "view day" navigation action.
class AgendaOverdueSection extends StatefulWidget {
  const AgendaOverdueSection({
    required this.tasks,
    required this.repository,
    required this.onViewDay,
    super.key,
  });

  final List<TaskOccurrence> tasks;
  final DocketRepository repository;
  final ValueChanged<DateTime> onViewDay;

  @override
  State<AgendaOverdueSection> createState() => _AgendaOverdueSectionState();
}

class _AgendaOverdueSectionState extends State<AgendaOverdueSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: UIConstants.spacingS),
      padding: const EdgeInsets.symmetric(
        horizontal: UIConstants.spacingM,
        vertical: UIConstants.spacingS,
      ),
      decoration: BoxDecoration(
        color: AppColors.overdue.withValues(alpha: UIConstants.opacityFaint),
        border: Border(
          bottom: BorderSide(
            color: AppColors.overdue.withValues(alpha: UIConstants.opacityTint),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () => setState(() => _expanded = !_expanded),
            behavior: HitTestBehavior.opaque,
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: AppColors.overdue,
                  size: UIConstants.iconSizeM,
                ),
                const SizedBox(width: UIConstants.iconTextGap),
                Expanded(
                  child: Text(
                    'Overdue (${widget.tasks.length})',
                    style: const TextStyle(
                      fontSize: UIConstants.fontSizeCompact,
                      fontWeight: FontWeight.w700,
                      color: AppColors.overdue,
                    ),
                  ),
                ),
                Icon(
                  _expanded
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  color: AppColors.overdue,
                  size: UIConstants.iconSizeL,
                ),
              ],
            ),
          ),

          if (_expanded) ...[
            const SizedBox(height: UIConstants.headingGap),
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxHeight: UIConstants.overdueSectionMaxHeight,
              ),
              child: SwipeAutoCloseScope(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final group in groupOverdueTasks(widget.tasks))
                      OverdueDayGroup(
                        group: group,
                        repository: widget.repository,
                        onViewDay: widget.onViewDay,
                        onComplete: (t) =>
                            widget.repository.completeTask(t.identity),
                        onSkip: (t) => widget.repository.skipTask(t.identity),
                        compact: true,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
