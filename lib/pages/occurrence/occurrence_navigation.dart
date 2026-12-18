import 'package:material_ui/material_ui.dart';
import 'package:recurrence_kit/recurrence_kit.dart';

import '../../core/constants/app_strings.dart';
import '../../data/models/definition_base.dart';
import '../../data/models/occurrence.dart';
import '../../data/models/task_definition.dart';
import '../../data/repositories/docket_repository.dart';
import '../../data/services/change_set.dart';
import '../../domain/occurrence/in_force.dart';
import '../../shared/services/change_flow.dart';
import '../../shared/services/undo_service.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/utils/editor_messages.dart';
import '../../shared/widgets/load_failure.dart';
import 'make_repeat_sheet.dart';
import 'occurrence_page.dart';

/// Opening, converting and cancelling occurrences, ending a series before
/// one, and deleting a definition, shared by every surface that shows them.
/// Every occurrence opens the occurrence page. An occurrence is cancelled, a
/// series ended or a definition deleted only through the action named for
/// it, each confirmed.
abstract final class OccurrenceNavigation {
  static Future<void> openTask(
    BuildContext context, {
    required TaskOccurrence occurrence,
    required DocketRepository repository,
  }) async {
    final fresh = await _lookUp(context, repository, occurrence);
    if (!context.mounted || fresh is! TaskOccurrence) {
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TaskOccurrencePage(occurrence: fresh, repository: repository),
      ),
    );
  }

  static Future<void> openEvent(
    BuildContext context, {
    required EventOccurrence occurrence,
    required DocketRepository repository,
  }) async {
    final fresh = await _lookUp(context, repository, occurrence);
    if (!context.mounted || fresh is! EventOccurrence) {
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            EventOccurrencePage(occurrence: fresh, repository: repository),
      ),
    );
  }

  /// [occurrence] as stored now; a failed read is said and opens nothing.
  static Future<Occurrence?> _lookUp(
    BuildContext context,
    DocketRepository repository,
    Occurrence occurrence,
  ) async {
    try {
      return await repository.getOccurrence(occurrence.identity);
    } on Exception {
      if (context.mounted) LoadFailure.say(context, 'this occurrence');
      return null;
    }
  }

  /// "Make it repeat" on a one-off's occurrence. A one-off made from a
  /// series revives it in one tap; any other one-off picks its pattern in a
  /// sheet on this page; both are planned writes applied through the one
  /// flow, which shows the review when the plan asks.
  static Future<void> makeItRepeat(
    BuildContext context, {
    required Occurrence occurrence,
    required DocketRepository repository,
  }) async {
    final definition = occurrence.definition;
    final oneOff = definition.oneOff;
    if (oneOff == null) {
      return;
    }
    RecurrenceRule? recurrence;
    if (oneOff.convertedFromId == null) {
      recurrence = await showMakeRepeatSheet(context, startDate: oneOff.date);
      if (recurrence == null || !context.mounted) {
        return;
      }
    }
    final plan = await repository.makeRepeat(
      definition,
      recurrence: recurrence,
    );
    if (!context.mounted) {
      return;
    }
    await ChangeFlow.applyPlan(
      context,
      repository,
      plan,
      entityType: occurrence is TaskOccurrence ? 'task' : 'event',
      applied: '"${occurrence.title}" repeats again',
    );
  }

  // ── Conversion, cancel, end, delete ──────────────────────────────────

  /// Makes [occurrence]'s day a one-off of its own once the user confirms: the
  /// series is archived and the one-off created.
  static Future<void> convertToOneOff(
    BuildContext context, {
    required Occurrence occurrence,
    required DocketRepository repository,
  }) async {
    if (EditorMessages.refuseArchived(context, occurrence.definition)) {
      return;
    }
    final entity = occurrence is TaskOccurrence ? 'task' : 'event';
    final confirmed = await showConfirmation(
      context,
      title: AppStrings.convertToOneOff,
      message: occurrence is TaskOccurrence
          ? "This can't be undone here. The series is archived and this day "
                'becomes a one-off task. Making it repeat again later brings '
                'the series back.'
          : "This can't be undone here. The series is archived and this day "
                'becomes a one-off event. Making it repeat again later brings '
                'the series back.',
      confirmLabel: 'Convert',
      destructive: false,
    );
    if (!confirmed || !context.mounted) {
      return;
    }
    final plan = await repository.convertToOneOff(occurrence);
    if (plan == null || !context.mounted) {
      return;
    }
    await ChangeFlow.applyPlan(
      context,
      repository,
      plan,
      entityType: entity,
      applied: '"${occurrence.title}" is now a one-off $entity',
    );
  }

  /// Cancels [occurrence] once confirmed, refused with the archived message on
  /// an archived item, and offers Undo, which reinstates it.
  static Future<void> cancelOccurrence(
    BuildContext context, {
    required Occurrence occurrence,
    required DocketRepository repository,
    required UndoService undoService,
  }) async {
    if (EditorMessages.refuseArchived(context, occurrence.definition)) {
      return;
    }
    final title = occurrence.title;
    final day = AppDateUtils.formatShortDate(occurrence.placement.startDay);
    final confirmed = await showConfirmation(
      context,
      title: 'Cancel occurrence?',
      message:
          '"$title" on $day will be marked cancelled. You can reinstate it '
          'later.',
      confirmLabel: AppStrings.cancelOccurrence,
      dismissLabel: 'Keep it',
      destructive: false,
    );
    if (!confirmed || !context.mounted) {
      return;
    }
    final cancelled = await repository.cancelOccurrence(occurrence.identity);
    if (!context.mounted) {
      return;
    }
    if (cancelled) {
      undoService.showUndoSnackbar(
        context,
        UndoAction(
          description: 'Cancelled "$title"',
          onUndo: () => repository.reinstateOccurrence(occurrence.identity),
          definitionIds: {occurrence.definitionId},
        ),
      );
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not cancel "$title"')));
    }
  }

  /// Ends a series before an occurrence through [plan], the end the repository
  /// planned for it, once confirmed; refused with the archived message on an
  /// archived item. Nothing is said after.
  static Future<void> endSeries(
    BuildContext context, {
    required SeriesEnd plan,
    required DocketRepository repository,
  }) async {
    final definition = plan.existing;
    if (EditorMessages.refuseArchived(context, definition)) {
      return;
    }
    final confirmed = await showConfirmation(
      context,
      title: 'End series?',
      message:
          '"${plan.subject}" will stop repeating after '
          '${AppDateUtils.formatShortDate(plan.lastDay)}. Occurrences from '
          "${AppDateUtils.formatShortDate(plan.endsBefore)} on won't appear, "
          'except completed ones.',
      confirmLabel: 'End series',
      dismissLabel: AppStrings.back,
    );
    if (!confirmed || !context.mounted) {
      return;
    }
    await ChangeFlow.applyPlan(
      context,
      repository,
      plan,
      entityType: definition is TaskDefinition ? 'task' : 'event',
    );
  }

  /// Deletes a whole task or event: confirms, moves it and everything it
  /// owns into the Trash, and offers Undo, which restores it from the
  /// Trash row. The row stays in the Trash after the snackbar is gone.
  static Future<bool> deleteDefinition(
    BuildContext context, {
    required DocketRepository repository,
    required DefinitionBase definition,
    required UndoService undoService,
  }) async {
    final title = InForce.on(definition, AppDateUtils.today).title;
    final confirmed = await showConfirmation(
      context,
      title: definition is TaskDefinition
          ? AppStrings.deleteTaskDefinition
          : AppStrings.deleteEventDefinition,
      message:
          'Move "$title" and everything recorded for it to the '
          'Trash? You can restore it from Settings > Trash.',
    );
    if (!confirmed || !context.mounted) {
      return false;
    }
    final item = await repository.moveToTrash(definition.id);
    if (item != null && context.mounted) {
      undoService.showUndoSnackbar(
        context,
        UndoAction(
          description: 'Moved "$title" to the Trash',
          onUndo: () => repository.restoreFromTrash(item.id),
          definitionIds: item.definitionIds,
        ),
      );
    }
    return item != null;
  }
}
