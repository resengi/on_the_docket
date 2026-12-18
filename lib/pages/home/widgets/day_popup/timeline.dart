import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/popup_constants.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../data/models/occurrence.dart';
import '../../../../data/repositories/docket_repository.dart';
import '../../../../shared/utils/date_utils.dart';
import '../../../../shared/utils/editor_text.dart';
import '../../../../shared/utils/task_status_utils.dart';
import '../../../../shared/widgets/label_chip.dart';
import '../../../occurrence/occurrence_navigation.dart';

/// Midnight-to-midnight vertical timeline of a day: its timed events as
/// blocks, its timed tasks as tabs on dashed lines at their due clocks,
/// and on today the current clock.
///
/// All-day events are not the timeline's: the panel lists them above it as
/// [AllDayRows]. Timed events are positioned proportionally within 24-hour
/// slots. Overlapping events are laid out side-by-side with equal-width
/// fractions. A task's tab opens the occurrence, or expands into the names of
/// the tasks due at that clock; the dashed line is not a tap target.
class Timeline extends StatefulWidget {
  const Timeline({
    required this.events,
    required this.repository,
    required this.date,
    required this.tasks,
    required this.minute,
    required this.hourSlotHeight,
    super.key,
  });

  /// The day's timed events, as the panel gives them.
  final List<EventOccurrence> events;
  final List<TaskOccurrence> tasks;
  final DocketRepository repository;
  final DateTime date;

  /// The current minute: the now line, the tabs' colours and the opening scroll
  /// follow it.
  final ValueListenable<DateTime> minute;
  final double hourSlotHeight;

  @override
  State<Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<Timeline> {
  late ScrollController _scrollController;

  /// The due clocks whose "N tasks due" tab is expanded.
  final Set<int> _expandedClocks = {};

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoScroll());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _autoScroll() {
    if (!_scrollController.hasClients) return;

    final starts = [
      ...widget.events.map(_startMinutes),
      ..._timedTasks.map((t) => t.placement.startMinutes!),
    ];
    final position = _scrollController.position;
    final double target;
    final now = widget.minute.value;
    if (AppDateUtils.isSameDay(widget.date, now)) {
      // Today: the current clock in the middle of the view, as far as the
      // day scrolls.
      target = _yOf(now.minutesSinceMidnight) - position.viewportDimension / 2;
    } else {
      // Another day: half an hour above its first item (8:00 AM on an
      // empty day).
      final first = starts.isEmpty
          ? PopupConstants.timelineEmptyDayOpenMinutes
          : starts.reduce(min);
      target = _yOf(first - PopupConstants.timelineOpenLeadMinutes);
    }
    _scrollController.jumpTo(target.clamp(0.0, position.maxScrollExtent));
  }

  /// The one rule that turns a clock into a height in the day's box.
  double _yOf(int minutes) => (minutes / 60) * widget.hourSlotHeight;

  List<TaskOccurrence> get _timedTasks =>
      widget.tasks.where((t) => t.placement.startMinutes != null).toList();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<DateTime>(
    valueListenable: widget.minute,
    builder: (_, now, _) => _buildTimeline(now),
  );

  // ── The day's grid: blocks, tabs and the current clock ──────────────

