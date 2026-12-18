import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/occurrence.dart';
import '../../data/models/occurrence_records.dart';

/// Centralized color mapping for task statuses.
abstract final class TaskStatusColor {
  static Color of(TaskStatus status, {bool isOverdue = false}) {
    switch (status) {
      case TaskStatus.completed:
        return AppColors.completed;
      case TaskStatus.skipped:
        return AppColors.skipped;
      case TaskStatus.pending:
        return isOverdue ? AppColors.overdue : AppColors.textSecondary;
    }
  }
}

/// The colours of a timed task's marks (its time badge, its timeline tab and
/// dashed line), matching the checkbox: clear with ink text while pending, then
/// the status colour once it is overdue, completed, skipped or cancelled.
final class TaskMarkStyle {
  const TaskMarkStyle({
    required this.fill,
    required this.border,
    required this.text,
    this.bands = const [],
  });

  /// A settled status: a wash of its colour, the text in the colour.
  factory TaskMarkStyle.settled(Color color) => TaskMarkStyle(
    fill: color.withValues(alpha: UIConstants.opacityStatusWash),
    border: color,
    text: color,
  );

  /// One task's style at [now].
  factory TaskMarkStyle.of(TaskOccurrence t, DateTime now) =>
      TaskMarkStyle.forAll([t], now);

  /// Several tasks at one clock: the overdue red if any is overdue;
  /// pending while all are; one colour when all share it; otherwise a
  /// band per task in its own colour (a pending task's band clear), the
  /// text in ink.
  factory TaskMarkStyle.forAll(List<TaskOccurrence> tasks, DateTime now) {
    if (tasks.any((t) => t.isOverdue(now))) {
      return TaskMarkStyle.settled(AppColors.overdue);
    }
    final each = [for (final t in tasks) _settledOf(t)];
    if (each.every((c) => c == null)) return pending;
    final first = each.first;
    if (first != null && each.every((c) => c == first)) {
      return TaskMarkStyle.settled(first);
    }
    return TaskMarkStyle(
      fill: pending.fill,
      border: pending.border,
      text: AppColors.textPrimary,
      bands: [
        for (final c in each)
          (
            fill:
                c?.withValues(alpha: UIConstants.opacityStatusWash) ??
                pending.fill,
            border: c ?? pending.border,
          ),
      ],
    );
  }

  static Color? _settledOf(TaskOccurrence t) => t.isCancelled
      ? AppColors.cancelled
      : t.isCompleted
      ? AppColors.completed
      : t.isSkipped
      ? AppColors.skipped
      : null;

  final Color fill;
  final Color border;
  final Color text;

  /// Left to right, one band per task when the group's colours differ;
  /// empty for one colour throughout.
  final List<({Color fill, Color border})> bands;

  static const pending = TaskMarkStyle(
    fill: Colors.transparent,
    border: AppColors.textSecondary,
    text: AppColors.textPrimary,
  );
}
