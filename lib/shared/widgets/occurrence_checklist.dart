import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/scaled_layout.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/occurrence_checklist_state.dart';
import '../../data/models/occurrence_records.dart';
import '../utils/dialog_utils.dart';
import '../utils/task_status_utils.dart';
import 'inline_option_button.dart';
import 'skip_trash_buttons.dart';
import 'swipe_reveal_actions.dart';

/// Interactive checklist widget for occurrence-level state management.
///
/// Renders resolved checklist items with explicit skip, delete, and
/// status-toggle actions via a tappable hand-drawn status square.
/// Supports both template-backed and occurrence-only items via
/// [ResolvedChecklistItem.isOccurrenceOnly].
///
/// ## Notebook mode
///
/// When [notebookMode] is true the widget renders inside a ruled
/// notebook (the Day Popup): each row is a [NotebookEntry] that reads
/// the enclosing [HandDrawnNotebook]'s published ruling and paints its
/// own rule, so checklist rows sit on the same lines as every other
/// entry. Item text is a [NotebookSpan] and flows across additional
/// ruled rows when long; trailing affordances (edit, Undo) are inline
/// widget children laid out after the text. [notebookIndent] sets the
/// marker column: each row's first line starts there and wrapped rows
/// hang under the item text, while the rules span the full width
/// beneath.
class OccurrenceChecklist extends StatelessWidget {
  const OccurrenceChecklist({
    required this.items,
    required this.onComplete,
    required this.onSkip,
    required this.onReset,
    required this.onDelete,
    required this.locked,
    this.onEdit,
    this.compact = false,
    this.notebookMode = false,
    this.notebookIndent = 0,
    this.showDeleted = false,
    super.key,
  });

  final List<ResolvedChecklistItem> items;
  final void Function(ResolvedChecklistItem item) onComplete;
  final void Function(ResolvedChecklistItem item) onSkip;
  final void Function(ResolvedChecklistItem item) onReset;

  /// Called once the user confirms the delete the widget asks about, or at
  /// once when [locked], the handler refusing it with its sentence.
  final void Function(ResolvedChecklistItem item) onDelete;

  /// Whether the occurrence takes no change: the trash asks nothing.
  final bool locked;

  /// Called when the user edits an occurrence-only item's text.
  /// Only shown for items where [ResolvedChecklistItem.isOccurrenceOnly].
  final void Function(ResolvedChecklistItem item)? onEdit;

  /// When true, uses tighter spacing and smaller text.
  final bool compact;

  /// When true, each row renders as a [NotebookEntry] on the enclosing
  /// notebook's ruling. Requires a [HandDrawnNotebook] ancestor whose
  /// scope publishes the line height and color.
  final bool notebookMode;

  /// The marker column for notebook-mode rows, in logical pixels from
  /// the leading edge. Each row's first line starts here (the status
  /// square or deleted-item icon sits at this column) and wrapped rows
  /// align under the item text — a hanging indent — while every rule
  /// spans the full width beneath. Has no effect when [notebookMode] is
  /// false.
  final double notebookIndent;

  /// When true, deleted-for-occurrence items are shown with recovery Undo.
  final bool showDeleted;

