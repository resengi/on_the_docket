import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../data/models/definition_base.dart';
import '../../data/models/occurrence.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/task_definition.dart';
import '../../data/models/task_label.dart';
import '../../providers/notification_provider.dart';

/// The messages a surface shows before or after a write: the title and label
/// name checks, the archived refusal, the save and delete failures, the
/// notification permission request.
abstract final class EditorMessages {
  /// True when [title] holds under the title rule; otherwise shows the rule's
  /// sentence and returns false.
  static bool validateTitle(BuildContext context, String title) =>
      _holds(context, OccurrenceFields.titleProblem(title));

  /// True when [name] holds under the label name rule; otherwise shows the
  /// rule's sentence and returns false.
  static bool validateLabelName(BuildContext context, String name) =>
      _holds(context, TaskLabel.nameProblem(name));

  /// True for no [problem]; otherwise shows it and returns false.
  static bool _holds(BuildContext context, String? problem) {
    if (problem == null) {
      return true;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(problem)));
    return false;
  }

  /// An archived definition cannot be edited. Shows the rule's message and
  /// returns true when [definition] is archived, so the caller stops; false
  /// lets the edit go on.
  static bool refuseArchived(BuildContext context, DefinitionBase definition) {
    if (!definition.isArchived) {
      return false;
    }
    final entity = definition is TaskDefinition ? 'task' : 'event';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'This $entity is currently archived, please un-archive it or make '
          'a copy if you want to make edits.',
        ),
      ),
    );
    return true;
  }

  /// An archived item or a cancelled occurrence takes no fact; shows the
  /// archived message when the definition is archived, else the reinstate
  /// sentence.
  static void refuseLocked(BuildContext context, Occurrence occurrence) {
    if (refuseArchived(context, occurrence.definition)) {
      return;
    }
    if (occurrence.isCancelled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(AppStrings.reinstateToChange)),
      );
    }
  }

  /// The save failed: with [reason], the plan's, the apply's or the flow's
  /// own words for why (a title missing, a series with no occurrences; a
  /// write refused; a read that failed).
  static void showSaveError(
    BuildContext context,
    String entityType, {
    String? reason,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          reason == null
              ? 'Could not save the $entityType.'
              : 'Could not save the $entityType: $reason',
        ),
      ),
    );
  }

  static void showDeleteError(BuildContext context, String entityType) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Could not delete the $entityType.')),
    );
  }

  /// Requests notification permissions if not already granted.
  /// Shows a snackbar on denial.
  static Future<void> requestNotificationPermissions(
    BuildContext context,
    NotificationProvider np,
  ) async {
    if (np.permissionsGranted) {
      return;
    }
    final granted = await np.requestPermissions();
    if (!granted && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Notifications require permission. Enable them in your device settings.',
          ),
        ),
      );
    }
  }
}
