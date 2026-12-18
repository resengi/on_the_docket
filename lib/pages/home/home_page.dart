import 'dart:async';

import 'package:flip_calendar/flip_calendar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/repositories/docket_repository.dart';
import '../../providers/settings_provider.dart';
import '../../shared/services/ui_clock.dart';
import '../../shared/utils/date_utils.dart';
import '../../shared/widgets/load_failure.dart';
import 'widgets/calendar_day/docket_calendar_day_cell.dart';
import 'widgets/calendar_header/calendar_header.dart';
import 'widgets/day_popup/day_popup_route.dart';
import 'widgets/overdue/overdue_popup.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    required this.repository,
    required this.activeTabNotifier,
    required this.tabIndex,
    required this.openDayRequest,
    super.key,
  });

  final DocketRepository repository;
  final ValueNotifier<int> activeTabNotifier;

  /// Set (by the notification tap handler) to the day whose popup
  /// should open from its calendar cell.
  final ValueNotifier<DateTime?> openDayRequest;
  final int tabIndex;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final UIClock _clock;
  late final SettingsProvider _settingsProvider;
  late final CalendarController _calendarController;
  StreamSubscription<DataChangeEvent>? _dataSubscription;
  DateTime? _lastLoadedMonth;
  int _overdueCount = 0;
  bool _dirty = false;

  /// The failure of a read (a month's summaries, the overdue count), shown in
  /// place of the calendar with a retry.
  Object? _loadError;

  /// Guards [_navigateToMonth] against overlapping navigations during
  /// its load window, which precedes the request and so is not covered
  /// by the controller's busy state.
  bool _navigating = false;

  /// Month whose ±1 reload is deferred while the calendar is busy.
  /// Last write wins; flushed by [_flushDeferredLoads].
  DateTime? _pendingMonthLoad;

  /// Set when a data change that affects the overdue count arrives
  /// while the calendar is busy; the recount runs at flush.
  bool _pendingOverdueReload = false;

  /// When set, the next build of the matching cell of the month on
  /// screen will open the day popup from that cell's position. Cleared
  /// after use.
  DateTime? _pendingDayPopupDate;

  bool get _isActive => widget.activeTabNotifier.value == widget.tabIndex;

  @override
  void initState() {
    super.initState();
    _clock = context.read<UIClock>();
    _settingsProvider = context.read<SettingsProvider>();
    final settings = _settingsProvider.settings;
    _calendarController = CalendarController(
      clock: _clock.minute,
      animationsEnabled: settings.animationsEnabled,
      maxAnimatedMonthJump: settings.maxAnimatedMonths,
    );
    _lastLoadedMonth = _calendarController.currentMonth;
    _calendarController.addListener(_onCalendarChanged);
    _settingsProvider.addListener(_onSettingsChanged);
    _clock.minute.addListener(_onMinute);
    widget.activeTabNotifier.addListener(_onTabChanged);
    widget.openDayRequest.addListener(_onOpenDayRequest);
    // A request set before this listener existed (a cold-start
    // notification tap) fires no notification — check the current
    // value once after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onOpenDayRequest();
    });

    _dataSubscription = widget.repository.dataChangedStream.listen((event) {
      if (!mounted) return;

      // A bulk change (an import, a restore, a reset) drops every month's
      // summary; the rebuild runs now, offscreen as the page usually is, so
      // the page sits on the spinner until the reload lands rather than on
      // the summary from before the change.
      if (event.type == DataChangeType.bulk) {
        setState(() {});
      }

      if (_isActive) {
        _reloadData(event);
      } else {
        _dirty = true;
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _requestMonthLoad(_calendarController.currentMonth);
      _loadOverdueCount();
    });
  }

  void _onTabChanged() {
    if (!_isActive || !mounted) return;
    if (_dirty) {
      _dirty = false;
      _requestMonthLoad(_calendarController.currentMonth);
    }
    // The count as of now, after however long the tab was hidden.
    _loadOverdueCount();
  }

  /// The overdue count follows the minute while the page is on screen: a timed
  /// task falls due. In memory while the overdue cache holds.
  void _onMinute() {
    if (_isActive) _loadOverdueCount();
  }

  @override
  void dispose() {
    widget.activeTabNotifier.removeListener(_onTabChanged);
    widget.openDayRequest.removeListener(_onOpenDayRequest);
    _settingsProvider.removeListener(_onSettingsChanged);
    _clock.minute.removeListener(_onMinute);
    _calendarController.removeListener(_onCalendarChanged);
    _calendarController.dispose();
    _dataSubscription?.cancel();
    super.dispose();
  }

  /// The animation settings live on the controller; a change in the
  /// settings is pushed to it, and the controller notifies only when a
  /// value differs.
  void _onSettingsChanged() {
    final settings = _settingsProvider.settings;
    _calendarController
      ..animationsEnabled = settings.animationsEnabled
      ..maxAnimatedMonthJump = settings.maxAnimatedMonths;
  }

  /// Runs on every controller notification: a month change, the busy
  /// state turning on or off, or the day changing. A new month is loaded
  /// (deferred while busy); when the calendar is at rest, the loads
  /// deferred during its navigation run.
  void _onCalendarChanged() {
    final month = _calendarController.currentMonth;
    if (month != _lastLoadedMonth) {
      _lastLoadedMonth = month;
      _requestMonthLoad(month);
    }
    if (!_calendarController.isNavigating) _flushDeferredLoads();
    setState(() {});
  }

  /// Single entry point for month-data loads.
  ///
  /// Runs [_loadMonthDataAsync] immediately when the calendar is at
  /// rest. While it is busy, from the moment it accepts a request or a
  /// swipe begins until the month is on screen, the load is deferred and
  /// coalesced instead: a page turn's content is a still image, so a
  /// rebuild meanwhile cannot reach the screen and only competes with
  /// the page capture for frames.
  void _requestMonthLoad(DateTime month) {
    if (_calendarController.isNavigating) {
      _pendingMonthLoad = month;
    } else {
      _loadMonthDataAsync(month);
    }
  }

  /// Runs whatever was deferred during a transition: the coalesced
  /// month reload and, when flagged, the overdue recount.
  void _flushDeferredLoads() {
    final month = _pendingMonthLoad;
    final overdue = _pendingOverdueReload;
    _pendingMonthLoad = null;
    _pendingOverdueReload = false;
    if (month != null) _loadMonthDataAsync(month);
    if (overdue) _loadOverdueCount();
  }

  /// Loads [month], then both neighbours in parallel, then rebuilds.
  ///
  /// Maintains the ±1 resting window around the visible month so the
  /// page for an adjacent flip — including a gesture flip, which
  /// freezes its content the moment the drag begins — is already
  /// cached. Callers route through [_requestMonthLoad], so this never
  /// runs while the calendar is busy.
  ///
  /// The visible month loads alone first: when it does real work it
  /// warms the repository's per-cycle recurring caches, so the parallel
  /// neighbour pair reuses the cached definitions instead of each
  /// fetching them — the same first-alone-then-together shape
  /// [_navigateToMonth]'s preload uses.
  Future<void> _loadMonthDataAsync(DateTime month) => _read(() async {
    await widget.repository.loadMonthSummary(month);
    await Future.wait([
      widget.repository.loadMonthSummary(DateTime(month.year, month.month - 1)),
      widget.repository.loadMonthSummary(DateTime(month.year, month.month + 1)),
    ]);

    if (mounted) setState(() {});
  });

  /// Runs one of the page's reads; a failure is shown in place of the calendar.
  Future<void> _read(Future<void> Function() read) async {
    try {
      await read();
    } on Exception catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  void _retry() {
    setState(() => _loadError = null);
    _requestMonthLoad(_calendarController.currentMonth);
    _loadOverdueCount();
  }

  /// Reloads the data relevant to [event], coalescing into a single
  /// setState at the end.
  ///
  /// While the calendar is busy the reload is deferred instead — the
  /// month goes to [_pendingMonthLoad] and the overdue recount to
  /// [_pendingOverdueReload] — and [_flushDeferredLoads] runs both when
  /// the calendar comes to rest.
  ///
  /// Reload scope is owned by the cache: `invalidateForEvent` (run by the
  /// repository before this fires) marks stale the month summaries the
  /// event can touch — for a note, its day's month and an adjacent month
  /// whose bleed-over rows show that day; for any other change, every
  /// cached month — and `loadMonthSummary` loads a month absent or stale,
  /// so reloading the visible month and its neighbours refetches the stale
  /// ones and no-ops on the rest.
  Future<void> _reloadData(DataChangeEvent event) async {
    final month = _calendarController.currentMonth;

    if (_calendarController.isNavigating) {
      _pendingMonthLoad = month;
      _pendingOverdueReload =
          _pendingOverdueReload || _needsOverdueReload(event);
      return;
    }

    await _loadMonthDataAsync(month);

    // Only recompute overdue when the change could affect it.
    if (_needsOverdueReload(event)) {
      await _read(() async {
        final count = await widget.repository.loadOverdueCount(
          _clock.minute.value,
        );
        if (mounted) {
          _overdueCount = count;
        }
      });
    }

    if (mounted) setState(() {});
  }

  bool _needsOverdueReload(DataChangeEvent event) =>
      event.type == DataChangeType.task ||
      event.type == DataChangeType.taskOccurrence ||
      event.type == DataChangeType.bulk;

  Future<void> _loadOverdueCount() => _read(() async {
    final count = await widget.repository.loadOverdueCount(_clock.minute.value);
    if (mounted) setState(() => _overdueCount = count);
  });

  Future<void> _showOverduePopup() async {
    final date = await showDialog<DateTime>(
      context: context,
      builder: (_) => OverduePopup(repository: widget.repository),
    );
    if (date != null && mounted) {
      _openDayFromCalendar(date);
    }
  }

  /// Navigates the calendar to [date]'s month, then opens the day popup
  /// from the matching cell once the calendar rebuilds.
  void _openDayFromCalendar(DateTime date) {
    final normalized = AppDateUtils.normalizeDate(date);
    final targetMonth = DateTime(date.year, date.month);
    final currentMonth = _calendarController.currentMonth;

    if (targetMonth.year == currentMonth.year &&
        targetMonth.month == currentMonth.month) {
      // Already on the right month — open immediately.
      setState(() => _pendingDayPopupDate = normalized);
    } else {
      // Cross-month: the navigation opens the popup once the calendar
      // rests on the target month, or discards the request if it rests
      // anywhere else.
      _navigateToMonth(targetMonth, dayPopupDate: normalized);
    }
  }

  /// Consumes a day-popup request from a notification tap: opens the
  /// requested day exactly like the overdue popup's "go to day" flow —
  /// flipping the calendar to its month first when needed.
  void _onOpenDayRequest() {
    final date = widget.openDayRequest.value;
    if (date == null) return;
    widget.openDayRequest.value = null;
    _openDayFromCalendar(date);
  }

  void _goToToday() {
    _navigateToMonth(_clock.day.value);
  }

  void _onMonthChanged(DateTime month) {
    _navigateToMonth(month);
  }

  /// Preloads every month page the navigation will show, then requests
  /// it, and opens a staged day popup once the calendar rests on the
  /// target.
  ///
  /// A page turn captures its outgoing page as a still image when it
  /// starts, so a page's data must be cached before the request;
  /// anything loaded later cannot appear until the calendar rests. The
  /// pages come from the controller's own rule,
  /// [CalendarController.monthsOnWayTo]: every month of an animated
  /// traversal, the target alone for a snap,
  /// nothing when nothing would move. Each page's bleed cells are in that
  /// page's own summary (see [_edgeCellSummary]), so the traversal needs
  /// no ±1 padding — a single chevron flip preloads at most one uncached
  /// month.
  ///
  /// A swipe in progress makes the controller ignore requests, so the
  /// navigation first waits for the calendar to rest; a request made
  /// while a swipe begins during the loads is ignored by the controller,
  /// and the staged popup is then discarded, since the calendar does not
  /// rest on the target.
  ///
  /// The first two loads run sequentially so one of them warms the
  /// repository's per-cycle recurring caches (the origin month no-ops
  /// when already cached, leaving the warming to the first month that
  /// does real work); the remainder then run in parallel against the
  /// warmed caches.
  ///
  /// [dayPopupDate] stages a day popup for the target month. It opens
  /// from its cell on the next build after the calendar rests on that
  /// month.
  Future<void> _navigateToMonth(
    DateTime target, {
    DateTime? dayPopupDate,
  }) async {
    if (_navigating) return;
    _navigating = true;
    try {
      await _calendarController.whenAtRest();
      if (!mounted) return;
      final targetMonth = DateTime(target.year, target.month);
      final pages = _calendarController.monthsOnWayTo(targetMonth);
      // Nothing would move: the month on screen is reloaded in place.
      final months = pages.isEmpty ? [targetMonth] : pages;

      for (final month in months.take(2)) {
        await widget.repository.loadMonthSummary(month);
        if (!mounted) return;
      }
      await Future.wait([
        for (final month in months.skip(2))
          widget.repository.loadMonthSummary(month),
      ]);
      if (!mounted) return;

      _calendarController.goToMonth(targetMonth);
      await _calendarController.whenAtRest();
      if (!mounted) return;

      final current = _calendarController.currentMonth;
      final arrived =
          current.year == targetMonth.year &&
          current.month == targetMonth.month;
      if (dayPopupDate != null && arrived) {
        _pendingDayPopupDate = dayPopupDate;
      }
      // Arrival top-up of the ±1 window. A moved calendar has already
      // requested its month from the listener; a same-month refresh has
      // not, and shows its reloaded data from here.
      if (pages.isEmpty) _requestMonthLoad(targetMonth);
      setState(() {});
    } on Exception catch (e) {
      if (mounted) setState(() => _loadError = e);
    } finally {
      _navigating = false;
    }
  }

  void _onDayTapped(DateTime date, BuildContext cellContext) {
    final renderObj = cellContext.findRenderObject() as RenderBox?;

    Rect sourceRect;
    if (renderObj != null && renderObj.hasSize) {
      final position = renderObj.localToGlobal(Offset.zero);
      sourceRect = position & renderObj.size;
    } else {
      final size = MediaQuery.of(context).size;
      sourceRect = Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: UIConstants.dayPopupFallbackOriginSize,
        height: UIConstants.dayPopupFallbackOriginSize,
      );
    }

    Navigator.of(context).push(
      DayPopupRoute(
        sourceRect: sourceRect,
        date: date,
        repository: widget.repository,
      ),
    );
  }

  /// Resolves the summary for a cell whose date falls outside the
  /// currently visible month: bleed cells on the visible grid, and
  /// every cell of another month's page while a page turn builds it.
  ///
  /// A month's summary covers six days either side of the month, so
  /// every cell of a month's page is in that month's own map; a date
  /// near a month boundary is therefore in up to three cached maps.
  /// Probing the cell's own month first and then both neighbours lets
  /// the cell render as long as ANY page that shows it is cached. The
  /// view builder's `invalidateForEvent` marks the overlapping copies
  /// stale together.
  ///
  /// Returns null when the date has no content or none of the covering
  /// months are cached; either way the cell renders bare.
  DaySummary? _edgeCellSummary(DateTime day, DateTime cellMonthKey) {
    final ownMonth = widget.repository.getMonthSummary(cellMonthKey)[day];
    if (ownMonth != null) return ownMonth;
    final fromNext = widget.repository.getMonthSummary(
      DateTime(cellMonthKey.year, cellMonthKey.month + 1, 1),
    )[day];
    if (fromNext != null) return fromNext;
    return widget.repository.getMonthSummary(
      DateTime(cellMonthKey.year, cellMonthKey.month - 1, 1),
    )[day];
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>().settings;

    // The visible month's summary as the cache holds it: fresh, or the one
    // from before a write while its reload runs. None, a spinner in place of
    // the grid, on a cold start with a failed pre-warm or after a bulk
    // change dropped every summary.
    //
    // Edge days (cells from prev/next month that appear in the grid)
    // are not part of this resolution — they resolve through
    // [_edgeCellSummary], which probes every cached month summary
    // covering the date, so they render bare only when no covering
    // month is cached or the day has no content.
    final currentMonth = _calendarController.currentMonth;
    final monthKey = DateTime(currentMonth.year, currentMonth.month, 1);
    final busy = _calendarController.isNavigating;
    final activeSummary = widget.repository.isMonthSummaryLoaded(monthKey)
        ? widget.repository.getMonthSummary(monthKey)
        : null;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: UIConstants.spacingM),
        child: Column(
          children: [
            ValueListenableBuilder<DateTime>(
              valueListenable: _clock.day,
              builder: (_, today, _) => CalendarHeader(
                currentMonth: currentMonth,
                today: today,
                onMonthChanged: _onMonthChanged,
                overdueCount: _overdueCount,
                onOverdueTapped: _overdueCount > 0 ? _showOverduePopup : null,
                onTodayTapped: _goToToday,
                // Dimmed only while a page can be turning: with animations
                // off, a navigation is busy for one frame and nothing moves.
                enabled: !busy,
                dimmed: busy && settings.animationsEnabled,
              ),
            ),
            Expanded(
              child: _AppCard(
                padding: EdgeInsets.zero,
                child: _loadError != null
                    ? LoadFailure(what: 'the calendar', onRetry: _retry)
                    : activeSummary == null
                    ? const Center(child: CircularProgressIndicator())
                    : FlipCalendar(
                        controller: _calendarController,
                        firstDayOfWeek: settings.firstDayOfWeek,
                        // Swipes go with the animations setting: off, the
                        // calendar moves only by its header.
                        gesturesEnabled: settings.animationsEnabled,
                        style: const CalendarStyle(
                          padding: EdgeInsets.all(UIConstants.spacingXL),
                          calendarBackground: AppColors.calendarBackground,
                          weekdayHeaderBackground:
                              AppColors.calendarHeaderBackground,
                          animationDuration:
                              AnimationConstants.monthFlipDuration,
                          pageTurnStyle: PageTurnStyle(shadowBeyondPage: true),
                          pageTurnDrag: PageTurnDrag(
                            maxLeanAngle:
                                AnimationConstants.monthFlipMaxLeanAngle,
                            freeEdgeGrip:
                                AnimationConstants.monthFlipFreeEdgeGrip,
                          ),
                          todayBorderColor: AppColors.accentPrimary,
                          gridLineColor: AppColors.calendarGridLines,
                          gridLineWidth: UIConstants.calendarGridLineWidth,
                          weekdayTextStyle: TextStyle(
                            fontSize: UIConstants.fontSizeSmall,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                          borderRadius: BorderRadius.all(
                            Radius.circular(UIConstants.cardBorderRadius),
                          ),
                        ),
                        dayBuilder: (_, dayData) {
                          final normalized = AppDateUtils.normalizeDate(
                            dayData.date,
                          );
                          final cellMonthKey = DateTime(
                            normalized.year,
                            normalized.month,
                            1,
                          );
                          // Current month: use the resolved active
                          // source (fresh or stale). Any other cell —
                          // bleed days on the visible grid, or every
                          // cell of another month's page while a page
                          // turn builds it — resolves via the
                          // neighbor-probing lookup so it renders from
                          // whichever overlapping month summary is
                          // cached.
                          final DaySummary? summary;
                          if (cellMonthKey == monthKey) {
                            summary = activeSummary[normalized];
                          } else {
                            summary = _edgeCellSummary(
                              normalized,
                              cellMonthKey,
                            );
                          }

                          return Builder(
                            builder: (cellContext) {
                              // If this cell matches a pending "View Day"
                              // request, open the popup from it. Only the
                              // page's own-month cell qualifies: during a
                              // page turn both pages are built, and a
                              // bleed cell on the other page carries the
                              // same date.
                              if (_pendingDayPopupDate != null &&
                                  dayData.isCurrentMonth &&
                                  normalized == _pendingDayPopupDate) {
                                _pendingDayPopupDate = null;
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (mounted) {
                                    _onDayTapped(normalized, cellContext);
                                  }
                                });
                              }

                              return DocketCalendarDayCell(
                                data: dayData,
                                // The month summary keeps the cancelled
                                // occurrences; the switch decides.
                                summary: settings.showCancelledOccurrences
                                    ? summary
                                    : summary?.withoutCancelled,
                                clock: _clock,
                                showCompletedOnCalendar:
                                    settings.showCompletedOnCalendar,
                                onTap: () => _openDayFromCalendar(dayData.date),
                              );
                            },
                          );
                        },
                      ),
              ),
            ),
            const SizedBox(height: UIConstants.spacingM),
          ],
        ),
      ),
    );
  }
}

class _AppCard extends StatelessWidget {
  const _AppCard({
    required this.child,
    this.padding = const EdgeInsets.all(UIConstants.spacingL),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(UIConstants.cardBorderRadius),
        boxShadow: [
          BoxShadow(
            color: AppColors.cardShadow.withValues(
              alpha: UIConstants.cardShadowOpacity,
            ),
            spreadRadius: UIConstants.cardShadowSpread,
            blurRadius: UIConstants.cardShadowBlur,
            offset: UIConstants.cardShadowOffset,
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}
