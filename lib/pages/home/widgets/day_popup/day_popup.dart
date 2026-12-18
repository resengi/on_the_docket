import 'dart:async';

import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/popup_constants.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../providers/settings_provider.dart';
import '../../../../shared/services/ui_clock.dart';
import '../../../../shared/utils/date_utils.dart';
import '../../../../shared/widgets/hand_drawn_action_button.dart';
import '../../../../shared/widgets/load_failure.dart';
import '../../../../shared/widgets/swipe_reveal_actions.dart';
import '../../../editor/definition_editor_page.dart';
import 'day_notes_section.dart';
import 'day_popup_timeline_panel.dart';
import 'tasks_section.dart';

/// The rule under the popup's header, drawn again between its tasks and its
/// events.
const _headingRule = HandDrawnDivider(
  color: AppColors.textSecondary,
  thickness: UIConstants.popupRuleThickness,
  irregularity: UIConstants.popupRuleIrregularity,
);

class DayPopup extends StatefulWidget {
  const DayPopup({required this.date, required this.repository, super.key});

  final DateTime date;
  final DocketRepository repository;

  @override
  State<DayPopup> createState() => _DayPopupState();
}

class _DayPopupState extends State<DayPopup> {
  late final UIClock _clock;
  DayData? _dayData;
  Object? _loadError;
  StreamSubscription<DataChangeEvent>? _subscription;

  @override
  void initState() {
    super.initState();
    _clock = context.read<UIClock>();
    _loadData();
    _subscription = widget.repository.dataChangedStream.listen((event) {
      if (!mounted) return;
      // Only reload if the change could affect this popup's date.
      final dates = event.affectedDates;
      if (dates == null ||
          dates.contains(AppDateUtils.normalizeDate(widget.date))) {
        _loadData();
      }
    });
  }

  Future<void> _loadData() async {
    try {
      final data = await widget.repository.getDayData(widget.date);
      if (mounted) {
        setState(() {
          _dayData = data;
          _loadError = null;
        });
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _addEvent() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            EventEditorPage(date: widget.date, repository: widget.repository),
      ),
    );
  }

  Future<void> _addTask() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaskEditorPage(
          repository: widget.repository,
          initialDueDate: widget.date,
        ),
      ),
    );
  }

  // ── Content ──────────────────────────────────────────────────────────────

  Widget _buildContent(DayData loaded) {
    final dayData = context.watch<SettingsProvider>().showCancelledOccurrences
        ? loaded
        : loaded.withoutCancelled;
    final hasTasks = dayData.tasks.isNotEmpty;

    // Single auto-close scope for the whole popup: swiping a row open
    // in either the Recurring or One-Off section closes any open sibling
    // in either section.
    return SwipeAutoCloseScope(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Tasks ──────────────────────────────────────────────────────
            if (dayData.recurringTasks.isNotEmpty)
              TasksSection(
                title: AppStrings.recurringTasks,
                tasks: dayData.recurringTasks,
                repository: widget.repository,
              ),
            if (dayData.oneOffTasks.isNotEmpty) ...[
              if (dayData.recurringTasks.isNotEmpty)
                const SizedBox(height: UIConstants.spacingS),
              TasksSection(
                title: AppStrings.oneOffTasks,
                tasks: dayData.oneOffTasks,
                repository: widget.repository,
              ),
            ],
            if (hasTasks) ...[
              const SizedBox(height: UIConstants.spacingM),
              _headingRule,
              const SizedBox(height: UIConstants.spacingL),
            ],

            // ── Events panel ──────────────────────────────────────────────
            DayPopupTimelinePanel(
              events: dayData.events,
              tasks: dayData.tasks,
              repository: widget.repository,
              date: widget.date,
              clock: _clock,
            ),
            const SizedBox(height: UIConstants.spacingM),

            // ── Notes ─────────────────────────────────────────────────────
            DayNotesSection(
              notes: dayData.notes,
              date: widget.date,
              repository: widget.repository,
            ),
            const SizedBox(height: UIConstants.spacingL),
          ],
        ),
      ),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final dayData = _dayData;

    return Padding(
      padding: const EdgeInsets.all(PopupConstants.popupPadding),
      child: Column(
        children: [
          // ── Header ────────────────────────────────────────────────────
          Row(
            children: [
              // "Today" follows the day: the popup may stay open past midnight.
              Expanded(
                child: ValueListenableBuilder<DateTime>(
                  valueListenable: _clock.day,
                  builder: (_, today, _) {
                    final isToday = AppDateUtils.isSameDay(widget.date, today);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isToday
                              ? AppStrings.today
                              : AppDateUtils.formatFullDate(widget.date),
                          style: AppTypography.of(context).displayMedium,
                        ),
                        if (isToday)
                          Text(
                            AppDateUtils.formatFullDate(widget.date),
                            style: const TextStyle(
                              fontSize: UIConstants.fontSizeCompact,
                              color: AppColors.textSecondary,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: UIConstants.iconSizeL),
                onPressed: () => Navigator.of(context).pop(),
                color: AppColors.textSecondary,
              ),
            ],
          ),
          const SizedBox(height: UIConstants.spacingS),
          _headingRule,
          const SizedBox(height: UIConstants.popupHeaderRuleGap),

          // ── Content ───────────────────────────────────────────────────
          Expanded(
            child: _loadError != null
                ? LoadFailure(what: 'this day', onRetry: _loadData)
                : dayData == null
                ? const Center(
                    child: CircularProgressIndicator(
                      color: AppColors.accentPrimary,
                    ),
                  )
                : _buildContent(dayData),
          ),

          // ── Footer ────────────────────────────────────────────────────
          const HandDrawnDivider(
            color: AppColors.borderSubtle,
            thickness: UIConstants.dividerThicknessThin,
          ),
          const SizedBox(height: UIConstants.spacingSM),
          Row(
            children: [
              Expanded(
                child: HandDrawnActionButton(
                  icon: Icons.event_outlined,
                  label: AppStrings.addEvent,
                  onTap: _addEvent,
                ),
              ),
              const SizedBox(width: UIConstants.spacingM),
              Expanded(
                child: HandDrawnActionButton(
                  icon: Icons.check_box_outlined,
                  label: AppStrings.addTask,
                  onTap: _addTask,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
