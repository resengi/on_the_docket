import 'package:material_ui/material_ui.dart';

import '../../data/models/event_definition.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/reminder.dart';
import '../../data/models/schedule.dart';
import '../../data/repositories/docket_repository.dart';
import 'date_utils.dart';
import 'duplicate_check.dart';
import 'editor_messages.dart';

/// "Copy to Another Day": a standalone one-off copy of an event occurrence
/// on a chosen day, after the duplicate check.
abstract final class EventCopy {
  /// A standalone one-off copy of an event occurrence on [targetStartDay]:
  /// the resolved title, fields, timing (span preserved), and reminders.
  /// Relative and day-of reminders are occurrence-relative and copy
  /// unchanged; absolute reminders shift by the whole-day delta,
  /// preserving their wall-clock time.
  static EventDefinition buildEventCopy({
    required EventFields fields,
    required OccurrenceTiming timing,
    required DateTime sourceStartDay,
    required DateTime targetStartDay,
    required List<Reminder> reminders,
  }) {
    final source = AppDateUtils.normalizeDate(sourceStartDay);
    final target = AppDateUtils.normalizeDate(targetStartDay);
    final dayDelta = AppDateUtils.daysBetween(source, target);
    final shifted = [
      for (final r in reminders)
        r is AbsoluteReminder ? r.movedBy(dayDelta) : r,
    ];
    return EventDefinition.create(
      fields: fields,
      timing: timing,
      schedule: OneOffSchedule(date: target),
      reminders: shifted,
    );
  }

  /// The copy-to-another-day flow for an event occurrence: a date picker,
  /// the duplicate-title prompt on the chosen day, a standalone one-off
  /// copy, and a confirmation snackbar. The page stays put so several
  /// copies can be made in a row.
  static Future<void> runCopyEventFlow(
    BuildContext context,
    DocketRepository repository, {
    required EventFields fields,
    required OccurrenceTiming timing,
    required DateTime sourceStartDay,
    required List<Reminder> reminders,
  }) async {
    final bounds = AppDateUtils.pickerBounds();
    final targetDay = await showDatePicker(
      context: context,
      initialDate: sourceStartDay,
      firstDate: bounds.first,
      lastDate: bounds.last,
    );
    if (targetDay == null || !context.mounted) {
      return;
    }
    final shouldContinue = await DuplicateCheck.confirmNoDuplicateOnDay(
      context,
      repository,
      isTask: false,
      title: fields.title,
      targetDate: targetDay,
    );
    if (!shouldContinue || !context.mounted) {
      return;
    }
    final copy = buildEventCopy(
      fields: fields,
      timing: timing,
      sourceStartDay: sourceStartDay,
      targetStartDay: targetDay,
      reminders: reminders,
    );
    final success = await repository.createDefinition(copy);
    if (!context.mounted) {
      return;
    }
    if (!success) {
      EditorMessages.showSaveError(context, 'event');
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Copied to ${AppDateUtils.formatFullDate(copy.oneOff!.date)}',
        ),
      ),
    );
  }
}
