import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/scaled_layout.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/utils/editor_text.dart';
import '../../../../shared/utils/keyboard_utils.dart';
import '../../../../shared/utils/task_status_utils.dart';
import '../../../../shared/widgets/due_time_badge.dart';
import '../../../../shared/widgets/label_chip.dart';
import '../../../../shared/widgets/occurrence_checklist.dart';
import '../../../../shared/widgets/swipe_reveal_actions.dart';
import '../../../occurrence/occurrence_navigation.dart';
import '../../../occurrence/task_row_state.dart';

/// A single task row in the agenda view. Tappable status square for
/// complete/undo; skip and cancel are surfaced via right-to-left swipe
/// gesture (see [SwipeRevealActions]); supports checklist display and
/// inline note editing for actioned tasks.
class AgendaTaskRow extends StatefulWidget {
  const AgendaTaskRow({
    required this.occurrence,
    required this.repository,
    super.key,
  });

  final TaskOccurrence occurrence;
  final DocketRepository repository;

  @override
  State<AgendaTaskRow> createState() => _AgendaTaskRowState();
}

class _AgendaTaskRowState extends TaskRowState<AgendaTaskRow> {
  @override
  TaskOccurrence get occurrence => widget.occurrence;

  @override
  DocketRepository get repository => widget.repository;

  /// Left inset for sub-rows, from the row's leading edge: the main
  /// row's horizontal padding, the rendered status square (see
  /// [ScaledLayout.statusSquareExtent]), and the square-to-title gap —
  /// so sub-row content aligns with the start of the title text at
  /// every UI scale.
  double get _subRowLeft =>
      UIConstants.spacingM +
      ScaledLayout.of(
        context,
      ).statusSquareExtent(UIConstants.taskStatusSquareSize) +
      UIConstants.spacingS;