  @override
  Widget build(BuildContext context) {
    final visibleItems = items
        .where(
          (item) =>
              item.isVisible || (showDeleted && item.isDeletedForOccurrence),
        )
        .toList();
    if (visibleItems.isEmpty) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: visibleItems.map((item) {
        if (item.isDeletedForOccurrence) {
          return _buildDeletedRow(item);
        }
        return _buildItemRow(context, item);
      }).toList(),
    );
  }

  // ── Row builders ──────────────────────────────────────────────────────────

  /// Deleted item row: dimmed with inline Undo recovery action.
  Widget _buildDeletedRow(ResolvedChecklistItem item) {
    final icon = Icon(
      Icons.remove_circle_outline,
      size: UIConstants.iconSizeM,
      color: AppColors.textSecondary.withValues(alpha: UIConstants.opacitySoft),
    );
    final textStyle = TextStyle(
      fontSize: compact
          ? UIConstants.fontSizeSmall
          : UIConstants.fontSizeCompact,
      color: AppColors.textSecondary.withValues(
        alpha: UIConstants.opacityMedium,
      ),
      decoration: TextDecoration.lineThrough,
    );
    final undo = InlineOptionButton(
      label: AppStrings.undo,
      icon: Icons.undo_rounded,
      color: AppColors.textSecondary,
      onTap: () => onReset(item),
    );
    final gap = compact ? UIConstants.spacingXS : UIConstants.spacingS;
    if (notebookMode) {
      // Hanging row: the icon sits at the marker column and wrapped rows
      // align under the text.
      return NotebookEntry(
        indent: notebookIndent + UIConstants.iconSizeM + gap,
        firstRowIndent: notebookIndent,
        children: [
          icon,
          SizedBox(width: gap),
          NotebookSpan(item.text, style: textStyle),
          SizedBox(width: gap),
          undo,
        ],
      );
    }
    return Row(
      children: [
        icon,
        SizedBox(width: gap),
        Expanded(child: Text(item.text, style: textStyle)),
        undo,
      ],
    );
  }

  /// An item added to the day is deleted; one from the task's list is
  /// removed from this occurrence. Either asks first.
  Future<void> _confirmDelete(
    BuildContext context,
    ResolvedChecklistItem item,
  ) async {
    final confirmed = await showConfirmation(
      context,
      title: item.isOccurrenceOnly
          ? 'Delete Checklist Item'
          : 'Remove Checklist Item',
      message: item.isOccurrenceOnly
          ? 'Delete "${item.text}"?'
          : 'Remove "${item.text}" from this occurrence?',
    );
    if (confirmed) {
      onDelete(item);
    }
  }

  /// Standard checklist item row with hand-drawn status square.
  Widget _buildItemRow(BuildContext context, ResolvedChecklistItem item) {
    final isActioned = item.isCompleted || item.isSkipped;
    final statusSquareSize = compact
        ? UIConstants.iconSizeXS
        : UIConstants.iconSizeS;
    final taskStatus = _mapStatus(item.occurrenceStatus);

    final statusSquare = HandDrawnStatusSquare(
      color: TaskStatusColor.of(taskStatus, isOverdue: false),
      isFilled: taskStatus != TaskStatus.pending,
      indicator: switch (taskStatus) {
        TaskStatus.completed => StatusIndicator.check,
        TaskStatus.skipped => StatusIndicator.dash,
        TaskStatus.pending => StatusIndicator.none,
      },
      size: statusSquareSize,
      scaleFactor: ScaledLayout.of(context).factor,
      seed: item.id.hashCode,
      onTap: () => _onStatusTap(item),
    );
    final textStyle = TextStyle(
      fontSize: compact
          ? UIConstants.fontSizeSmall
          : UIConstants.fontSizeCompact,
      color: _textColor(item),
      decoration: item.isCompleted ? TextDecoration.lineThrough : null,
    );
    // Edit affordance: only for occurrence-only items; built only when
    // shown, so the button (and its non-null use of [onEdit]) exists
    // exactly when it is displayed.
    final editButton = item.isOccurrenceOnly && onEdit != null && !isActioned
        ? IconButton(
            icon: const Icon(Icons.edit_outlined, size: UIConstants.iconSizeS),
            onPressed: () => onEdit!(item),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: UIConstants.iconButtonTapTarget,
              minHeight: UIConstants.iconButtonTapTarget,
            ),
            color: AppColors.textSecondary,
          )
        : null;

    final gap = compact ? UIConstants.spacingXS : UIConstants.spacingS;
    final Widget row;
    if (notebookMode) {
      // Hanging row: wrapped rows align under the item text, past the
      // square's rendered extent.
      final squareRendered = ScaledLayout.of(
        context,
      ).statusSquareExtent(statusSquareSize);
      row = NotebookEntry(
        indent: notebookIndent + squareRendered + gap,
        firstRowIndent: notebookIndent,
        children: [
          statusSquare,
          SizedBox(width: gap),
          NotebookSpan(item.text, style: textStyle),
          if (editButton != null) ...[SizedBox(width: gap), editButton],
        ],
      );
    } else {
      row = Row(
        children: [
          statusSquare,
          SizedBox(width: gap),
          Expanded(
            child: Text(
              item.text,
              style: textStyle,
              maxLines: compact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ?editButton,
        ],
      );
    }

    final buttons = SkipTrashButtons(
      onSkip: () => onSkip(item),
      onTrash: locked
          ? () => onDelete(item)
          : () => _confirmDelete(context, item),
      size: compact ? UIConstants.iconSizeS : UIConstants.iconSizeM,
      spacing: UIConstants.spacingXXS,
    );
    return SwipeRevealActions(
      enabled: !isActioned,
      // In notebook mode the trailing is sized to one ruled row, so the
      // revealed buttons overlay the right end of the item's first row
      // even when its text flows across several.
      trailing: notebookMode
          ? SizedBox(
              height: ScaledLayout.of(context).notebookLineHeight,
              child: Center(child: buttons),
            )
          : buttons,
      child: row,
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  static TaskStatus _mapStatus(OccurrenceChecklistStatus status) {
    switch (status) {
      case OccurrenceChecklistStatus.completed:
        return TaskStatus.completed;
      case OccurrenceChecklistStatus.skipped:
        return TaskStatus.skipped;
      case OccurrenceChecklistStatus.pending:
      case OccurrenceChecklistStatus.deletedForOccurrence:
        return TaskStatus.pending;
    }
  }

  void _onStatusTap(ResolvedChecklistItem item) {
    if (item.isPending) {
      onComplete(item);
    } else {
      onReset(item);
    }
  }

  Color _textColor(ResolvedChecklistItem item) {
    if (item.isCompleted || item.isSkipped) return AppColors.textSecondary;
    return AppColors.textPrimary;
  }
}
