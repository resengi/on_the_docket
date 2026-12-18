import 'dart:async';

import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/event_definition.dart';
import '../../data/models/task_definition.dart';
import '../../data/models/task_label.dart';
import '../../data/models/user_settings.dart';
import '../../data/repositories/docket_repository.dart';
import '../../providers/settings_provider.dart';
import '../../shared/services/ui_clock.dart';
import '../../shared/services/undo_service.dart';
import '../../shared/utils/keyboard_utils.dart';
import '../../shared/widgets/autosuggest_text_field.dart';
import '../../shared/widgets/label_chip.dart';
import '../../shared/widgets/load_failure.dart';
import '../editor/definition_editor_page.dart';
import '../labels/labels_page.dart';
import '../occurrence/occurrence_navigation.dart';
import 'controllers/label_filter.dart';
import 'controllers/plans_controller.dart';
import 'views/agenda/agenda_view.dart';
import 'views/plans_list/plans_list_view.dart';

class PlansPage extends StatefulWidget {
  const PlansPage({
    required this.repository,
    required this.activeTabNotifier,
    required this.tabIndex,
    super.key,
  });

  final DocketRepository repository;
  final ValueNotifier<int> activeTabNotifier;
  final int tabIndex;

  @override
  State<PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<PlansPage> {
  late final PlansController _controller;
  final _searchController = TextEditingController();
  late final _undoService = context.read<UndoService>();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchText);
    _controller = PlansController(
      repository: widget.repository,
      clock: context.read<UIClock>(),
      settings: context.read<SettingsProvider>(),
      activeTabNotifier: widget.activeTabNotifier,
      tabIndex: widget.tabIndex,
    )..addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onControllerChanged)
      ..dispose();
    _searchController.removeListener(_onSearchText);
    _searchController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onSearchText() => _onSearchChanged(_searchController.text);

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(AnimationConstants.searchDebounce, () {
      _controller.searchQuery = value;
    });
  }

  void _showAddSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(
                Icons.event_outlined,
                color: AppColors.accentPrimary,
              ),
              title: const Text(AppStrings.addEvent),
              onTap: () {
                Navigator.pop(context);
                _addEvent();
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.check_box_outlined,
                color: AppColors.accentPrimary,
              ),
              title: const Text(AppStrings.addTask),
              onTap: () {
                Navigator.pop(context);
                _addTask();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addEvent() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EventEditorPage(repository: widget.repository),
      ),
    );
  }

  Future<void> _addTask() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaskEditorPage(repository: widget.repository),
      ),
    );
  }

  Future<void> _openLabels() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => LabelsPage(repository: widget.repository),
    ),
  );

  Future<void> _deleteTask(TaskDefinition task) =>
      OccurrenceNavigation.deleteDefinition(
        context,
        repository: widget.repository,
        definition: task,
        undoService: _undoService,
      );

  Future<void> _deleteEvent(EventDefinition event) =>
      OccurrenceNavigation.deleteDefinition(
        context,
        repository: widget.repository,
        definition: event,
        undoService: _undoService,
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      floatingActionButton: FloatingActionButton(
        heroTag: 'addTaskFab',
        onPressed: _showAddSheet,
        backgroundColor: AppColors.accentPrimary,
        child: const Icon(Icons.add, color: AppColors.onAccent),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: UIConstants.spacingM),
          child: Column(
            children: [
              const SizedBox(height: UIConstants.spacingM),
              // Mode toggle + hide-completed filter.
              Row(
                children: [
                  Expanded(
                    child: _HandDrawnTabToggle(
                      selectedMode: _controller.mode,
                      onChanged: (mode) => _controller.mode = mode,
                    ),
                  ),
                  const SizedBox(width: UIConstants.spacingS),
                  _FramedIconButton(
                    icon: _controller.hideCompletedInPlans
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    tooltip: _controller.hideCompletedInPlans
                        ? 'Show completed'
                        : 'Hide completed',
                    selected: _controller.hideCompletedInPlans,
                    seed: 42,
                    onTap: _controller.toggleHideCompleted,
                  ),
                ],
              ),
              const SizedBox(height: UIConstants.spacingM),

              Row(
                children: [
                  Expanded(
                    child: TapRegion(
                      onTapOutside: KeyboardUtils.dismissOnTapOutside,
                      child: AutosuggestTextField(
                        controller: _searchController,
                        names: _controller.searchSuggestions,
                        hintText: 'Search...',
                        seed: 300,
                      ),
                    ),
                  ),
                  if (_searchController.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        size: UIConstants.iconSizeAction,
                      ),
                      onPressed: () {
                        _searchController.clear();
                        _controller.searchQuery = '';
                      },
                    ),
                  if (_controller.mode == PlansViewMode.list)
                    PopupMenuButton<PlansSort>(
                      tooltip: 'Sort',
                      icon: const Icon(
                        Icons.sort,
                        size: UIConstants.iconSizeToolbar,
                        color: AppColors.textSecondary,
                      ),
                      initialValue: _controller.sort,
                      onSelected: (mode) => _controller.sort = mode,
                      itemBuilder: (_) => [
                        for (final (mode, label) in const [
                          (PlansSort.nextUp, 'Next up'),
                          (PlansSort.latestFirst, 'Latest first'),
                          (PlansSort.nameAsc, 'Name A to Z'),
                          (PlansSort.nameDesc, 'Name Z to A'),
                        ])
                          CheckedPopupMenuItem<PlansSort>(
                            value: mode,
                            checked: mode == _controller.sort,
                            child: Text(label),
                          ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: UIConstants.spacingS),

              _LabelBar(
                labels: _controller.labels,
                filter: _controller.labelFilter,
                onToggle: _controller.toggleLabel,
                onToggleNoLabel: _controller.toggleNoLabel,
                onToggleAll: _controller.toggleAllLabels,
                onOpenLabels: _openLabels,
              ),
              const SizedBox(height: UIConstants.spacingS),

              Expanded(
                child: _controller.loadError != null
                    ? LoadFailure(what: 'tasks', onRetry: _controller.reload)
                    : _controller.mode == PlansViewMode.agenda
                    ? AgendaView(
                        controller: _controller,
                        repository: widget.repository,
                      )
                    : PlansListView(
                        controller: _controller,
                        repository: widget.repository,
                        onDeleteTask: _deleteTask,
                        onDeleteEvent: _deleteEvent,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Label bar ───────────────────────────────────────────────────────────────

/// The row under the search field. With labels: the filter chips, scrolling
/// sideways ("All", "No label", then one per label), and at their end a button
/// that opens the Labels page and stays in view. With none there is nothing to
/// filter by: "Add labels", which opens the Labels page.
class _LabelBar extends StatelessWidget {
  const _LabelBar({
    required this.labels,
    required this.filter,
    required this.onToggle,
    required this.onToggleNoLabel,
    required this.onToggleAll,
    required this.onOpenLabels,
  });

  final List<TaskLabel> labels;
  final LabelFilter filter;
  final ValueChanged<String> onToggle;
  final VoidCallback onToggleNoLabel;
  final VoidCallback onToggleAll;
  final VoidCallback onOpenLabels;

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: onOpenLabels,
          style: TextButton.styleFrom(foregroundColor: AppColors.accentPrimary),
          child: const Text('Add labels'),
        ),
      );
    }
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: UIConstants.filterBarHeight,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: UIConstants.chipGap),
                  child: LabelChip(
                    name: AppStrings.all,
                    color: AppColors.textSecondary,
                    isSelected: filter.allOn(labels.map((label) => label.id)),
                    onTap: onToggleAll,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: UIConstants.chipGap),
                  child: LabelChip(
                    name: 'No label',
                    color: AppColors.textSecondary,
                    isSelected: filter.passes(null),
                    onTap: onToggleNoLabel,
                  ),
                ),
                for (final label in labels)
                  Padding(
                    padding: const EdgeInsets.only(right: UIConstants.chipGap),
                    child: LabelChip(
                      name: label.name,
                      color: label.color,
                      isSelected: filter.passes(label.id),
                      onTap: () => onToggle(label.id),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: UIConstants.spacingS),
        _FramedIconButton(
          icon: Icons.edit,
          tooltip: 'Edit labels',
          seed: 43,
          onTap: onOpenLabels,
        ),
      ],
    );
  }
}

// ── Framed icon button ──────────────────────────────────────────────────────

/// A small icon button in the page's hand-drawn frame: the hide-completed
/// toggle, drawn in the accent while [selected], and the way to the Labels
/// page.
class _FramedIconButton extends StatelessWidget {
  const _FramedIconButton({
    required this.icon,
    required this.tooltip,
    required this.seed,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;

  /// The frame's hand-drawn shape; each button has its own.
  final int seed;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: HandDrawnContainer(
          strokeColor: selected
              ? AppColors.accentPrimary
              : AppColors.borderSubtle,
          backgroundColor: selected
              ? AppColors.accentPrimary.withValues(
                  alpha: UIConstants.opacityFaint,
                )
              : AppColors.cardBackground,
          strokeWidth: selected
              ? UIConstants.plansButtonStrokeSelected
              : UIConstants.plansButtonStroke,
          irregularity: UIConstants.plansButtonIrregularity,
          seed: seed,
          padding: const EdgeInsets.all(UIConstants.spacingSM),
          child: Icon(
            icon,
            size: UIConstants.iconSizeAction,
            color: selected ? AppColors.accentPrimary : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ── Hand-drawn tab toggle ───────────────────────────────────────────────────

class _HandDrawnTabToggle extends StatelessWidget {
  const _HandDrawnTabToggle({
    required this.selectedMode,
    required this.onChanged,
  });

  final PlansViewMode selectedMode;
  final ValueChanged<PlansViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _TabItem(
            icon: Icons.calendar_view_day,
            label: 'Agenda',
            isSelected: selectedMode == PlansViewMode.agenda,
            onTap: () => onChanged(PlansViewMode.agenda),
            seed: 10,
          ),
        ),
        const SizedBox(width: UIConstants.spacingSM),
        Expanded(
          child: _TabItem(
            icon: Icons.list_alt,
            label: 'List',
            isSelected: selectedMode == PlansViewMode.list,
            onTap: () => onChanged(PlansViewMode.list),
            seed: 11,
          ),
        ),
      ],
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
    required this.seed,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;
  final int seed;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: HandDrawnContainer(
        strokeColor: isSelected
            ? AppColors.accentPrimary
            : AppColors.borderSubtle,
        backgroundColor: isSelected
            ? AppColors.accentPrimary.withValues(
                alpha: UIConstants.opacityFaint,
              )
            : AppColors.cardBackground,
        strokeWidth: isSelected
            ? UIConstants.plansButtonStrokeSelected
            : UIConstants.plansButtonStroke,
        irregularity: UIConstants.plansButtonIrregularity,
        seed: seed,
        padding: const EdgeInsets.symmetric(
          vertical: UIConstants.spacingM,
          horizontal: UIConstants.spacingS,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: UIConstants.iconSizeAction,
              color: isSelected
                  ? AppColors.accentPrimary
                  : AppColors.textSecondary,
            ),
            const SizedBox(width: UIConstants.spacingS),
            Text(
              label,
              style: TextStyle(
                fontSize: UIConstants.fontSizeBody,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? AppColors.accentPrimary
                    : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
