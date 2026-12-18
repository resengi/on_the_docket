import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/repositories/docket_repository.dart';
import '../../domain/draft_timing.dart';
import '../widgets/field_change_list.dart';
import 'date_utils.dart';
import 'field_change.dart';
import 'keyboard_utils.dart';

// The app's dialog home: the confirmation before an action, the typed
// confirmation before one that cannot be taken back, the notice with
// nothing to decide, the unsaved-work guard, the series edit-scope picker,
// the duplicate check, and the end-day picker both editing pages share.

/// Asks before an action: [confirmLabel] goes ahead, in the destructive
/// colour unless [destructive] is false; [dismissLabel] backs out. True when
/// confirmed.
Future<bool> showConfirmation(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = AppStrings.delete,
  String dismissLabel = AppStrings.cancel,
  bool destructive = true,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(dismissLabel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: destructive
              ? TextButton.styleFrom(foregroundColor: AppColors.destructive)
              : null,
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Asks before an action that cannot be taken back, which goes ahead only
/// once the user has typed [word]. True when confirmed.
Future<bool> showTypedConfirmation(
  BuildContext context, {
  required String title,
  required String message,
  required String word,
  required String confirmLabel,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => _TypedConfirmationDialog(
      title: title,
      message: message,
      word: word,
      confirmLabel: confirmLabel,
    ),
  );
  return confirmed ?? false;
}

class _TypedConfirmationDialog extends StatefulWidget {
  const _TypedConfirmationDialog({
    required this.title,
    required this.message,
    required this.word,
    required this.confirmLabel,
  });

  final String title;
  final String message;
  final String word;
  final String confirmLabel;

  @override
  State<_TypedConfirmationDialog> createState() =>
      _TypedConfirmationDialogState();
}

class _TypedConfirmationDialogState extends State<_TypedConfirmationDialog> {
  final _controller = TextEditingController();

  bool get _confirmed =>
      _controller.text.trim().toUpperCase() == widget.word.toUpperCase();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            const SizedBox(height: UIConstants.spacingL),
            Text(
              'Type ${widget.word} to confirm:',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: UIConstants.spacingS),
            TextField(
              controller: _controller,
              onTapOutside: KeyboardUtils.dismissOnTapOutside,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: widget.word,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              autocorrect: false,
              enableSuggestions: false,
              autofocus: true,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          onPressed: _confirmed ? () => Navigator.pop(context, true) : null,
          style: FilledButton.styleFrom(backgroundColor: AppColors.destructive),
          child: Text(
            widget.confirmLabel,
            style: const TextStyle(color: AppColors.onAccent),
          ),
        ),
      ],
    );
  }
}

/// Tells the user something that leaves nothing to decide; one button
/// closes it.
Future<void> showNotice(
  BuildContext context, {
  required String title,
  required String message,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: Text(message),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('OK'),
      ),
    ],
  ),
);

enum UnsavedWorkChoice { save, discard, keepEditing }

Future<UnsavedWorkChoice> showUnsavedWorkDialog(
  BuildContext context, {
  required List<FieldChange> changes,
}) async {
  final choice = await showDialog<UnsavedWorkChoice>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('You have unsaved work on this page'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [FieldChangeList(changes: changes)],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.pop(context, UnsavedWorkChoice.keepEditing),
          child: const Text('Keep editing'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, UnsavedWorkChoice.discard),
          child: const Text('Discard'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, UnsavedWorkChoice.save),
          child: const Text('Save changes'),
        ),
      ],
    ),
  );
  return choice ?? UnsavedWorkChoice.keepEditing;
}

/// This occurrence only, or this and future? Null when cancelled.
Future<EditScope?> showSeriesEditScopePicker(
  BuildContext context, {
  required String title,
  required String message,
  List<FieldChange>? changes,
}) {
  final hasChanges = changes != null && changes.isNotEmpty;
  return showDialog<EditScope>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasChanges) ...[
              FieldChangeList(changes: changes),
              const SizedBox(height: UIConstants.spacingM),
            ],
            Text(message),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text(AppStrings.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, EditScope.thisOccurrence),
          child: const Text('This occurrence'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, EditScope.thisAndFuture),
          child: const Text('This and future'),
        ),
      ],
    ),
  );
}

Future<bool> showDuplicateConfirmation(
  BuildContext context, {
  required List<String> existingMatches,
}) async {
  final matchCount = existingMatches.length;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Possible Duplicate'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            matchCount == 1
                ? 'An item with a similar title already exists on this day:'
                : '$matchCount items with a similar title already exist on this day:',
          ),
          const SizedBox(height: UIConstants.spacingM),
          for (final match in existingMatches)
            Padding(
              padding: const EdgeInsets.only(bottom: UIConstants.spacingS),
              child: Text(
                match,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          const SizedBox(height: UIConstants.spacingS),
          const Text('Would you like to save anyway?'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text(AppStrings.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Save Anyway'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// The end-day picker both editing pages share: opens on the end day while
/// [draft] spans days, else on the day after [shownStart], the shown start its
/// earliest. [draft] with the picked end, measured from the shown start; null
/// when dismissed.
Future<DraftTiming?> pickEndDay(
  BuildContext context,
  DraftTiming draft, {
  required DateTime shownStart,
}) async {
  final picked = await showDatePicker(
    context: context,
    initialDate: AppDateUtils.addDays(
      shownStart,
      draft.spans ? draft.endDayOffset : 1,
    ),
    firstDate: shownStart,
    lastDate: AppDateUtils.pickerBounds().last,
  );
  if (picked == null) {
    return null;
  }
  final offset = AppDateUtils.daysBetween(
    shownStart,
    AppDateUtils.normalizeDate(picked),
  );
  return draft.withEndDay(AppDateUtils.addDays(draft.day, offset));
}