  Widget _buildTimeline(DateTime now) {
    final totalHeight = widget.hourSlotHeight * 24;
    final layoutEvents = _layoutOverlappingEvents(widget.events);

    return SingleChildScrollView(
      controller: _scrollController,
      child: SizedBox(
        height: totalHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Hour labels column.
            SizedBox(
              width: PopupConstants.hourLabelWidth,
              height: totalHeight,
              child: Stack(
                children: List.generate(24, (hour) {
                  return Positioned(
                    top: hour * widget.hourSlotHeight,
                    left: 0,
                    right: PopupConstants.hourLabelGap,
                    child: Text(
                      _formatHour(hour),
                      style: const TextStyle(
                        fontSize: UIConstants.fontSizeBadge,
                        color: AppColors.textSecondary,
                      ),
                      textAlign: TextAlign.right,
                    ),
                  );
                }),
              ),
            ),
            // Grid + event blocks.
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final availableWidth = constraints.maxWidth;
                  return Stack(
                    children: [
                      // Hour grid lines.
                      ...List.generate(24, (hour) {
                        return Positioned(
                          top: hour * widget.hourSlotHeight,
                          left: 0,
                          right: 0,
                          child: Container(
                            height: PopupConstants.gridLineThickness,
                            color: AppColors.ruledLineColor,
                          ),
                        );
                      }),
                      // Event blocks.
                      ...layoutEvents.map(
                        (le) => _buildPositionedBlock(le, availableWidth),
                      ),
                      // Timed-task tabs over the blocks: the tab is a tap
                      // target, its dashed line is not.
                      ..._buildTaskMarkers(now),
                      // The current clock on today.
                      ?_buildNowLine(now),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPositionedBlock(_LayoutEvent le, double totalWidth) {
    final startMin = _startMinutes(le.resolved);
    final endMin = _endMinutes(le.resolved);
    final durationMin = endMin - startMin;

    final top = _yOf(startMin);
    final rawHeight = _yOf(durationMin);
    final height = max(rawHeight, PopupConstants.eventBlockMinHeight);

    final colWidth = totalWidth / le.totalColumns;
    final left = le.column * colWidth;

    return Positioned(
      top: top,
      left: left,
      width: colWidth - PopupConstants.eventBlockGap,
      height: height,
      child: _EventBlock(
        resolved: le.resolved,
        color: _eventColor(le.resolved, widget.repository),
        date: widget.date,
        onTap: () => _openEvent(le.resolved),
      ),
    );
  }

  // ── Timed-task tabs ──────────────────────────────────────────────────────

  /// One tab per due clock, resting on a dashed line at the clock, at
  /// the right end. One task: "name · time", opening the occurrence.
  /// Several: "N tasks due · time", expanding on tap into a list below
  /// the line whose names each open their occurrence. Coloured as the
  /// checkbox is: clear while pending, then the status colour.
  List<Widget> _buildTaskMarkers(DateTime now) {
    final byClock = <int, List<TaskOccurrence>>{};
    for (final t in _timedTasks) {
      (byClock[t.placement.startMinutes!] ??= []).add(t);
    }
    // In clock order: a later tab is painted over an earlier one.
    final clocks = byClock.keys.toList()..sort();
    final marks = [
      for (final c in clocks) _buildTaskMarker(c, byClock[c]!, now),
    ];
    // One layer holds every tab and paints each tab's dashed line right
    // after it: a line runs over its own pill, unbroken, and under any
    // later pill; a tab steps left of an earlier tab it would cover.
    return [Positioned.fill(child: _TabLayer(children: marks))];
  }

  Widget _buildTaskMarker(
    int minutes,
    List<TaskOccurrence> tasks,
    DateTime now,
  ) {
    final top = _yOf(minutes);
    final style = TaskMarkStyle.forAll(tasks, now);
    final color = style.border;
    final expanded = tasks.length > 1 && _expandedClocks.contains(minutes);
    final single = tasks.length == 1 ? tasks.single : null;

    final tab = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: single != null
          ? () => _openTask(single)
          : () => setState(() {
              if (!_expandedClocks.remove(minutes)) {
                _expandedClocks.add(minutes);
              }
            }),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PopupConstants.tabPaddingHorizontal,
          vertical: PopupConstants.tabPaddingVertical,
        ),
        child: Text(
          single != null
              ? '${single.title} · ${AppDateUtils.formatTime(minutes)}'
              : '${tasks.length} tasks due · ${AppDateUtils.formatTime(minutes)}',
          style: TextStyle(
            fontSize: UIConstants.fontSizeBadge,
            fontWeight: FontWeight.w500,
            color: style.text,
            decoration: single != null && single.isCancelled
                ? TextDecoration.lineThrough
                : null,
          ),
        ),
      ),
    );
    final names = _expandedNames(tasks);
    final list = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: PopupConstants.tabPaddingHorizontal,
        vertical: PopupConstants.tabPaddingVertical,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, name) in names.indexed) ...[
            if (i > 0)
              HandDrawnDivider(
                color: AppColors.borderSubtle,
                thickness: UIConstants.strokeThin,
                seed: minutes + i,
              ),
            name,
          ],
        ],
      ),
    );
    // Anchored to the clock's line, not measured: the line is centred on
    // the clock; the tab's bottom edge and the list's top edge meet on it
    // (see [_OnLine]).
    final seam = HandDrawnDivider(
      color: AppColors.borderSubtle,
      thickness: UIConstants.strokeThin,
      seed: minutes,
    );
    if (single != null) {
      return _OnLine(
        clock: top,
        dayHeight: widget.hourSlotHeight * 24,
        border: color,
        fill: Color.alphaBlend(style.fill, AppColors.timelineTabBackground),
        bands: style.bands,
        progress: 0,
        tab: tab,
        seam: seam,
      );
    }
    // Keyed by clock so the tab's animation survives the minute rebuild
    // and a data reload.
    return _TaskTab(
      key: ValueKey(minutes),
      clock: top,
      dayHeight: widget.hourSlotHeight * 24,
      border: color,
      fill: Color.alphaBlend(style.fill, AppColors.timelineTabBackground),
      bands: style.bands,
      expanded: expanded,
      tab: tab,
      list: list,
      seam: seam,
    );
  }

  /// The line at the current clock, on today only.
  Widget? _buildNowLine(DateTime now) {
    if (!AppDateUtils.isSameDay(widget.date, now)) return null;
    const color = AppColors.currentTimeTimelineColor;
    final top = _yOf(now.minutesSinceMidnight);
    return Positioned(
      top: top,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: _centredOn(
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const CustomPaint(
                size: Size(
                  PopupConstants.currentTimeMarkerSize,
                  PopupConstants.currentTimeMarkerSize,
                ),
                painter: _TrianglePainter(color: color),
              ),
              Expanded(
                child: Container(
                  height: PopupConstants.currentTimeLineThickness,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// [child] centred on the y its `Positioned` names: shifted up by half
  /// its own height, whatever that height is.
  static Widget _centredOn(Widget child) =>
      FractionalTranslation(translation: const Offset(0, -0.5), child: child);

  /// The names in an expanded tab, one per line, each opening its
  /// occurrence.
  List<Widget> _expandedNames(List<TaskOccurrence> tasks) => [
    for (final t in tasks)
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openTask(t),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: PopupConstants.tabPaddingVertical,
          ),
          child: Text(
            t.title,
            style: AppTypography.title(
              fontSize: UIConstants.fontSizeXS,
              struck: t.isCancelled,
            ),
          ),
        ),
      ),
  ];

  void _openTask(TaskOccurrence task) {
    OccurrenceNavigation.openTask(
      context,
      occurrence: task,
      repository: widget.repository,
    );
  }

  // ── Overlap column computation ──────────────────────────────────────────

  List<_LayoutEvent> _layoutOverlappingEvents(List<EventOccurrence> events) {
    if (events.isEmpty) return [];

    final sorted = List<EventOccurrence>.from(events)
      ..sort((a, b) => _startMinutes(a).compareTo(_startMinutes(b)));

    // Build overlap groups.
    final groups = <List<EventOccurrence>>[];
    var currentGroup = <EventOccurrence>[sorted.first];
    int groupEnd = _endMinutes(sorted.first);

    for (var i = 1; i < sorted.length; i++) {
      final event = sorted[i];
      final start = _startMinutes(event);
      if (start < groupEnd) {
        currentGroup.add(event);
        groupEnd = max(groupEnd, _endMinutes(event));
      } else {
        groups.add(currentGroup);
        currentGroup = [event];
        groupEnd = _endMinutes(event);
      }
    }
    groups.add(currentGroup);

    // Assign columns within each group.
    final result = <_LayoutEvent>[];
    for (final group in groups) {
      final totalCols = group.length;
      for (var col = 0; col < totalCols; col++) {
        result.add(
          _LayoutEvent(
            resolved: group[col],
            column: col,
            totalColumns: totalCols,
          ),
        );
      }
    }
    return result;
  }

  /// The clock at which [event] ends on the day being drawn.
  int _endMinutes(EventOccurrence event) =>
      event.placement.segmentOn(widget.date)!.endMinutes;

  /// The clock at which [event] starts on the day being drawn: its start
  /// clock on its first day, midnight on later days.
  int _startMinutes(EventOccurrence event) =>
      event.placement.segmentOn(widget.date)!.startMinutes;

  void _openEvent(EventOccurrence resolved) {
    OccurrenceNavigation.openEvent(
      context,
      occurrence: resolved,
      repository: widget.repository,
    );
  }

  static String _formatHour(int hour) {
    if (hour == 0) return '12a';
    if (hour < 12) return '${hour}a';
    if (hour == 12) return '12p';
    return '${hour - 12}p';
  }
}

/// A "N tasks due" tab that reveals and hides its list with the app's reveal
/// and hide timings: one controller per tab, run forward when [expanded] turns
/// on and back when it turns off, from wherever it is when a tap interrupts it.
/// The pill widens first, then the list grows (see [_OnLine.progress]).
class _TaskTab extends StatefulWidget {
  const _TaskTab({
    required this.clock,
    required this.dayHeight,
    required this.border,
    required this.fill,
    required this.bands,
    required this.expanded,
    required this.tab,
    required this.list,
    required this.seam,
    super.key,
  });

  final double clock;
  final double dayHeight;
  final Color border;
  final Color fill;
  final List<({Color fill, Color border})> bands;
  final bool expanded;
  final Widget tab;
  final Widget list;
  final Widget seam;

  @override
  State<_TaskTab> createState() => _TaskTabState();
}

class _TaskTabState extends State<_TaskTab>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AnimationConstants.revealDuration,
    reverseDuration: AnimationConstants.hideDuration,
    value: widget.expanded ? 1 : 0,
  );

  /// Decelerating both ways, as the app's popup grows and the framework's
  /// bottom sheet slides.
  late final CurvedAnimation _progress = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
    reverseCurve: Curves.easeOut,
  );

  @override
  void didUpdateWidget(_TaskTab old) {
    super.didUpdateWidget(old);
    if (widget.expanded != old.expanded) {
      if (widget.expanded) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _progress,
    builder: (context, _) => _OnLine(
      clock: widget.clock,
      dayHeight: widget.dayHeight,
      border: widget.border,
      fill: widget.fill,
      bands: widget.bands,
      progress: _progress.value,
      tab: widget.tab,
      // The list child stays while any of it shows.
      list: _progress.value > 0 ? widget.list : null,
      seam: widget.seam,
    ),
  );
}