  @override
  Widget build(BuildContext context) {
    final tws = widget.occurrence;
    final labelId = tws.labelId;
    final label = labelId != null ? widget.repository.getLabel(labelId) : null;
    final isActioned = handler.isActioned;
    final dueTime = tws.placement.isAllDay
        ? null
        : EditorText.describeTiming(tws.placement.timing);

    return Opacity(
      // An archived task's day, a completed one, is shown greyed.
      opacity: tws.definition.isArchived
          ? UIConstants.opacityInactiveSection
          : 1,
      child: SwipeRevealActions(
        enabled: handler.isCancellable,
        trailing: swipeButtons(
          ScaledLayout.of(context).taskRowLineHeight(UIConstants.spacingXS),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Main row ────────────────────────────────────────────────────
            // Its colours follow the minute: the title, the square and the
            // badge turn overdue when a timed task falls due.
            ValueListenableBuilder<DateTime>(
              valueListenable: clock.minute,
              builder: (_, now, _) => Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: UIConstants.spacingM,
                  vertical: UIConstants.spacingXS,
                ),
                child: Row(
                  children: [
                    statusSquare(now),
                    const SizedBox(width: UIConstants.spacingS),
                    if (dueTime != null) ...[
                      DueTimeBadge(
                        time: dueTime,
                        style: TaskMarkStyle.of(tws, now),
                      ),
                      const SizedBox(width: UIConstants.spacingS),
                    ],
                    // Title: tapping opens task detail.
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => OccurrenceNavigation.openTask(
                          context,
                          occurrence: widget.occurrence,
                          repository: widget.repository,
                        ),
                        child: Text(
                          tws.title,
                          style: AppTypography.title(
                            fontSize: UIConstants.fontSizeBody,
                            struck: handler.isCompleted || tws.isCancelled,
                            color: isActioned
                                ? AppColors.textSecondary
                                : (handler.isOverdue(now)
                                      ? AppColors.overdue
                                      : AppColors.textPrimary),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (label != null)
                      Padding(
                        padding: const EdgeInsets.only(
                          left: UIConstants.iconTextGap,
                        ),
                        child: LabelDot(color: label.color),
                      ),
                  ],
                ),
              ),
            ),

            // ── Post-action note affordances ────────────────────────────────
            if (isActioned && !editingNote) ...[
              if (handler.hasDisplayableNote) ...[
                // Note display.
                Padding(
                  padding: EdgeInsets.only(
                    left: _subRowLeft,
                    right: UIConstants.spacingM,
                    top: UIConstants.spacingXXS,
                  ),
                  child: Text(
                    handler.note!,
                    style: TextStyle(
                      fontSize: UIConstants.fontSizeSmall,
                      color: AppColors.textSecondary.withValues(
                        alpha: UIConstants.opacityMuted,
                      ),
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
                // "Edit note" — right-aligned.
                Padding(
                  padding: EdgeInsets.only(
                    left: _subRowLeft,
                    right: UIConstants.spacingM,
                    top: UIConstants.spacingXXS,
                  ),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: GestureDetector(
                      onTap: () => setState(() => editingNote = true),
                      child: Text(
                        AppStrings.editNote,
                        style: TextStyle(
                          fontSize: UIConstants.fontSizeSmall,
                          fontWeight: FontWeight.w500,
                          color: AppColors.accentPrimary.withValues(
                            alpha: UIConstants.opacityStrong,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ] else
                // "Add note" — left-aligned.
                Padding(
                  padding: EdgeInsets.only(
                    left: _subRowLeft,
                    right: UIConstants.spacingM,
                    top: UIConstants.spacingXXS,
                  ),
                  child: GestureDetector(
                    onTap: () => setState(() => editingNote = true),
                    child: Text(
                      AppStrings.addNote,
                      style: TextStyle(
                        fontSize: UIConstants.fontSizeSmall,
                        fontWeight: FontWeight.w500,
                        color: AppColors.accentPrimary.withValues(
                          alpha: UIConstants.opacityStrong,
                        ),
                      ),
                    ),
                  ),
                ),
            ],

            // ── Note editor ──────────────────────────────────────────────────
            if (isActioned && editingNote)
              Padding(
                padding: EdgeInsets.only(
                  left: _subRowLeft,
                  right: UIConstants.spacingM,
                  top: UIConstants.partGap,
                  bottom: UIConstants.spacingXS,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: noteController,
                      onTapOutside: KeyboardUtils.dismissOnTapOutside,
                      maxLines: 2,
                      autofocus: true,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: AppStrings.addNoteHint,
                        hintStyle: const TextStyle(
                          fontSize: UIConstants.fontSizeSmall,
                          color: AppColors.textSecondary,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(
                            UIConstants.radiusTile,
                          ),
                          borderSide: const BorderSide(
                            color: AppColors.borderSubtle,
                          ),
                        ),
                        contentPadding: const EdgeInsets.all(
                          UIConstants.spacingS,
                        ),
                        isDense: true,
                      ),
                      style: const TextStyle(
                        fontSize: UIConstants.fontSizeSmall,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: UIConstants.partGap),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: closeNote,
                          child: const Text(
                            AppStrings.cancel,
                            style: TextStyle(
                              fontSize: UIConstants.fontSizeSmall,
                            ),
                          ),
                        ),
                        const SizedBox(width: UIConstants.spacingS),
                        FilledButton(
                          onPressed: saveNote,
                          style: FilledButton.styleFrom(
                            padding: ScaledLayout.of(
                              context,
                            ).compactButtonPadding,
                            minimumSize: ScaledLayout.of(
                              context,
                            ).compactButtonMinSize,
                          ),
                          child: const Text(
                            AppStrings.save,
                            style: TextStyle(
                              fontSize: UIConstants.fontSizeSmall,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

            // ── Interactive checklist ────────────────────────────────────────
            if (handler.hasResolvedChecklistItems)
              Padding(
                padding: EdgeInsets.only(
                  left: _subRowLeft,
                  right: UIConstants.spacingM,
                  top: UIConstants.spacingXXS,
                  bottom: UIConstants.spacingXS,
                ),
                child: OccurrenceChecklist(
                  items: handler.resolvedChecklist,
                  onComplete: handler.onItemComplete,
                  onSkip: handler.onItemSkip,
                  onReset: handler.onItemReset,
                  onDelete: handler.onItemDelete,
                  locked: handler.isLocked,
                  compact: true,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
