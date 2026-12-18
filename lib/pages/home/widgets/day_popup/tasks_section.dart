import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/scaled_layout.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence.dart';
import '../../../../data/models/task_label.dart';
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

class TasksSection extends StatelessWidget {
  const TasksSection({
    required this.title,
    required this.tasks,
    required this.repository,
    super.key,
  });

  final String title;
  final List<TaskOccurrence> tasks;
  final DocketRepository repository;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) return const SizedBox.shrink();

    // HandDrawnNotebook publishes the ruling (lineHeight + lineColor)
    // and the page margins through a NotebookScope; every NotebookEntry
    // below reads that scope, paints its own rule, and lays its content
    // between the margins, so the entries never need an explicit
    // lineHeight or margin.
    return HandDrawnNotebook(
      lineHeight: ScaledLayout.of(context).notebookLineHeight,
      lineColor: AppColors.borderSubtle,
      leadingMargin: UIConstants.notebookPageMargin,
      trailingMargin: UIConstants.notebookPageMargin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The header is a plain widget, so the page margin the entries
          // read from the scope is applied to it as padding.
          Padding(
            padding: const EdgeInsets.only(
              left: UIConstants.notebookPageMargin,
            ),
            child: Text(
              title,
              style: AppTypography.ruledSectionHeader(context),
            ),
          ),
          ...tasks.map(
            (tws) => TaskOccurrenceTile(
              key: ValueKey(tws.identity.key),
              occurrence: tws,
              repository: repository,
            ),
          ),
        ],
      ),
    );
  }
}

class TaskOccurrenceTile extends StatefulWidget {
  const TaskOccurrenceTile({
    required this.occurrence,
    required this.repository,
    super.key,
  });

  final TaskOccurrence occurrence;
  final DocketRepository repository;

  @override
  State<TaskOccurrenceTile> createState() => _TaskOccurrenceTileState();
}

class _TaskOccurrenceTileState extends TaskRowState<TaskOccurrenceTile> {
  /// Gap between the status square and task text.
  static const _statusSquareGap = UIConstants.spacingS;

  /// The text column for task rows, in logical pixels from the leading
  /// edge: the rendered status square (see
  /// [ScaledLayout.statusSquareExtent]) plus the gap. Title text starts
  /// here on row 0; wrapped title rows and every sub-row's content
  /// align to it via [NotebookEntry.indent], so
  /// their rules span the full width beneath it; the unruled affordances
  /// align to it with plain padding.
  double get _subRowLeft =>
      ScaledLayout.of(
        context,
      ).statusSquareExtent(UIConstants.taskStatusSquareSize) +
      _statusSquareGap;

  @override
  TaskOccurrence get occurrence => widget.occurrence;

  @override
  DocketRepository get repository => widget.repository;

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final labelId = occurrence.labelId;
    final label = labelId != null ? widget.repository.getLabel(labelId) : null;
    final isActioned = handler.isActioned;
    final hasChecklist = handler.hasResolvedChecklistItems;

