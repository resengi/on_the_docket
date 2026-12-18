import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/constants/app_typography.dart';
import '../../../core/constants/ui_constants.dart';
import '../../../data/models/occurrence.dart';
import '../../../data/models/task_definition.dart';
import '../../../data/repositories/docket_repository.dart';
import '../../../domain/occurrence/in_force.dart';
import '../../../shared/services/task_action_handler.dart';
import '../../../shared/utils/date_utils.dart';
import '../../../shared/utils/editor_messages.dart';
import '../../../shared/utils/task_status_utils.dart';
import '../../../shared/widgets/card_badge.dart';
import '../../../shared/widgets/label_chip.dart';
import '../../../shared/widgets/small_action_button.dart';

/// Card for displaying a task definition in the List view.
///
/// Given a one-off's own [occurrence], the card shows a status badge once it
/// is done or skipped, and inline complete/skip buttons while it is pending,
/// not cancelled and without a checklist.
class TaskCard extends StatefulWidget {
  const TaskCard({
    required this.task,
    required this.repository,
    required this.onTap,
    required this.onDelete,
    required this.today,
    this.occurrence,
    this.convertedTo,
    super.key,
  });

  final TaskDefinition task;
  final DocketRepository repository;

  /// The date of the one-off this archived series was converted into, when one
  /// references it.
  final DateTime? convertedTo;

  /// The day the card shows the task as of (the controller's clock).
  final DateTime today;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  /// The one-off's occurrence the list loaded; null for a series or an
  /// archived card.
  final TaskOccurrence? occurrence;

  @override
  State<TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends State<TaskCard> {
  TaskActionHandler? _handler;

  @override
  void initState() {
    super.initState();
    _initHandler();
  }

  @override
  void didUpdateWidget(TaskCard old) {
    super.didUpdateWidget(old);
    if (old.occurrence != widget.occurrence) {
      _initHandler();
    }
  }

  void _initHandler() {
    final o = widget.occurrence;
    if (o != null) {
      _handler = TaskActionHandler(
        occurrence: o,
        repository: widget.repository,
        onChanged: () {
          if (mounted) setState(() {});
        },
        onRefused: () => EditorMessages.refuseLocked(context, o),
      );
    } else {
      _handler = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // The card shows the task as it stands today.
    final today = widget.today;
    final now = InForce.on(widget.task, today);
    final label = now.labelId != null
        ? widget.repository.getLabel(now.labelId!)
        : null;
    final hasChecklist = now.checklist.isNotEmpty;
    final tws = widget.occurrence;
    final handler = _handler;
    final isCancelled = tws != null && tws.isCancelled;
    final isActioned = handler != null && handler.isActioned;
    final isPending = handler != null && handler.isPending && !isCancelled;

    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: widget.onDelete,
      child: HandDrawnContainer(
        seed: widget.task.id.hashCode,
        backgroundColor: AppColors.cardBackground,
        strokeColor: AppColors.textPrimary.withValues(
          alpha: UIConstants.opacitySoft,
        ),
        padding: const EdgeInsets.all(UIConstants.spacingML),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Title row with status badges.
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          now.title,
                          style: AppTypography.title(
                            fontSize: UIConstants.fontSizeBodyLarge,
                            fontWeight: FontWeight.w600,
                            struck:
                                widget.task.isArchived ||
                                (handler != null && handler.isCompleted) ||
                                isCancelled,
                            color: isActioned
                                ? AppColors.textSecondary
                                : AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.task.recurring?.isPausedOn(today) ?? false)
                        const CardBadge(
                          text: AppStrings.paused,
                          color: AppColors.skipped,
                        ),
                      if (widget.convertedTo case final date?)
                        CardBadge(
                          text:
                              '${AppStrings.convertedToOneOffPrefix} (${AppDateUtils.formatShortDate(date)})',
                          color: AppColors.textSecondary,
                        )
                      else if (widget.task.isArchived)
                        const CardBadge(
                          text: AppStrings.archived,
                          color: AppColors.textSecondary,
                        ),
                      // Status badge for actioned tasks.
                      if (isActioned)
                        CardBadge(
                          text: handler.isCompleted
                              ? AppStrings.done
                              : AppStrings.skipped,
                          color: TaskStatusColor.of(handler.status),
                        ),
                    ],
                  ),

                  if (now.description case final description?
                      when description.isNotEmpty) ...[
                    const SizedBox(height: UIConstants.spacingXS),
                    Text(
                      description,
                      style: const TextStyle(
                        fontSize: UIConstants.fontSizeCompact,
                        color: AppColors.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],

                  const SizedBox(height: UIConstants.spacingS),

                  // Bottom row: label + info + actions.
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: UIConstants.spacingS,
                          runSpacing: UIConstants.spacingXS,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (label != null)
                              LabelChip(name: label.name, color: label.color),
                            if (now.recurrence case final recurrence?)
                              _InfoText(recurrence.displayText),
                            if (widget.task.oneOff case final o?)
                              _InfoText(
                                'Due ${AppDateUtils.formatShortDate(o.date)}',
                              ),
                            if (hasChecklist)
                              _InfoText(
                                AppStrings.plural(now.checklist.length, 'item'),
                              ),
                          ],
                        ),
                      ),
                      // A checklist task has no inline buttons: it is
                      // completed where its items are ticked.
                      if (isPending && _handler != null && !hasChecklist) ...[
                        SmallActionButton(
                          icon: Icons.check,
                          color: AppColors.completed,
                          onTap: () => _handler!.complete(),
                        ),
                        const SizedBox(width: UIConstants.spacingXS),
                        SmallActionButton(
                          icon: Icons.remove,
                          color: AppColors.skipped,
                          onTap: () => _handler!.skip(),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoText extends StatelessWidget {
  const _InfoText(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: UIConstants.fontSizeSmall,
        color: AppColors.textSecondary,
      ),
    );
  }
}