/// A task tab and its expanded list, placed against the clock's line
/// (this widget's top edge) and painted as one pill by a layout rule,
/// never by a measured constant:
///
/// - The tab ends on the line and the list hangs below it, both as wide
///   as the wider one's natural width.
/// - A tab that would run past the top of the day (a clock near
///   midnight) hangs below the line instead, its list under it.
/// - A list that would run past the bottom of the day (a clock near
///   11:59 PM) rises above the tab instead.
///
/// The pill's outline is painted here so its open side always faces the
/// line: rounded corners on the far side, none where the parts join.
class _OnLine extends MultiChildRenderObjectWidget {
  _OnLine({
    required this.clock,
    required this.dayHeight,
    required this.border,
    required this.fill,
    required this.bands,
    required this.progress,
    required Widget tab,
    required Widget seam,
    Widget? list,
  }) : super(children: [tab, seam, ?list]);

  /// The line's height within the day, and the day's height.
  final double clock;
  final double dayHeight;
  final Color border;
  final Color fill;

  /// One band per task, left to right, when the group's colours differ.
  final List<({Color fill, Color border})> bands;

  /// How far the list is revealed, 0 to 1: the pill widens to the list's width
  /// over the first half, then the list grows to its height over the second. 1
  /// when a list is shown whole; the list child is present whenever this is
  /// above 0.
  final double progress;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderOnLine(
    clock: clock,
    dayHeight: dayHeight,
    border: border,
    fill: fill,
    bands: bands,
    progress: progress,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderOnLine renderObject) {
    renderObject
      ..clock = clock
      ..dayHeight = dayHeight
      ..border = border
      ..fill = fill
      ..bands = bands
      ..progress = progress;
  }
}

