import '../../shared/utils/day_order.dart';
import '../models/day_note.dart';
import '../models/occurrence.dart';
import '../models/occurrence_records.dart';

/// One calendar day as the day, agenda, and Plans surfaces render it:
/// canonical occurrences split by kind, plus notes.
class DayData {
  const DayData({
    required this.date,
    required this.events,
    required this.tasks,
    required this.notes,
  });

  final DateTime date;
  final List<EventOccurrence> events;
  final List<TaskOccurrence> tasks;
  final List<DayNote> notes;

  /// Split by the task's current type, as the Plans list is.
  List<TaskOccurrence> get recurringTasks =>
      tasks.where((t) => t.definition.isRecurring).toList();
  List<TaskOccurrence> get oneOffTasks =>
      tasks.where((t) => t.definition.isOneOff).toList();

  /// The Agenda's order for this day (see [DayOrder.agenda]).
  List<Occurrence> get inAgendaOrder => DayOrder.agenda(date, events, tasks);

  bool get isEmpty => events.isEmpty && tasks.isEmpty && notes.isEmpty;

  DayData copyWith({
    List<EventOccurrence>? events,
    List<TaskOccurrence>? tasks,
  }) => DayData(
    date: date,
    events: events ?? this.events,
    tasks: tasks ?? this.tasks,
    notes: notes,
  );

  /// This day without its cancelled occurrences: what the day popup and the
  /// Agenda show while the Settings switch "Show Cancelled Occurrences" is off.
  DayData get withoutCancelled => copyWith(
    events: events.where((e) => e.isLive).toList(),
    tasks: tasks.where((t) => t.isLive).toList(),
  );
}

/// Compact task info for a month-grid cell: a task occurrence's name, status
/// and placement, and whether it is cancelled. Whether it is overdue is judged
/// by the cell at build, from the placement and the clock.
class CellTaskInfo {
  const CellTaskInfo({
    required this.name,
    required this.status,
    required this.placement,
    required this.isCancelled,
    this.hasNote = false,
    this.isArchived = false,
  });

  final String name;
  final TaskStatus status;
  final Placement placement;
  final bool isCancelled;
  final bool hasNote;

  /// Overdue at [now], as [TaskOccurrence.isOverdue] judges it: pending,
  /// not cancelled, and past due.
  bool isOverdue(DateTime now) =>
      TaskOccurrence.overdue(status, placement, now, isLive: !isCancelled);

  /// The task is archived: this is one of its completed days, shown greyed and
  /// read-only.
  final bool isArchived;
}

/// One event's bar in a month-grid cell: its label's colour, null for an
/// event without a label, and whether it is cancelled.
class CellEventInfo {
  const CellEventInfo({required this.labelColor, required this.isCancelled});

  final int? labelColor;
  final bool isCancelled;
}

/// A month-grid cell: the day's task and event occurrences, the cancelled
/// ones included, and whether the day has notes.
class DaySummary {
  const DaySummary({
    this.tasks = const [],
    this.events = const [],
    this.hasNotes = false,
  });

  final List<CellTaskInfo> tasks;
  final List<CellEventInfo> events;
  final bool hasNotes;

  /// This day without its cancelled occurrences: what a cell shows while the
  /// Settings switch "Show Cancelled Occurrences" is off, as
  /// [DayData.withoutCancelled] is for the day's lists.
  DaySummary get withoutCancelled => DaySummary(
    tasks: tasks.where((t) => !t.isCancelled).toList(),
    events: events.where((e) => !e.isCancelled).toList(),
    hasNotes: hasNotes,
  );
}

/// Overdue task occurrences grouped by their placement day.
class OverdueTaskGroup {
  const OverdueTaskGroup({required this.date, required this.tasks});

  final DateTime date;
  final List<TaskOccurrence> tasks;

  int get count => tasks.length;
}

List<OverdueTaskGroup> groupOverdueTasks(List<TaskOccurrence> tasks) {
  final grouped = <DateTime, List<TaskOccurrence>>{};
  for (final t in tasks) {
    grouped.putIfAbsent(t.placement.startDay, () => []).add(t);
  }
  final dates = grouped.keys.toList()..sort();
  return [for (final d in dates) OverdueTaskGroup(date: d, tasks: grouped[d]!)];
}
