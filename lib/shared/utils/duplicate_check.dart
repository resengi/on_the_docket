import 'package:material_ui/material_ui.dart';

import '../../data/models/occurrence.dart';
import '../../data/repositories/docket_repository.dart';
import '../widgets/load_failure.dart';
import 'dialog_utils.dart';
import 'editor_text.dart';

/// Possible duplicates: titles compared after normalising, the context
/// line shown for each match, and the confirmation on a day that already
/// holds an item of the same kind and title.
abstract final class DuplicateCheck {
  static String normalizeTitle(String title) => title.trim().toLowerCase();

  static const int _previewMaxLength = 80;

  static String? truncatePreview(String? text) {
    if (text == null || text.trim().isEmpty) {
      return null;
    }
    final trimmed = text.trim();
    if (trimmed.length <= _previewMaxLength) {
      return trimmed;
    }
    return '${trimmed.substring(0, _previewMaxLength)}…';
  }

  /// Whether to go ahead: true when no task ([isTask]) or event with the
  /// same normalized title already lands on [targetDate], or when the user
  /// confirms going ahead anyway; false when they back out, or when the day
  /// cannot be read, which [LoadFailure.say] reports. [excludeId] is skipped
  /// so an item never matches itself.
  static Future<bool> confirmNoDuplicateOnDay(
    BuildContext context,
    DocketRepository repository, {
    required bool isTask,
    required String title,
    required DateTime targetDate,
    String? excludeId,
  }) async {
    final DayData dayData;
    try {
      dayData = await repository.getDayData(targetDate);
    } on Exception {
      if (context.mounted) LoadFailure.say(context, 'that day');
      return false;
    }
    if (!context.mounted) {
      return false;
    }
    final draftNormalized = normalizeTitle(title);
    final matches = [
      for (final o in isTask ? dayData.tasks : dayData.events)
        if (o.definitionId != excludeId &&
            normalizeTitle(o.title) == draftNormalized)
          _matchContext(o),
    ];
    if (matches.isEmpty) {
      return true;
    }
    return showDuplicateConfirmation(context, existingMatches: matches);
  }

  /// The line shown for a match: the title, an event's timing, the
  /// pattern of a series, and a preview of the description (quoted, on a
  /// task) or of the location, else the description (on an event).
  static String _matchContext(Occurrence o) {
    final recurrence = o.definition.recurring?.recurrence.displayText;
    return switch (o) {
      TaskOccurrence t => [
        t.title,
        ?recurrence,
        if (truncatePreview(t.description) case final preview?) '"$preview"',
      ].join(' · '),
      EventOccurrence e => [
        e.title,
        EditorText.describeTiming(e.placement.timing),
        ?recurrence,
        ?(truncatePreview(e.location) ?? truncatePreview(e.description)),
      ].join(' · '),
    };
  }
}