class _OnLineParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderOnLine extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _OnLineParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _OnLineParentData> {
  _RenderOnLine({
    required double clock,
    required double dayHeight,
    required Color border,
    required Color fill,
    required List<({Color fill, Color border})> bands,
    required double progress,
  }) : _clock = clock,
       _dayHeight = dayHeight,
       _border = border,
       _fill = fill,
       _bands = bands,
       _progress = progress;

  double _progress;
  set progress(double v) {
    if (v == _progress) return;
    _progress = v;
    markNeedsLayout();
  }

  /// The share of [progress] spent widening the pill; the rest grows the
  /// list.
  static const double _widthPhaseShare = 0.5;

  /// How much of the width and of the height is revealed at [progress].
  double get _widthShare => (_progress / _widthPhaseShare).clamp(0.0, 1.0);
  double get _heightShare =>
      ((_progress - _widthPhaseShare) / (1 - _widthPhaseShare)).clamp(0.0, 1.0);

  /// The list's height as revealed so far.
  double _listShown = 0;

  double _clock;
  set clock(double v) {
    if (v == _clock) return;
    _clock = v;
    markNeedsLayout();
  }

  double _dayHeight;
  set dayHeight(double v) {
    if (v == _dayHeight) return;
    _dayHeight = v;
    markNeedsLayout();
  }

