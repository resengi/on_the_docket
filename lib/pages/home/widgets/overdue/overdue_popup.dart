import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/services/ui_clock.dart';
import '../../../../shared/widgets/load_failure.dart';
import '../../../../shared/widgets/swipe_reveal_actions.dart';
import 'overdue_task_row.dart';

/// Modal dialog listing overdue tasks grouped by overdue date.
///
/// Each day group has a header with the date and a single "View Day" action.
/// Returns a [DateTime] via [Navigator.pop] when the user taps "View Day", so
/// the caller (home page) can navigate the calendar and open the day popup from
/// the correct cell. The list follows the repository's change stream: a
/// cancelled row leaves, and its Undo brings it back.
class OverduePopup extends StatefulWidget {
  const OverduePopup({required this.repository, super.key});

  final DocketRepository repository;

  @override
  State<OverduePopup> createState() => _OverduePopupState();
}

class _OverduePopupState extends State<OverduePopup> {
  late final UIClock _clock;
  late final StreamSubscription<DataChangeEvent> _dataChanges;

  /// The overdue candidates (see [DocketRepository.overdueCandidates]);
  /// the rows shown are the ones overdue at the current minute.
  List<TaskOccurrence>? _candidates;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _clock = context.read<UIClock>();
    _dataChanges = widget.repository.dataChangedStream.listen((_) => _load());
    _load();
  }

  @override
  void dispose() {
    _dataChanges.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final tasks = await widget.repository.overdueCandidates(
        _clock.minute.value,
      );
      if (mounted) {
        setState(() {
          _candidates = tasks;
          _loadError = null;
        });
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _completeTask(TaskOccurrence info) async {
    _removeFromList(info);
    await widget.repository.completeTask(info.identity);
  }

  Future<void> _skipTask(TaskOccurrence info) async {
    _removeFromList(info);
    await widget.repository.skipTask(info.identity);
  }

  /// Optimistically removes a task; the groups follow at the next build,
  /// an emptied group collapsing with it.
  void _removeFromList(TaskOccurrence info) {
    if (_candidates == null) return;
    setState(() {
      _candidates = _candidates!
          .where((t) => t.identity != info.identity)
          .toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(
        horizontal: UIConstants.spacingXXL,
        vertical: UIConstants.spacingHuge,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxHeight: UIConstants.overduePopupMaxHeight,
          maxWidth: UIConstants.overduePopupMaxWidth,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header.
            Padding(
              padding: const EdgeInsets.fromLTRB(
                UIConstants.spacingXL,
                UIConstants.spacingL,
                UIConstants.spacingS,
                0,
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    color: AppColors.overdue,
                    size: UIConstants.iconSizeToolbar,
                  ),
                  const SizedBox(width: UIConstants.spacingS),
                  const Expanded(
                    child: Text(
                      AppStrings.overdueTasks,
                      style: TextStyle(
                        fontSize: UIConstants.fontSizeTitle,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: UIConstants.iconSizeL),
                    onPressed: () => Navigator.of(context).pop(),
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
            const Divider(),

            // Content: the rows overdue at the current minute, so a timed task
            // falling due while the popup is open joins them.
            Flexible(
              child: ValueListenableBuilder<DateTime>(
                valueListenable: _clock.minute,
                builder: (_, now, _) => _buildContent(now),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(DateTime now) {
    final candidates = _candidates;
    final groups = candidates == null
        ? null
        : groupOverdueTasks([
            for (final t in candidates)
              if (t.isOverdue(now)) t,
          ]);
    return _loadError != null
        ? Padding(
            padding: const EdgeInsets.all(UIConstants.spacingXXXL),
            child: LoadFailure(what: 'overdue tasks', onRetry: _load),
          )
        : groups == null
        ? const Padding(
            padding: EdgeInsets.all(UIConstants.spacingXXXL),
            child: Center(
              child: CircularProgressIndicator(color: AppColors.accentPrimary),
            ),
          )
        : groups.isEmpty
        ? const Padding(
            padding: EdgeInsets.all(UIConstants.spacingXXXL),
            child: Center(
              child: Text(
                'All caught up!',
                style: TextStyle(
                  fontSize: UIConstants.fontSizeBodyLarge,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          )
        : SwipeAutoCloseScope(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(
                horizontal: UIConstants.spacingL,
                vertical: UIConstants.spacingS,
              ),
              itemCount: groups.length,
              itemBuilder: (context, index) => OverdueDayGroup(
                group: groups[index],
                repository: widget.repository,
                onViewDay: (day) => Navigator.of(context).pop(day),
                onComplete: _completeTask,
                onSkip: _skipTask,
              ),
            ),
          );
  }
}