    // Most children below are NotebookEntry blocks: each lays its content
    // onto ruled rows and sizes itself to exactly the rows it needs, so
    // there is no free-form vertical spacing. Two affordances fall back to
    // plain widgets and are therefore NOT ruled: the inline note editor
    // (it hosts an editable TextField, which a flowing entry can't contain)
    // and the right-aligned "Edit note" link (a flowing entry has no
    // per-row horizontal alignment).
    //
    // The swipe surface is the task's own header block — the title and
    // label rows. Checklist rows answer to their own per-item swipe
    // actions, and note affordances appear only on actioned tasks, where
    // the task swipe is disabled: skip and cancel apply to a pending,
    // uncancelled task alone.
    // The trailing cluster is sized to one ruled row, so the revealed
    // buttons overlay the right end of the title's first row.
    final rowHeight = ScaledLayout.of(context).notebookLineHeight;
    return Opacity(
      // An archived task's day, a completed one, is shown greyed.
      opacity: occurrence.definition.isArchived
          ? UIConstants.opacityInactiveSection
          : 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwipeRevealActions(
            enabled: handler.isCancellable,
            trailing: swipeButtons(rowHeight),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Title row: status square + wrapping title (≥1 ruled row)
                // Its colours follow the minute: the title, the square and the
                // badge turn overdue when a timed task falls due.
                ValueListenableBuilder<DateTime>(
                  valueListenable: clock.minute,
                  builder: (_, now, _) => _buildTitleRow(isActioned, now),
                ),

                // ── Label row: 0 or 1 ruled row ───────────────────────────
                if (label != null) _buildLabelRow(label),
              ],
            ),
          ),

          // ── Post-action lines: the completion's day, the note ─────────
          if (isActioned) ...[
            if (completedOnText case final text?) _buildCompletedOnRow(text),
            if (!editingNote) ...[
              if (handler.hasDisplayableNote) ...[
                // Note display: wrapping note text (N ruled rows)
                _buildNoteDisplay(),
                // "Edit note": right-aligned link (not ruled — see builder)
                _buildEditNoteRow(),
              ] else
                // "Add note": left-aligned ruled row
                _buildAddNoteRow(),
            ],

            // Note editor: plain text field + control row (not ruled —
            // see _buildInlineNoteEditor)
            if (editingNote) _buildInlineNoteEditor(),

            // Read-only checklist: ruled entry rows (text flows when long)
            if (hasChecklist) _buildChecklist(),
          ],

          // ── Pending-state checklist: ruled entry rows ─────────────────
          if (!isActioned && hasChecklist) _buildChecklist(),
        ],
      ),
    );
  }

  // ── Row builders ─────────────────────────────────────────────────────────

  /// Title row: tappable status square + flowing title text.
  ///
  /// The status square and the title flow together inside a single
  /// [NotebookEntry], which paints the rule and centers the content on the
  /// row. The square hangs at the leading edge (`firstRowIndent: 0`) while
  /// wrapped title rows align under the title text at [_subRowLeft], and
  /// the title *wraps* to additional ruled rows instead of being truncated
  /// with an ellipsis (a flowing entry has no per-run `maxLines`).
  ///
  /// Painted text is not itself a hit-test target, so the whole entry is
  /// wrapped in an opaque [GestureDetector] to open the task. The status
  /// square keeps its own opaque tap target, and being the deeper detector
  /// it wins taps on the square (complete / uncomplete) while taps anywhere
  /// else on the row open the task.
  Widget _buildTitleRow(bool isActioned, DateTime now) {
    final dueTime = occurrence.placement.isAllDay
        ? null
        : EditorText.describeTiming(occurrence.placement.timing);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => OccurrenceNavigation.openTask(
        context,
        occurrence: occurrence,
        repository: widget.repository,
      ),
      child: NotebookEntry(
        indent: _subRowLeft,
        firstRowIndent: 0,
        children: [
          statusSquare(now),
          const SizedBox(width: _statusSquareGap),
          if (dueTime != null) ...[
            DueTimeBadge(
              time: dueTime,
              style: TaskMarkStyle.of(occurrence, now),
            ),
            const SizedBox(width: _statusSquareGap),
          ],
          NotebookSpan(
            occurrence.title,
            style: AppTypography.title(
              fontSize: UIConstants.fontSizeBody,
              fontWeight: FontWeight.w500,
              struck: handler.isCompleted || occurrence.isCancelled,
              color: isActioned
                  ? AppColors.textSecondary
                  : (handler.isOverdue(now)
                        ? AppColors.overdue
                        : AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  /// Label row: label chip on its own ruled row.
  ///
  /// The chip is passed as a single inline widget child; the entry's
  /// [NotebookEntry.indent] aligns it with the title text while the rule
  /// spans the full width beneath the indent.
  Widget _buildLabelRow(TaskLabel label) {
    return NotebookEntry(
      indent: _subRowLeft,
      children: [LabelChip(name: label.name, color: label.color)],
    );
  }

  /// "Add note" row for actioned tasks with no note.
  ///
  /// The opaque [GestureDetector] makes the painted-text row tappable
  /// across the full ruled row, including the indent gap.
  Widget _buildAddNoteRow() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => editingNote = true),
      child: NotebookEntry(
        indent: _subRowLeft,
        children: [
          NotebookSpan(
            AppStrings.addNote,
            style: TextStyle(
              fontSize: UIConstants.fontSizeSmall,
              fontWeight: FontWeight.w500,
              color: AppColors.accentPrimary.withValues(
                alpha: UIConstants.opacityStrong,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The style of the lines under an actioned task's title: the day it was
  /// completed on and its note.
  static const _subRowStyle = TextStyle(
    fontSize: UIConstants.fontSizeCompact,
    color: AppColors.textSecondary,
    fontStyle: FontStyle.italic,
  );

  /// The completion's day, with its clock for a timed task: one ruled row.
  Widget _buildCompletedOnRow(String text) => NotebookEntry(
    indent: _subRowLeft,
    children: [NotebookSpan(text, style: _subRowStyle)],
  );

  /// Displayed note block. Multiline content flows across ruled rows,
  /// every row holding the indent.
  Widget _buildNoteDisplay() {
    return NotebookEntry(
      indent: _subRowLeft,
      children: [NotebookSpan(handler.note!, style: _subRowStyle)],
    );
  }

  /// "Edit note" link, right-aligned, below the note display.
  ///
  /// Kept as a plain right-aligned widget rather than a [NotebookEntry]:
  /// a flowing entry lays content from the leading edge and offers no
  /// per-row horizontal alignment, so this single line is not ruled. The
  /// [SizedBox] preserves the one-row height for vertical rhythm.
  Widget _buildEditNoteRow() {
    return Padding(
      padding: EdgeInsets.only(
        left: UIConstants.notebookPageMargin + _subRowLeft,
      ),
      child: SizedBox(
        height: ScaledLayout.of(context).notebookLineHeight,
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
    );
  }

  /// Checklist block. Each item is a ruled [NotebookEntry] row; long
  /// item text flows across additional ruled rows.
  Widget _buildChecklist() {
    return OccurrenceChecklist(
      items: handler.resolvedChecklist,
      onComplete: handler.onItemComplete,
      onSkip: handler.onItemSkip,
      onReset: handler.onItemReset,
      onDelete: handler.onItemDelete,
      locked: handler.isLocked,
      compact: true,
      notebookMode: true,
      notebookIndent: _subRowLeft,
    );
  }

  /// Inline note editor: editable field + right-aligned controls.
  ///
  /// A [NotebookEntry] can't host a width-filling editable field (its
  /// widget children are laid out with unbounded constraints), so the
  /// editor and its control row are plain widgets and are not ruled. When
  /// the note is saved it renders back through [_buildNoteDisplay], which
  /// *is* ruled.
  Widget _buildInlineNoteEditor() {
    return Padding(
      padding: EdgeInsets.only(
        left: UIConstants.notebookPageMargin + _subRowLeft,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: noteController,
            onTapOutside: KeyboardUtils.dismissOnTapOutside,
            autofocus: true,
            maxLines: null,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              color: AppColors.textPrimary,
              fontStyle: FontStyle.italic,
            ),
            decoration: const InputDecoration(
              hintText: AppStrings.addNoteHint,
              hintStyle: TextStyle(
                fontSize: UIConstants.fontSizeCompact,
                color: AppColors.textSecondary,
                fontStyle: FontStyle.italic,
              ),
              border: InputBorder.none,
              isCollapsed: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: closeNote,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 0),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    AppStrings.cancel,
                    style: TextStyle(fontSize: UIConstants.fontSizeSmall),
                  ),
                ),
                const SizedBox(width: UIConstants.spacingS),
                FilledButton(
                  onPressed: saveNote,
                  style: FilledButton.styleFrom(
                    padding: ScaledLayout.of(context).compactButtonPadding,
                    minimumSize: ScaledLayout.of(context).compactButtonMinSize,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    AppStrings.save,
                    style: TextStyle(fontSize: UIConstants.fontSizeSmall),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