  Color _border;
  set border(Color v) {
    if (v == _border) return;
    _border = v;
    markNeedsPaint();
  }

  Color _fill;
  set fill(Color v) {
    if (v == _fill) return;
    _fill = v;
    markNeedsPaint();
  }

  List<({Color fill, Color border})> _bands;
  set bands(List<({Color fill, Color border})> v) {
    if (listEquals(v, _bands)) return;
    _bands = v;
    markNeedsPaint();
  }

  /// The bands as a hard-stop gradient across [rect]: each colour holds
  /// its share of the width, with no blending between them.
  Shader _bandShader(
    Rect rect,
    Color Function(({Color fill, Color border}) b) pick,
  ) {
    final n = _bands.length;
    return LinearGradient(
      colors: [
        for (final b in _bands) ...[pick(b), pick(b)],
      ],
      stops: [
        for (var i = 0; i < n; i++) ...[i / n, (i + 1) / n],
      ],
    ).createShader(rect);
  }

  /// Where the parts landed at layout: the tab below the line, the list
  /// above the tab.
  bool _tabBelow = false;
  bool _listAbove = false;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _OnLineParentData) {
      child.parentData = _OnLineParentData();
    }
  }

  RenderBox get _tab => firstChild!;

  /// The divider drawn between the list and the tab when the list rises
  /// above it (below it, the dashed line is the seam).
  RenderBox get _seam => childAfter(_tab)!;
  RenderBox? get _list => childAfter(_seam);

  bool get isExpanded => _list != null;

  /// How far this box's content reaches above its top edge (the line), set
  /// at the end of [performLayout]; the tab layer, this box's parent, reads
  /// it to place the box, since only this box may read its tab's size.
  double extentAbove = 0;

  static Offset _offsetOf(RenderBox child) =>
      (child.parentData! as _OnLineParentData).offset;
  static void _place(RenderBox child, double dy) =>
      (child.parentData! as _OnLineParentData).offset = Offset(0, dy);

  @override
  void performLayout() {
    // The width is the wider child's natural (intrinsic) width, so a
    // divider that fills its row fills the tab's width and no more. While
    // a list is being revealed the box is the tab's width plus the
    // revealed share of the difference; the list keeps its full width
    // and is clipped at paint.
    final list = _list;
    final tabW = constraints.constrainWidth(
      _tab.getMaxIntrinsicWidth(double.infinity),
    );
    final fullW = constraints.constrainWidth(
      max(tabW, list?.getMaxIntrinsicWidth(double.infinity) ?? 0),
    );
    final width = tabW + (fullW - tabW) * _widthShare;
    final tight = BoxConstraints(minWidth: width, maxWidth: width);
    _tab.layout(tight, parentUsesSize: true);
    list?.layout(
      BoxConstraints(minWidth: fullW, maxWidth: fullW),
      parentUsesSize: true,
    );
    _seam.layout(tight, parentUsesSize: true);
    final tabH = _tab.size.height;
    final listH = list?.size.height ?? 0;
    _listShown = listH * _heightShare;

    // Which way the parts go is decided on the whole list, so the
    // direction does not flip while it grows.
    _tabBelow = _clock - tabH < 0;
    _listAbove = list != null && _clock + listH > _dayHeight;
    if (_tabBelow) {
      _place(_tab, 0);
      if (list != null) _place(list, tabH);
    } else if (_listAbove) {
      // The list's bottom stays against the tab; its top rows come into
      // view as it grows.
      _place(list!, -tabH - listH);
      _place(_tab, -tabH);
      // The seam divider centred where the list meets the tab.
      _place(_seam, -tabH - _seam.size.height / 2);
    } else {
      _place(_tab, -tabH);
      if (list != null) _place(list, 0);
    }
    final below = _tabBelow
        ? tabH + _listShown
        : (_listAbove ? 0.0 : _listShown);
    extentAbove = _tabBelow ? 0.0 : tabH + (_listAbove ? _listShown : 0.0);
    size = constraints.constrain(Size(width, below));
  }

  /// The list's revealed part: the rows nearest the tab first, so above
  /// the tab the hidden part is the list's top.
  Rect _listRect(Offset offset) {
    final list = _list!;
    final hidden = _listAbove ? list.size.height - _listShown : 0.0;
    return Rect.fromLTWH(
      offset.dx,
      offset.dy + _offsetOf(list).dy + hidden,
      size.width,
      _listShown,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final list = _list;
    final tabRect = offset + _offsetOf(_tab) & _tab.size;
    final whole = list == null
        ? tabRect
        : tabRect.expandToInclude(_listRect(offset));
    // The side facing the dashed line stays open: the tab's bottom when
    // it rests on the line alone or its list rises above it, the pill's
    // top when the tab hangs below the line. A list hanging below the
    // tab closes the bottom, the line running through the seam.
    final openTop = _tabBelow;
    final openBottom = !_tabBelow && (list == null || _listAbove);
    const r = Radius.circular(UIConstants.radiusLarge);
    final rrect = RRect.fromRectAndCorners(
      whole,
      topLeft: openTop ? Radius.zero : r,
      topRight: openTop ? Radius.zero : r,
      bottomLeft: openBottom ? Radius.zero : r,
      bottomRight: openBottom ? Radius.zero : r,
    );
    final canvas = context.canvas;
    canvas.drawRRect(rrect, Paint()..color = AppColors.timelineTabBackground);
    final fillPaint = Paint();
    if (_bands.isEmpty) {
      fillPaint.color = _fill;
    } else {
      fillPaint.shader = _bandShader(tabRect, (b) => b.fill);
    }
    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRect(tabRect, fillPaint);
    canvas.restore();
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = UIConstants.strokeThin;
    if (_bands.isEmpty) {
      stroke.color = _border;
    } else {
      stroke.shader = _bandShader(whole, (b) => b.border);
    }
    // The outline: an arc at each closed corner, a straight run along
    // each closed side, nothing along an open side.
    final path = Path()
      ..moveTo(whole.left, openTop ? whole.top : whole.top + r.y);
    if (!openTop) {
      path
        ..arcToPoint(Offset(whole.left + r.x, whole.top), radius: r)
        ..lineTo(whole.right - r.x, whole.top)
        ..arcToPoint(Offset(whole.right, whole.top + r.y), radius: r);
    } else {
      path.moveTo(whole.right, whole.top);
    }
    path.lineTo(whole.right, openBottom ? whole.bottom : whole.bottom - r.y);
    if (!openBottom) {
      path
        ..arcToPoint(Offset(whole.right - r.x, whole.bottom), radius: r)
        ..lineTo(whole.left + r.x, whole.bottom)
        ..arcToPoint(Offset(whole.left, whole.bottom - r.y), radius: r);
    } else {
      path.moveTo(whole.left, whole.bottom);
    }
    path.lineTo(whole.left, openTop ? whole.top : whole.top + r.y);
    canvas.drawPath(path, stroke);
    // Where the list hangs below the tab the dashed line, painted above
    // this box, is the only mark at the seam; where it rises above, the
    // hand-drawn divider separates the last name from the tab.
    context.paintChild(_tab, offset + _offsetOf(_tab));
    if (list != null) {
      // Only the revealed part of the list, within the pill; the clip
      // layer is kept across paints.
      layer = context.pushClipRRect(
        needsCompositing,
        Offset.zero,
        whole,
        rrect,
        (ctx, o) => ctx.paintChild(list, offset + _offsetOf(list)),
        oldLayer: layer as ClipRRectLayer?,
      );
    } else {
      layer = null;
    }
    if (_listAbove && _listShown > 0) {
      context.paintChild(_seam, offset + _offsetOf(_seam));
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final list = _list;
    if (list != null && _progress < 1) {
      // A list still being revealed takes no taps: only the tab does.
      final tabOffset = _offsetOf(_tab);
      return result.addWithPaintOffset(
        offset: tabOffset,
        position: position,
        hitTest: (r, p) => _tab.hitTest(r, position: p),
      );
    }
    return defaultHitTestChildren(result, position: position);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    // The parts may lie above this box's own bounds, so test the
    // children before the bounds check a plain box would make.
    if (hitTestChildren(result, position: position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }
}

/// The day's tabs in one layer, in clock order so a later tab paints over
/// an earlier one. A tab sits against the right edge; a tab whose height
/// overlaps the tab before it steps left of that tab by the earlier
/// tab's own height, so a run of close tabs forms a staircase with each
/// tab's right part clear; a tab that would step past the left edge
/// returns to the right edge and the staircase starts again.
class _TabLayer extends MultiChildRenderObjectWidget {
  const _TabLayer({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTabLayer();
}

class _RenderTabLayer extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _OnLineParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _OnLineParentData> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _OnLineParentData) {
      child.parentData = _OnLineParentData();
    }
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    ({double top, double bottom, double fromRight, double step})? previous;
    var child = firstChild;
    while (child != null) {
      final tab = child as _RenderOnLine;
      tab.layout(BoxConstraints.loose(size), parentUsesSize: true);
      final top = tab._clock - tab.extentAbove;
      final bottom = tab._clock + tab.size.height;
      var fromRight = PopupConstants.tabInset;
      final p = previous;
      if (p != null && top < p.bottom && bottom > p.top) {
        fromRight = p.fromRight + p.step;
        if (size.width - fromRight - tab.size.width < 0) {
          fromRight = PopupConstants.tabInset;
        }
      }
      (tab.parentData! as _OnLineParentData).offset = Offset(
        size.width - fromRight - tab.size.width,
        tab._clock,
      );
      previous = (
        top: top,
        bottom: bottom,
        fromRight: fromRight,
        step: tab.extentAbove,
      );
      child = childAfter(child);
    }
  }

  /// Paint order: each collapsed tab then its own dashed line, in clock
  /// order; then each expanded pill and its line, so an open list is
  /// never under another tab.
  List<_RenderOnLine> get _paintOrder {
    final tabs = <_RenderOnLine>[];
    var child = firstChild;
    while (child != null) {
      tabs.add(child as _RenderOnLine);
      child = childAfter(child);
    }
    return [
      ...tabs.where((t) => !t.isExpanded),
      ...tabs.where((t) => t.isExpanded),
    ];
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final tab in _paintOrder) {
      final tabOffset = (tab.parentData! as _OnLineParentData).offset;
      context.paintChild(tab, offset + tabOffset);
      _drawDueLine(
        context.canvas,
        y: offset.dy + tab._clock,
        from: offset.dx,
        to: offset.dx + size.width,
        color: tab._border,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final tab in _paintOrder.reversed) {
      final tabOffset = (tab.parentData! as _OnLineParentData).offset;
      final hit = result.addWithPaintOffset(
        offset: tabOffset,
        position: position,
        hitTest: (result, transformed) =>
            tab.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }
}

/// A task's due line: dashed, centred on [y], from [from] to [to].
void _drawDueLine(
  Canvas canvas, {
  required double y,
  required double from,
  required double to,
  required Color color,
}) {
  const dash = PopupConstants.dueLineDash;
  const gap = PopupConstants.dueLineGap;
  final paint = Paint()
    ..color = color
    ..strokeWidth = PopupConstants.dueLineThickness
    ..strokeCap = StrokeCap.round;
  for (var x = from; x < to; x += dash + gap) {
    canvas.drawLine(Offset(x, y), Offset(min(x + dash, to), y), paint);
  }
}

/// A right-pointing triangle filling its box, its base at the left.
class _TrianglePainter extends CustomPainter {
  const _TrianglePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, size.height / 2)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TrianglePainter old) => old.color != color;
}

/// Internal layout info for a positioned event block.
class _LayoutEvent {
  const _LayoutEvent({
    required this.resolved,
    required this.column,
    required this.totalColumns,
  });

  final EventOccurrence resolved;
  final int column;
  final int totalColumns;
}

/// An event on the day's grid, as tall as it is long: its title and its time on
/// two lines when the block holds them, else on one line, "title · time",
/// shortened with an ellipsis.
class _EventBlock extends StatelessWidget {
  const _EventBlock({
    required this.resolved,
    required this.color,
    required this.date,
    required this.onTap,
  });

  final EventOccurrence resolved;
  final Color color;
  final DateTime date;
  final VoidCallback onTap;

  static const _timeStyle = TextStyle(
    fontSize: UIConstants.fontSizeMicro,
    color: AppColors.textSecondary,
  );

  /// The block's look, shared with the all-day rows: the label tint, the
  /// coloured left edge, rounded on the right.
  static BoxDecoration decorationOf(Color color) => BoxDecoration(
    color: color.withValues(alpha: PopupConstants.eventBlockTint),
    border: Border(
      left: BorderSide(color: color, width: PopupConstants.eventBlockEdge),
    ),
    borderRadius: const BorderRadius.only(
      topRight: Radius.circular(UIConstants.radiusSmall),
      bottomRight: Radius.circular(UIConstants.radiusSmall),
    ),
  );

  static const padding = EdgeInsets.symmetric(
    horizontal: PopupConstants.eventBlockInset,
    vertical: UIConstants.spacingXXS,
  );

  /// The title's style: struck and greyed once cancelled.
  static TextStyle titleStyleOf(EventOccurrence resolved) =>
      AppTypography.title(
        fontSize: UIConstants.fontSizeXS,
        fontWeight: FontWeight.w600,
        struck: resolved.isCancelled,
      );

  /// Whether [height] holds a line in [first] above a line in [second],
  /// each measured with the style and text scale the block draws with.
  static bool _holdsTwoLines(
    BuildContext context,
    double height,
    TextStyle first,
    TextStyle second,
  ) {
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    double lineHeight(TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: '0', style: base.merge(style)),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final h = painter.height;
      painter.dispose();
      return h;
    }

    return lineHeight(first) + lineHeight(second) <= height;
  }

  @override
  Widget build(BuildContext context) {
    final titleStyle = titleStyleOf(resolved);
    final title = resolved.displayTitle(date);
    final time = EditorText.describeTiming(
      resolved.placement.timing,
      withDays: false,
    );
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: decorationOf(color),
        padding: padding,
        child: LayoutBuilder(
          builder: (context, constraints) =>
              _holdsTwoLines(
                context,
                constraints.maxHeight,
                titleStyle,
                _timeStyle,
              )
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: titleStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      time,
                      style: _timeStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                )
              : Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: title, style: titleStyle),
                      TextSpan(text: ' · $time', style: _timeStyle),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
        ),
      ),
    );
  }
}

