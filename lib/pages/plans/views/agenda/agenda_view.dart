import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_strings.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/services/ui_clock.dart';
import '../../../../shared/utils/date_utils.dart';
import '../../../../shared/utils/editor_text.dart';
import '../../../../shared/widgets/label_chip.dart';
import '../../../../shared/widgets/swipe_reveal_actions.dart';
import '../../../occurrence/occurrence_navigation.dart';
import '../../controllers/plans_controller.dart';
import 'agenda_overdue_section.dart';
import 'agenda_task_row.dart';

/// Agenda view with a pinned overdue section at the top and a
/// bi-directional scrollable day list centred on
/// [PlansController.agendaCenterDate].
///
/// Uses [CustomScrollView] with a `center` key so that the first listed
/// day on or after the centre sits at scroll offset 0. Scrolling up
/// reveals prior days, scrolling down loads future days — both lazily.
class AgendaView extends StatefulWidget {
  const AgendaView({
    required this.controller,
    required this.repository,
    super.key,
  });

  final PlansController controller;
  final DocketRepository repository;

  @override
  State<AgendaView> createState() => _AgendaViewState();
}

class _AgendaViewState extends State<AgendaView> {
  late final UIClock _clock;
  final _scrollController = ScrollController();
  bool _ensureScrollablePending = false;

  /// The key that marks the forward sliver as the scroll anchor.
  final _forwardListKey = UniqueKey();

  /// How near either end, in logical pixels, a scroll loads the next page.
  static const _loadThreshold = 200.0;

  @override
  void initState() {
    super.initState();
    _clock = context.read<UIClock>();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;

    if (pos.pixels - pos.minScrollExtent < _loadThreshold) {
      widget.controller.loadEarlierAgendaDays();
    }

    if (pos.maxScrollExtent - pos.pixels < _loadThreshold) {
      widget.controller.loadLaterAgendaDays();
    }
  }

