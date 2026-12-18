import '../../data/models/occurrence.dart';

/// The order a day's occurrences are listed in on every surface: tasks with no
/// time first, then by their due clock; on the Agenda the all-day events follow
/// the date-only tasks, and the timed events and tasks share one order by
/// clock. Cancelled tasks come last: after the live tasks, and on the Agenda
/// after everything else that day; events keep their order. Ties keep the order
/// they arrive in.
abstract final class DayOrder {
  /// [tasks] with the date-only ones first, then by due clock; the
  /// cancelled ones after the live ones, in the same order.
  static List<TaskOccurrence> tasks(Iterable<TaskOccurrence> tasks) {
    final ordered = _stable(tasks, (t) => t.placement.startMinutes ?? -1);
    return [
      ...ordered.where((t) => !t.isCancelled),
      ...ordered.where((t) => t.isCancelled),
    ];
  }

  /// The Agenda's order for [date]: date-only tasks, all-day events, the
  /// timed events and tasks together by their clock on that day, then the
  /// cancelled tasks in their [tasks] order.
  static List<Occurrence> agenda(
    DateTime date,
    Iterable<EventOccurrence> events,
    Iterable<TaskOccurrence> tasks,
  ) {
    final live = tasks.where((t) => !t.isCancelled);
    return [
      ...live.where((t) => t.placement.isAllDay),
      ...events.where((e) => e.placement.isAllDay),
      ..._stable([
        ...events.where((e) => !e.placement.isAllDay),
        ...live.where((t) => !t.placement.isAllDay),
      ], (o) => o.placement.segmentOn(date)!.startMinutes),
      ...DayOrder.tasks(tasks.where((t) => t.isCancelled)),
    ];
  }

  /// [items] sorted by [key], equal keys keeping their order.
  static List<T> _stable<T>(Iterable<T> items, int Function(T) key) {
    final indexed = items.toList().asMap().entries.toList()
      ..sort((a, b) {
        final byKey = key(a.value).compareTo(key(b.value));
        return byKey != 0 ? byKey : a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }
}
