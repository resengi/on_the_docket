import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/scaled_layout.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/day_note.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/utils/dialog_utils.dart';
import '../../../../shared/utils/duplicate_check.dart';
import '../../../../shared/widgets/docket_text_field.dart';

class DayNotesSection extends StatefulWidget {
  const DayNotesSection({
    required this.notes,
    required this.date,
    required this.repository,
    super.key,
  });

  final List<DayNote> notes;
  final DateTime date;
  final DocketRepository repository;

  @override
  State<DayNotesSection> createState() => _DayNotesSectionState();
}

class _DayNotesSectionState extends State<DayNotesSection> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _addNote() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    final success = await widget.repository.addDayNote(widget.date, text);
    if (success && mounted) {
      _controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    // HandDrawnNotebook publishes the ruling (lineHeight + lineColor) and
    // the page margins to the NotebookEntry rows below through a
    // NotebookScope, so the entries don't need an explicit lineHeight or
    // margin; NotebookEntry centers text on the row.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HandDrawnNotebook(
          lineHeight: ScaledLayout.of(context).notebookLineHeight,
          lineColor: AppColors.borderSubtle,
          leadingMargin: UIConstants.notebookPageMargin,
          trailingMargin: UIConstants.notebookPageMargin,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The header is a plain widget, so the page margin the
              // entries read from the scope is applied to it as padding.
              Padding(
                padding: const EdgeInsets.only(
                  left: UIConstants.notebookPageMargin,
                ),
                child: Text(
                  'Notes',
                  style: AppTypography.ruledSectionHeader(context),
                ),
              ),
              ...widget.notes.map(_buildNoteRow),
            ],
          ),
        ),
        const SizedBox(height: UIConstants.spacingS),
        Row(
          children: [
            Expanded(
              child: DocketTextField(
                controller: _controller,
                hintText: AppStrings.addNoteHint,
                onSubmitted: (_) => _addNote(),
                seed: widget.date.millisecondsSinceEpoch + 99,
              ),
            ),
            IconButton(
              icon: const Icon(
                Icons.add_circle_outline,
                size: UIConstants.iconSizeL,
              ),
              onPressed: _addNote,
              color: AppColors.accentPrimary,
            ),
          ],
        ),
      ],
    );
  }

  /// Width of the bullet column: the bullet glyph sits at the page
  /// margin inside this fixed-width box, and wrapped note rows hang at
  /// this indent, aligned under the note text.
  static const _bulletColumn = 14.0;

  /// Each note is a [NotebookEntry] (bullet + content) sized to its rows,
  /// with the delete button held top-right beside it.
  ///
  /// The entry sits in an [Expanded] so it has a finite width to wrap
  /// into, and the delete button keeps a fixed one-row column to the
  /// right. The bullet is a fixed-width widget child and the entry hangs
  /// at [_bulletColumn] (`firstRowIndent: 0`), so a note that wraps onto
  /// further rows aligns under its own text while the rules span the
  /// entry's full width beneath the bullet column.
  Widget _buildNoteRow(DayNote note) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: NotebookEntry(
            indent: _bulletColumn,
            firstRowIndent: 0,
            children: [
              const SizedBox(
                width: _bulletColumn,
                child: Text(
                  '•',
                  style: TextStyle(
                    fontSize: UIConstants.fontSizeCompact,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              NotebookSpan(
                note.content,
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeCompact,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: ScaledLayout.of(context).notebookLineHeight,
          child: IconButton(
            icon: const Icon(Icons.close, size: UIConstants.iconSizeXS),
            // Asks first; deleting a note is not undoable.
            onPressed: () async {
              final confirmed = await showConfirmation(
                context,
                title: 'Delete Note',
                message:
                    'Delete "${DuplicateCheck.truncatePreview(note.content) ?? note.content}"?',
              );
              if (confirmed && mounted) {
                await widget.repository.deleteDayNote(note.id);
              }
            },
            color: AppColors.destructive,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: UIConstants.iconButtonTapTarget,
              minHeight: UIConstants.iconButtonTapTarget,
            ),
          ),
        ),
      ],
    );
  }
}
