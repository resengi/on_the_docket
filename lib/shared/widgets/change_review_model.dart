import '../../core/constants/app_strings.dart';
import '../../data/models/definition_base.dart';
import '../../data/models/task_definition.dart';
import '../../data/services/change_set.dart';
import '../../domain/occurrence/in_force.dart';
import '../utils/date_utils.dart';
import '../utils/editor_text.dart';
import '../utils/field_change.dart';

/// What the review shows for a change set: summary sections, the rows per
/// updated item from its typed edit for a set that is not a restore (a
/// restore's rows are its questions), the shaping choices and the questions
/// to collect answers for. A one-action editor save has no
/// summary; an import has several sections; a restore lists its updated
/// items by name, their changes being its questions.
class ChangeReviewModel {
  ChangeReviewModel(this.set) : sections = _buildSections(set);

  final ChangeSet set;
  final List<ReviewSection> sections;

  /// The rows per updated item, built when the summary first reads them
  /// (an editor save's review never does).
  late final Map<String, List<FieldChange>> diffs = {
    if (!set.fromBackup)
      for (final u in set.updates)
        u.existing.id: u.edit.rowsAgainst(
          u.existing,
          u.today,
          labelName: u.labelName,
        ),
  };

  bool get isRestore => set.fromBackup;
  bool get canApply => set.canApply;
  List<Shaping> get shaping => set.shaping;
  List<Question> get questions => set.questions;

  /// Whether the summary is worth showing: more than one action, or any
  /// delete, or a restore.
  bool get showSummary =>
      set.actions.length > 1 || set.deleteCount > 0 || set.fromBackup;

  static List<ReviewSection> _buildSections(ChangeSet v) {
    final sections = <ReviewSection>[];
    for (final note in v.notes) {
      sections.add(
        ReviewSection(
          label: note,
          category: ReviewCategory.update,
          details: const [],
        ),
      );
    }
    final events = v.creates.where((c) => c.draft is! TaskDefinition).toList();
    final tasks = v.creates.where((c) => c.draft is TaskDefinition).toList();
    if (events.isNotEmpty) {
      sections.add(
        ReviewSection(
          label: '${AppStrings.plural(events.length, 'event')} to create',
          category: ReviewCategory.create,
          details: events.map((c) => _describe(c.draft, c.today)).toList(),
        ),
      );
    }
    if (tasks.isNotEmpty) {
      sections.add(
        ReviewSection(
          label: '${AppStrings.plural(tasks.length, 'task')} to create',
          category: ReviewCategory.create,
          details: tasks.map((c) => _describe(c.draft, c.today)).toList(),
        ),
      );
    }
    final records = v.recordCreates.toList();
    if (records.isNotEmpty) {
      sections.add(
        ReviewSection(
          label: '${AppStrings.plural(records.length, 'record')} to restore',
          category: ReviewCategory.create,
          details: records.map((r) => r.describe).toList(),
        ),
      );
    }
    final noteCreates = v.noteCreates.toList();
    if (noteCreates.isNotEmpty) {
      sections.add(
        ReviewSection(
          label: '${AppStrings.plural(noteCreates.length, 'day note')} to add',
          category: ReviewCategory.create,
          details: noteCreates
              .map(
                (n) =>
                    '${AppDateUtils.formatShortDate(n.note.date)}: ${n.note.content}',
              )
              .toList(),
        ),
      );
    }
    final noteUpdates = v.noteUpdates.toList();
    if (noteUpdates.isNotEmpty) {
      sections.add(
        ReviewSection(
          label:
              '${AppStrings.plural(noteUpdates.length, 'day note')} that differ',
          category: ReviewCategory.update,
          details: noteUpdates
              .map(
                (n) =>
                    '${AppDateUtils.formatShortDate(n.note.date)}: ${n.note.content}',
              )
              .toList(),
        ),
      );
    }
    final labelUpdates = v.labelUpdates.toList();
    if (labelUpdates.isNotEmpty) {
      sections.add(
        ReviewSection(
          label:
              '${AppStrings.plural(labelUpdates.length, 'label')} that differ',
          category: ReviewCategory.update,
          details: labelUpdates.map((l) => l.describe).toList(),
        ),
      );
    }
    final trash = v.trashCreates.toList();
    if (trash.isNotEmpty) {
      sections.add(
        ReviewSection(
          label: '${AppStrings.plural(trash.length, 'Trash row')} to add',
          category: ReviewCategory.create,
          details: trash.map((t) => t.item.title).toList(),
        ),
      );
    }
    final labels = v.labelCreates.toList();
    if (labels.isNotEmpty) {
      sections.add(
        ReviewSection(
          label: '${AppStrings.plural(labels.length, 'label')} to import',
          category: ReviewCategory.create,
          details: labels.map((l) => l.label.name).toList(),
        ),
      );
    }
    final actions = v.occurrenceActions.toList();
    if (actions.isNotEmpty) {
      sections.add(
        ReviewSection(
          label: AppStrings.plural(actions.length, 'occurrence action'),
          category: ReviewCategory.update,
          details: actions.map((a) => a.describe).toList(),
        ),
      );
    }
    final deletes = v.deletes.toList();
    if (deletes.isNotEmpty) {
      sections.add(
        ReviewSection(
          label: '${AppStrings.plural(deletes.length, 'item')} to delete',
          category: ReviewCategory.delete,
          details: deletes
              .map(
                (d) =>
                    '${d.describe}'
                    '${d.cascadeCount > 0 ? ' + ${AppStrings.plural(d.cascadeCount, 'record')}' : ''}',
              )
              .toList(),
        ),
      );
    }
    final noteDeletes = v.noteDeletes.toList();
    if (noteDeletes.isNotEmpty) {
      sections.add(
        ReviewSection(
          label:
              '${AppStrings.plural(noteDeletes.length, 'day note')} to delete',
          category: ReviewCategory.delete,
          details: noteDeletes
              .map(
                (n) =>
                    '${AppDateUtils.formatShortDate(n.note.date)}: ${n.note.content}',
              )
              .toList(),
        ),
      );
    }
    return sections;
  }

  /// One line for a definition as it stands on [today], the plan's day: title
  /// and timing in force, the cadence in force from its start date, or the
  /// one-off date.
  static String _describe(DefinitionBase d, DateTime today) {
    final inForce = InForce.on(d, today);
    return [
      inForce.title,
      if (inForce.recurrence case final r?) ...[
        r.displayText,
        'from ${AppDateUtils.formatShortDate(d.recurring!.startDate)}',
      ] else
        AppDateUtils.formatShortDate(d.oneOff!.date),
      EditorText.describeTiming(inForce.timing),
    ].join(' · ');
  }
}

class ReviewSection {
  const ReviewSection({
    required this.label,
    required this.category,
    required this.details,
  });

  final String label;
  final ReviewCategory category;
  final List<String> details;
}

enum ReviewCategory { create, update, delete }
