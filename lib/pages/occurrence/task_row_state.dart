import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/scaled_layout.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/occurrence.dart';
import '../../data/models/occurrence_records.dart';
import '../../data/repositories/docket_repository.dart';
import '../../shared/services/task_action_handler.dart';
import '../../shared/services/ui_clock.dart';
import '../../shared/services/undo_service.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/utils/editor_messages.dart';
import '../../shared/utils/task_status_utils.dart';
import '../../shared/widgets/skip_trash_buttons.dart';
import 'occurrence_navigation.dart';

/// A task row's state (the day popup's, the Agenda's): the facts handler,
/// made again for each new occurrence value, the inline note draft, which a
/// new value, a cancel or a written save resets to the stored note, and the
/// two controls both rows draw alike, the status square and the swipe's
/// buttons.
abstract class TaskRowState<W extends StatefulWidget> extends State<W> {
  TaskOccurrence get occurrence;
  DocketRepository get repository;

  late final UIClock clock;
  late TaskActionHandler handler;
  final noteController = TextEditingController();
  bool editingNote = false;

  @override
  void initState() {
    super.initState();
    clock = context.read<UIClock>();
    _newHandler();
  }

  @override
  void didUpdateWidget(W oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (handler.occurrence != occurrence) {
      _newHandler();
      editingNote = false;
    }
  }

  @override
  void dispose() {
    noteController.dispose();
    super.dispose();
  }

  void _newHandler() {
    handler = TaskActionHandler(
      occurrence: occurrence,
      repository: repository,
      onChanged: () {
        if (mounted) setState(() {});
      },
      onRefused: () => EditorMessages.refuseLocked(context, occurrence),
    );
    handler.syncNoteController(noteController);
  }

  /// Leaves the note editor with the draft discarded.
  void closeNote() {
    handler.syncNoteController(noteController);
    setState(() => editingNote = false);
  }

  /// Writes the draft (blank clears the note) and leaves the editor; a
  /// refused write keeps the draft open.
  Future<void> saveNote() async {
    if (await handler.saveNote(noteController.text) && mounted) {
      closeNote();
    }
  }

  /// "Completed On: Oct 22", with the clock for a timed task; null unless the
  /// task is completed.
  String? get completedOnText {
    final local = handler.completedLocal;
    if (!handler.isCompleted || local == null) {
      return null;
    }
    final day = AppDateUtils.formatShortDate(local.day);
    final when = handler.completionIsTimed
        ? '$day ${AppDateUtils.formatTime(local.minutes)}'
        : day;
    return '${AppStrings.completedOn}: $when';
  }

  /// The status square: a tap completes the task or takes it back; its colour
  /// follows [now], the minute shown. A cancelled occurrence has nothing to
  /// tick, and its space stays so the title keeps its column.
  Widget statusSquare(DateTime now) {
    final layout = ScaledLayout.of(context);
    if (occurrence.isCancelled) {
      return SizedBox(
        width: layout.statusSquareExtent(UIConstants.taskStatusSquareSize),
      );
    }
    return HandDrawnStatusSquare(
      color: TaskStatusColor.of(
        handler.status,
        isOverdue: handler.isOverdue(now),
      ),
      isFilled: handler.status != TaskStatus.pending,
      indicator: switch (handler.status) {
        TaskStatus.completed => StatusIndicator.check,
        TaskStatus.skipped => StatusIndicator.dash,
        TaskStatus.pending => StatusIndicator.none,
      },
      size: UIConstants.taskStatusSquareSize,
      scaleFactor: layout.factor,
      seed: occurrence.identity.key.hashCode,
      onTap: handler.isActioned ? handler.uncomplete : handler.complete,
    );
  }

  /// The buttons a swipe reveals, skip and trash (a cancel, with its undo),
  /// centred on one row of [height] so they overlay the title's first row.
  Widget swipeButtons(double height) => SizedBox(
    height: height,
    child: Center(
      child: SkipTrashButtons(
        onSkip: handler.skip,
        onTrash: () => OccurrenceNavigation.cancelOccurrence(
          context,
          occurrence: occurrence,
          repository: repository,
          undoService: context.read<UndoService>(),
        ),
      ),
    ),
  );
}