  void _ensureScrollable() {
    if (_ensureScrollablePending) return;
    _ensureScrollablePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureScrollablePending = false;
      if (!_scrollController.hasClients) return;
      if (widget.controller.agendaLoading) return;
      final pos = _scrollController.position;
      if (pos.maxScrollExtent <= 0 && widget.controller.agendaDays.isNotEmpty) {
        widget.controller.loadLaterAgendaDays();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.controller.filteredAgendaDays;
    final centerDate = widget.controller.agendaCenterDate;

    final allDates = days.keys.toList()..sort();
    final forwardDates = allDates
        .where((d) => !d.isBefore(centerDate))
        .toList();
    final backwardDates = allDates.where((d) => d.isBefore(centerDate)).toList()
      ..sort((a, b) => b.compareTo(a));

    return Column(
      children: [
        // The section follows the minute: a timed task falls due while the list
        // is on screen.
        ValueListenableBuilder<DateTime>(
          valueListenable: _clock.minute,
          builder: (_, now, _) {
            final overdue = [
              for (final t in widget.controller.overdueCandidates)
                if (t.isOverdue(now)) t,
            ];
            if (overdue.isEmpty) return const SizedBox.shrink();
            return AgendaOverdueSection(
              tasks: overdue,
              repository: widget.repository,
              onViewDay: (date) => widget.controller.loadAgendaCenteredOn(date),
            );
          },
        ),

        Expanded(
          child: Stack(
            children: [
              // The "Today" header follows the day.
              ValueListenableBuilder<DateTime>(
                valueListenable: _clock.day,
                builder: (_, today, _) =>
                    _buildScrollView(days, forwardDates, backwardDates, today),
              ),
              Positioned(
                left: UIConstants.fabInset,
                bottom: UIConstants.fabInset,
                child: FloatingActionButton(
                  heroTag: 'jumpToToday',
                  backgroundColor: AppColors.accentPrimary,
                  foregroundColor: AppColors.onAccent,
                  onPressed: () {
                    widget.controller.loadAgendaCenteredOn(_clock.day.value);
                  },
                  child: const Icon(Icons.today, size: UIConstants.iconSizeL),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildScrollView(
    Map<DateTime, DayData> days,
    List<DateTime> forwardDates,
    List<DateTime> backwardDates,
    DateTime today,
  ) {
    if (forwardDates.isEmpty &&
        backwardDates.isEmpty &&
        widget.controller.agendaLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.accentPrimary),
      );
    }

    if (forwardDates.isEmpty && backwardDates.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.calendar_today_outlined,
              size: UIConstants.iconSizeEmptyState,
              color: AppColors.textSecondary.withValues(
                alpha: UIConstants.opacityMedium,
              ),
            ),
            const SizedBox(height: UIConstants.spacingM),
            Text(
              widget.controller.narrowedEmptyMessage ??
                  (widget.controller.hideCompletedInPlans
                      ? 'No pending items'
                      : 'Nothing scheduled yet'),
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: UIConstants.fontSizeBodyLarge,
              ),
            ),
          ],
        ),
      );
    }

    _ensureScrollable();

    // One swipe scope for the whole scroll view: swiping a task row open
    // closes any other open row in it, one row open at a time as on iOS.
    return SwipeAutoCloseScope(
      child: CustomScrollView(
        controller: _scrollController,
        center: _forwardListKey,
        slivers: [
          SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
              if (index >= backwardDates.length) return null;
              final date = backwardDates[index];
              return _AgendaDaySection(
                date: date,
                today: today,
                dayData: days[date]!,
                repository: widget.repository,
              );
            }, childCount: backwardDates.length),
          ),

          SliverList(
            key: _forwardListKey,
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                if (index >= forwardDates.length) {
                  if (widget.controller.agendaLoading) {
                    return const Padding(
                      padding: EdgeInsets.all(UIConstants.spacingL),
                      child: Center(
                        child: SizedBox(
                          width: UIConstants.iconSizeL,
                          height: UIConstants.iconSizeL,
                          child: CircularProgressIndicator(
                            strokeWidth: UIConstants.progressStrokeWidth,
                            color: AppColors.accentPrimary,
                          ),
                        ),
                      ),
                    );
                  }
                  return null;
                }
                final date = forwardDates[index];
                return _AgendaDaySection(
                  date: date,
                  today: today,
                  dayData: days[date]!,
                  repository: widget.repository,
                );
              },
              childCount:
                  forwardDates.length +
                  (widget.controller.agendaLoading ? 1 : 0),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Day section ─────────────────────────────────────────────────────────────

class _AgendaDaySection extends StatelessWidget {
  const _AgendaDaySection({
    required this.date,
    required this.today,
    required this.dayData,
    required this.repository,
  });

  final DateTime date;
  final DateTime today;
  final DayData dayData;
  final DocketRepository repository;

  bool get _isToday => AppDateUtils.isSameDay(date, today);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: UIConstants.spacingM,
            vertical: UIConstants.spacingS,
          ),
          color: _isToday
              ? AppColors.accentPrimary.withValues(
                  alpha: UIConstants.opacityFaint,
                )
              : AppColors.backgroundPrimary,
          child: Row(
            children: [
              Text(
                _isToday ? AppStrings.today : AppDateUtils.formatFullDate(date),
                style: TextStyle(
                  fontSize: UIConstants.fontSizeBody,
                  fontWeight: FontWeight.w700,
                  color: _isToday
                      ? AppColors.accentPrimary
                      : AppColors.textPrimary,
                ),
              ),
              if (_isToday) ...[
                const SizedBox(width: UIConstants.spacingS),
                Text(
                  AppDateUtils.formatFullDate(date),
                  style: const TextStyle(
                    fontSize: UIConstants.fontSizeSmall,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        const Divider(
          height: UIConstants.dividerHeightTight,
          color: AppColors.borderSubtle,
        ),

        ...dayData.inAgendaOrder.map(
          (o) => switch (o) {
            EventOccurrence e => _AgendaEventRow(
              key: ValueKey(e.identity.key),
              resolved: e,
              date: date,
              repository: repository,
            ),
            TaskOccurrence t => AgendaTaskRow(
              key: ValueKey(t.identity.key),
              occurrence: t,
              repository: repository,
            ),
          },
        ),

        const SizedBox(height: UIConstants.spacingXS),
      ],
    );
  }
}

// ── Event row ───────────────────────────────────────────────────────────────

class _AgendaEventRow extends StatelessWidget {
  const _AgendaEventRow({
    required this.resolved,
    required this.date,
    required this.repository,
    super.key,
  });

  final EventOccurrence resolved;
  final DateTime date;
  final DocketRepository repository;

  @override
  Widget build(BuildContext context) {
    final label = resolved.labelId != null
        ? repository.getLabel(resolved.labelId!)
        : null;
    final borderColor = AppColors.eventColor(
      label?.color,
      isCancelled: resolved.isCancelled,
    );

    return InkWell(
      onTap: () => OccurrenceNavigation.openEvent(
        context,
        occurrence: resolved,
        repository: repository,
      ),
      child: Container(
        margin: const EdgeInsets.symmetric(
          horizontal: UIConstants.spacingM,
          vertical: UIConstants.agendaRowMarginVertical,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: UIConstants.spacingSM,
          vertical: UIConstants.spacingS,
        ),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: borderColor,
              width: UIConstants.edgeBarWidth,
            ),
          ),
          color: borderColor.withValues(alpha: UIConstants.opacityHairline),
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(UIConstants.radiusTile),
            bottomRight: Radius.circular(UIConstants.radiusTile),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: UIConstants.clockLabelWidth,
              child: Text(
                EditorText.describeTiming(
                  resolved.placement.timing,
                  withDays: false,
                ),
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeXS,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: UIConstants.spacingS),
            Expanded(
              child: Text(
                resolved.displayTitle(date),
                style: AppTypography.title(
                  fontSize: UIConstants.fontSizeBody,
                  fontWeight: FontWeight.w500,
                  struck: resolved.isCancelled,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (label != null)
              Padding(
                padding: const EdgeInsets.only(left: UIConstants.iconTextGap),
                child: LabelDot(color: label.color),
              ),
          ],
        ),
      ),
    );
  }
}
