import 'package:material_ui/material_ui.dart';

import '../../data/models/definition_base.dart';
import '../../data/repositories/docket_repository.dart';
import '../../data/services/change_set.dart';
import '../../domain/definition_edit.dart';
import '../utils/editor_messages.dart';
import '../widgets/change_review_page.dart';

/// When the review is shown: always (an import, a restore: nothing applies
/// until the user confirms), or when the plan raises a question.
enum ReviewPolicy { always, whenAsked }

/// A planned change's way from a page to the repository: plan, review under
/// a [ReviewPolicy], apply. The editors, the occurrence page, ending a
/// series, the Trash's merge, the range import and the backup restore all
/// go through it.
abstract final class ChangeFlow {
  /// The editor's save: plan the edit as a change set of one action, show
  /// the review if it raises any question, apply. Returns true when saved,
  /// false when the user cancelled or the save failed, the reason shown.
  static Future<bool> saveDefinition(
    BuildContext context,
    DocketRepository repository, {
    required DefinitionEdit edit,
    required DefinitionBase? existing,
    required bool isTask,
    required String entityType,
    required DateTime today,
  }) => planAndApply(
    context,
    repository,
    plan: () async => existing == null
        ? repository.planCreate(edit.create(isTask: isTask, today: today))
        : await repository.planEdit(existing, edit),
    entityType: entityType,
  );

  /// Plans through [plan] and applies the action through [applyPlan]. A plan
  /// the repository refuses with a [FormatException] is shown as the save
  /// error with its reason. False when refused, declined or failed.
  static Future<bool> planAndApply(
    BuildContext context,
    DocketRepository repository, {
    required Future<PlannedAction> Function() plan,
    required String entityType,
    String? applied,
  }) async {
    final PlannedAction action;
    try {
      action = await plan();
    } on FormatException catch (e) {
      if (context.mounted) {
        EditorMessages.showSaveError(context, entityType, reason: e.message);
      }
      return false;
    }
    if (!context.mounted) {
      return false;
    }
    return applyPlan(
      context,
      repository,
      action,
      entityType: entityType,
      applied: applied,
    );
  }

  /// Shows the change review for the full backup [document] and applies it
  /// if the user accepts. Returns true when it was applied; false when the
  /// user backed out or it could not be restored, which is said.
  static Future<bool> restoreFullBackup(
    BuildContext context,
    DocketRepository repository,
    Map<String, dynamic> document,
  ) async {
    final ChangeSet set;
    try {
      set = await repository.validateFullImport(document);
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The backup could not be read.')),
        );
      }
      return false;
    }
    if (!context.mounted) return false;
    return applyChangeSet(
      context,
      repository,
      set,
      entityType: 'backup',
      review: ReviewPolicy.always,
      applied: 'Backup restored',
    );
  }

  /// Shows the review under [review], then applies the set it reshaped
  /// under its answers. Says [applied] on success when given; a failure is
  /// shown as the editor's save error with its reason, a read that failed
  /// (rolled back) with the reason "the read failed".
  static Future<bool> applyChangeSet(
    BuildContext context,
    DocketRepository repository,
    ChangeSet set, {
    required String entityType,
    required ReviewPolicy review,
    String? applied,
  }) async {
    ChangeResolutions? resolutions;
    if (review == ReviewPolicy.always || set.needsReview) {
      final outcome = await ChangeReviewPage.show(context, set, repository);
      if (outcome == null || !context.mounted) {
        return false;
      }
      set = outcome.set;
      resolutions = outcome.answers;
    }
    final String? failure;
    try {
      failure = await repository.apply(set, resolutions: resolutions);
    } on Exception {
      // Not a write failure or a refusal (those come back as the apply's
      // message): a database read failed in the reshape or the batch, and
      // nothing was written.
      if (context.mounted) {
        EditorMessages.showSaveError(
          context,
          entityType,
          reason: 'the read failed',
        );
      }
      return false;
    }
    if (context.mounted) {
      if (failure != null) {
        EditorMessages.showSaveError(context, entityType, reason: failure);
      } else if (applied != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(applied)));
      }
    }
    return failure == null;
  }

  /// Applies one planned action (an editor's save, an occurrence edit, ending
  /// a series) through the same review and apply as every other change;
  /// [applied] as in [applyChangeSet].
  static Future<bool> applyPlan(
    BuildContext context,
    DocketRepository repository,
    PlannedAction action, {
    required String entityType,
    String? applied,
  }) => applyChangeSet(
    context,
    repository,
    ChangeSet(actions: [action]),
    entityType: entityType,
    review: ReviewPolicy.whenAsked,
    applied: applied,
  );
}
