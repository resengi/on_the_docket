import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/event_definition.dart';
import '../../../../data/models/task_definition.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../editor/definition_editor_page.dart';
import '../../controllers/plans_controller.dart';
import '../../widgets/event_card.dart';
import '../../widgets/task_card.dart';

/// List view showing definitions in collapsible sections: Upcoming Events,
/// Recurring Tasks and One-Off Tasks; Prior Events and Ended Recurring Tasks
/// unless completed items are hidden (the default, lifted by a search); and,
/// always, Archived Tasks and Archived Events.
class PlansListView extends StatelessWidget {
  const PlansListView({
    required this.controller,
    required this.repository,
    required this.onDeleteTask,
    required this.onDeleteEvent,
    super.key,
  });

  final PlansController controller;
  final DocketRepository repository;
  final void Function(TaskDefinition task) onDeleteTask;
  final void Function(EventDefinition event) onDeleteEvent;

  @override
  Widget build(BuildContext context) {
    final (upcoming: upcomingEvents, prior: priorEvents) = controller
        .partitionEvents();
    final (active: recurring, ended: endedRecurring) = controller
        .partitionRecurringTasks();
    final oneOff = controller.filteredOneOffTasks;
    final archivedTasks = controller.archivedTasks;
    final archivedEvents = controller.archivedEvents;
    final hideCompleted = controller.hidesCompleted;

    final isEmpty =
        upcomingEvents.isEmpty &&
        priorEvents.isEmpty &&
        recurring.isEmpty &&
        endedRecurring.isEmpty &&
        oneOff.isEmpty &&
        archivedTasks.isEmpty &&
        archivedEvents.isEmpty;

    if (isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.list_alt,
              size: UIConstants.iconSizeEmptyState,
              color: AppColors.textSecondary.withValues(
                alpha: UIConstants.opacityMedium,
              ),
            ),
            const SizedBox(height: UIConstants.spacingM),
            Text(
              controller.narrowedEmptyMessage ?? 'No tasks or events yet',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: UIConstants.fontSizeBodyLarge,
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      children: [
        // Upcoming events section.
        if (upcomingEvents.isNotEmpty)
          _CollapsibleSection(
            title: 'Upcoming Events',
            icon: Icons.event,
            children: upcomingEvents.map(
              (event) => EventCard(
                event: event,
                repository: repository,
                today: controller.today,
                occurrence: controller.getOneOffEventOccurrence(event),
                onTap: () => _editEvent(context, event),
                onDelete: () => onDeleteEvent(event),
              ),
            ),
          ),

        // Prior events section (hidden by default).
        if (priorEvents.isNotEmpty && !hideCompleted)
          _CollapsibleSection(
            title: 'Prior Events',
            icon: Icons.history,
            inactive: true,
            children: priorEvents.map(
              (event) => EventCard(
                event: event,
                repository: repository,
                today: controller.today,
                occurrence: controller.getOneOffEventOccurrence(event),
                onTap: () => _editEvent(context, event),
                onDelete: () => onDeleteEvent(event),
              ),
            ),
          ),

        // Recurring tasks section.
        if (recurring.isNotEmpty)
          _CollapsibleSection(
            title: AppStrings.recurringTasks,
            icon: Icons.repeat,
            children: recurring.map(
              (task) => TaskCard(
                task: task,
                repository: repository,
                today: controller.today,
                onTap: () => _editTask(context, task),
                onDelete: () => onDeleteTask(task),
              ),
            ),
          ),

        // Ended recurring tasks section (hidden by default, mirroring
        // Prior Events).
        if (endedRecurring.isNotEmpty && !hideCompleted)
          _CollapsibleSection(
            title: 'Ended Recurring Tasks',
            icon: Icons.event_repeat,
            inactive: true,
            children: endedRecurring.map(
              (task) => TaskCard(
                task: task,
                repository: repository,
                today: controller.today,
                onTap: () => _editTask(context, task),
                onDelete: () => onDeleteTask(task),
              ),
            ),
          ),

        // One-off tasks section.
        if (oneOff.isNotEmpty)
          _CollapsibleSection(
            title: AppStrings.oneOffTasks,
            icon: Icons.check_circle_outline,
            children: oneOff.map(
              (task) => TaskCard(
                task: task,
                repository: repository,
                today: controller.today,
                occurrence: controller.getOneOffTaskOccurrence(task),
                onTap: () => _editTask(context, task),
                onDelete: () => onDeleteTask(task),
              ),
            ),
          ),

        // Archived sections: always listed, collapsed.
        if (archivedTasks.isNotEmpty)
          _CollapsibleSection(
            title: 'Archived Tasks',
            icon: Icons.archive_outlined,
            inactive: true,
            children: archivedTasks.map(
              (task) => TaskCard(
                task: task,
                repository: repository,
                today: controller.today,
                convertedTo: controller.convertedTo(task.id),
                onTap: () => _editTask(context, task),
                onDelete: () => onDeleteTask(task),
              ),
            ),
          ),
        if (archivedEvents.isNotEmpty)
          _CollapsibleSection(
            title: 'Archived Events',
            icon: Icons.archive_outlined,
            inactive: true,
            children: archivedEvents.map(
              (event) => EventCard(
                event: event,
                repository: repository,
                today: controller.today,
                convertedTo: controller.convertedTo(event.id),
                onTap: () => _editEvent(context, event),
                onDelete: () => onDeleteEvent(event),
              ),
            ),
          ),

        const SizedBox(height: UIConstants.listBottomClearance),
      ],
    );
  }

  void _editEvent(BuildContext context, EventDefinition event) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            EventEditorPage(repository: repository, existingEvent: event),
      ),
    );
  }

  void _editTask(BuildContext context, TaskDefinition task) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TaskEditorPage(repository: repository, existingTask: task),
      ),
    );
  }
}

// ── Section header ───────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.icon,
    required this.expanded,
    required this.onToggle,
  });

  final String title;
  final IconData icon;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: UIConstants.spacingS,
          vertical: UIConstants.spacingSM,
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: UIConstants.iconSizeM,
              color: AppColors.textSecondary,
            ),
            const SizedBox(width: UIConstants.spacingS),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeCompact,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            Icon(
              expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
              size: UIConstants.iconSizeAction,
              color: AppColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Collapsible section ─────────────────────────────────────────────────────

class _CollapsibleSection extends StatefulWidget {
  /// Keyed by its title: a section keeps its own open state when a section
  /// before it comes or goes.
  _CollapsibleSection({
    required this.title,
    required this.icon,
    required this.children,
    this.inactive = false,
  }) : super(key: ValueKey(title));

  /// The section's name; its header adds the count.
  final String title;
  final IconData icon;
  final Iterable<Widget> children;

  /// A section of items that are past, ended or archived: collapsed at first,
  /// its cards greyed.
  final bool inactive;

  @override
  State<_CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<_CollapsibleSection> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = !widget.inactive;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          title: '${widget.title} (${widget.children.length})',
          icon: widget.icon,
          expanded: _expanded,
          onToggle: () => setState(() => _expanded = !_expanded),
        ),
        if (_expanded)
          for (final card in widget.children)
            Padding(
              padding: const EdgeInsets.only(
                bottom: UIConstants.spacingS,
                left: UIConstants.spacingXS,
                right: UIConstants.spacingXS,
              ),
              child: widget.inactive
                  ? Opacity(
                      opacity: UIConstants.opacityInactiveSection,
                      child: card,
                    )
                  : card,
            ),
      ],
    );
  }
}