/// An event's colour: its label's, the accent, the cancelled grey.
Color _eventColor(EventOccurrence e, DocketRepository repository) {
  final label = e.labelId != null ? repository.getLabel(e.labelId!) : null;
  return AppColors.eventColor(label?.color, isCancelled: e.isCancelled);
}

/// The day's all-day events above the timeline: one row each in the order they
/// arrive, as wide as the grid's column beside an empty hour gutter, in the
/// look of a timed block, its title alone; a tap opens the occurrence. The
/// panel places it above the timeline's box, so the grid keeps its height and
/// the popup scrolls.
class AllDayRows extends StatelessWidget {
  const AllDayRows({
    required this.events,
    required this.date,
    required this.repository,
    super.key,
  });

  final List<EventOccurrence> events;
  final DateTime date;
  final DocketRepository repository;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      left: PopupConstants.hourLabelWidth,
      right: PopupConstants.eventBlockGap,
      bottom: UIConstants.spacingS,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, e) in events.indexed) ...[
          if (i > 0) const SizedBox(height: UIConstants.spacingXS),
          _AllDayRow(
            resolved: e,
            color: _eventColor(e, repository),
            date: date,
            onTap: () => OccurrenceNavigation.openEvent(
              context,
              occurrence: e,
              repository: repository,
            ),
          ),
        ],
      ],
    ),
  );
}

/// One of [AllDayRows].
class _AllDayRow extends StatelessWidget {
  const _AllDayRow({
    required this.resolved,
    required this.color,
    required this.date,
    required this.onTap,
  });

  final EventOccurrence resolved;
  final Color color;
  final DateTime date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      decoration: _EventBlock.decorationOf(color),
      padding: _EventBlock.padding,
      child: Text(
        resolved.displayTitle(date),
        style: _EventBlock.titleStyleOf(resolved),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
  );
}
