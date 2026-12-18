import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/scaled_layout.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence.dart';
import '../../../../data/models/occurrence_records.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/services/task_action_handler.dart';
import '../../../../shared/services/undo_service.dart';
import '../../../../shared/utils/date_utils.dart';
import '../../../../shared/utils/editor_messages.dart';
import '../../../../shared/utils/task_status_utils.dart';
import '../../../../shared/widgets/label_chip.dart';
import '../../../../shared/widgets/occurrence_checklist.dart';
import '../../../../shared/widgets/skip_trash_buttons.dart';
import '../../../../shared/widgets/small_action_button.dart';
import '../../../../shared/widgets/swipe_reveal_actions.dart';
import '../../../occurrence/occurrence_navigation.dart';

/// Shared overdue task row used in both the overdue popup and the
/// agenda overdue section. Renders a tappable status square, task title,
/// label, skip and cancel actions, and subtask checklist.
class OverdueTaskRow extends StatefulWidget {
  const OverdueTaskRow({
    required this.info,
    required this.repository,
    required this.onComplete,
    required this.onSkip,
    required this.onCancel,
    super.key,
  });

  final TaskOccurrence info;
  final DocketRepository repository;
  final VoidCallback onComplete;
  final VoidCallback onSkip;
  final VoidCallback onCancel;

  @override
  State<OverdueTaskRow> createState() => _OverdueTaskRowState();
}

class _OverdueTaskRowState extends State<OverdueTaskRow> {
  late TaskActionHandler _handler;

  /// Vertical padding around the main row.
  static const _rowVerticalPadding = 3.0;

  /// Left inset for sub-rows, from the row's leading edge: the rendered
  /// status square (see [ScaledLayout.statusSquareExtent]) plus the
  /// square-to-title gap — so sub-row content aligns with the start of
  /// the title text at every UI scale.
  double get _subRowLeft =>
      ScaledLayout.of(
        context,
      ).statusSquareExtent(UIConstants.taskStatusSquareSize) +
      UIConstants.spacingS;

  @override
  void initState() {
    super.initState();
    _handler = _createHandler();
  }

  @override
  void didUpdateWidget(OverdueTaskRow old) {
    super.didUpdateWidget(old);
    if (old.info != widget.info) {
      _handler = _createHandler();
    }
  }

  TaskActionHandler _createHandler() => TaskActionHandler(
    occurrence: widget.info,
    repository: widget.repository,
    onChanged: () {
      if (mounted) setState(() {});
    },
    onRefused: () => EditorMessages.refuseLocked(context, widget.info),
  );

  void _openTask() {
    OccurrenceNavigation.openTask(
      context,
      occurrence: widget.info,
      repository: widget.repository,
    );
  }

  @override
  Widget build(BuildContext context) {
    final labelId = widget.info.labelId;
    final label = labelId != null ? widget.repository.getLabel(labelId) : null;
    final hasChecklist = _handler.hasResolvedChecklistItems;

    return SwipeRevealActions(
      trailing: SizedBox(
        height: ScaledLayout.of(context).taskRowLineHeight(_rowVerticalPadding),
        child: Center(
          child: SkipTrashButtons(
            onSkip: widget.onSkip,
            onTrash: widget.onCancel,
            size: UIConstants.iconSizeL,
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: _rowVerticalPadding),
            child: Row(
              children: [
                // Tappable status square: completes the overdue task.
                HandDrawnStatusSquare(
                  color: TaskStatusColor.of(
                    TaskStatus.pending,
                    isOverdue: true,
                  ),
                  isFilled: false,
                  indicator: StatusIndicator.none,
                  size: UIConstants.taskStatusSquareSize,
                  scaleFactor: ScaledLayout.of(context).factor,
                  seed: widget.info.identity.key.hashCode,
                  onTap: widget.onComplete,
                ),
                const SizedBox(width: UIConstants.spacingS),
                if (label != null) ...[
                  Container(
                    width: UIConstants.edgeBarWidth,
                    height: UIConstants.edgeBarHeight,
                    decoration: BoxDecoration(
                      color: label.color,
                      borderRadius: BorderRadius.circular(
                        UIConstants.radiusEdgeBar,
                      ),
                    ),
                  ),
                  const SizedBox(width: UIConstants.iconTextGap),
                ],
                // Title: tapping opens task detail.
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _openTask,
                    child: Text(
                      widget.info.title,
                      style: const TextStyle(
                        fontSize: UIConstants.fontSizeCompact,
                        color: AppColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (hasChecklist)
            Padding(
              padding: EdgeInsets.only(left: _subRowLeft),
              child: OccurrenceChecklist(
                items: _handler.resolvedChecklist,
                onComplete: _handler.onItemComplete,
                onSkip: _handler.onItemSkip,
                onReset: _handler.onItemReset,
                onDelete: _handler.onItemDelete,
                locked: _handler.isLocked,
                compact: true,
              ),
            ),
        ],
      ),
    );
  }
}

/// One day of overdue tasks: the day with its count and a link to it, then
/// its rows. [compact] is the Agenda's pinned section's size; otherwise the
/// overdue popup's.
class OverdueDayGroup extends StatelessWidget {
  const OverdueDayGroup({
    required this.group,
    required this.repository,
    required this.onViewDay,
    required this.onComplete,
    required this.onSkip,
    this.compact = false,
    super.key,
  });

  final OverdueTaskGroup group;
  final DocketRepository repository;
  final ValueChanged<DateTime> onViewDay;
  final ValueChanged<TaskOccurrence> onComplete;
  final ValueChanged<TaskOccurrence> onSkip;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final day = compact
        ? AppDateUtils.formatShortDate(group.date)
        : AppDateUtils.formatFullDate(group.date);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.only(
            top: compact ? UIConstants.spacingXS : UIConstants.spacingS,
            bottom: UIConstants.spacingXXS,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$day (${group.count})',
                  style: TextStyle(
                    fontSize: compact
                        ? UIConstants.fontSizeXS
                        : UIConstants.fontSizeSmall,
                    fontWeight: FontWeight.w700,
                    color: AppColors.overdue,
                  ),
                ),
              ),
              SmallActionButton(
                icon: Icons.calendar_today,
                color: AppColors.overdue,
                size: compact ? UIConstants.iconSizeM : UIConstants.iconSizeL,
                filled: true,
                onTap: () => onViewDay(group.date),
              ),
            ],
          ),
        ),
        for (final info in group.tasks)
          OverdueTaskRow(
            info: info,
            repository: repository,
            onComplete: () => onComplete(info),
            onSkip: () => onSkip(info),
            onCancel: () => OccurrenceNavigation.cancelOccurrence(
              context,
              occurrence: info,
              repository: repository,
              undoService: context.read<UndoService>(),
            ),
          ),
      ],
    );
  }
}
