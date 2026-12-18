import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';

/// A definition's archive: the day it was archived, and the two switches that
/// govern its completed days. While archived, the definition's completed days
/// are its only days, whenever they fall; every other day is hidden and
/// remembered, no reminder fires and nothing is overdue. [archivedOn] places
/// the pause that un-archiving lays over the archived span.
///
/// [hideFromCalendar] on: the completed days are not on the calendar or
/// the Agenda; off: they are shown greyed and read-only.
/// [hideFromAnalytics] on: the definition is excluded from analytics; off:
/// counted, never in a live streak. Both default on. A definition is
/// archived exactly when it carries one of these.
class ArchiveState {
  ArchiveState({
    required DateTime archivedOn,
    this.hideFromCalendar = true,
    this.hideFromAnalytics = true,
  }) : archivedOn = AppDateUtils.normalizeDate(archivedOn);

  factory ArchiveState.fromJson(
    Map<String, dynamic> json, [
    String path = '',
  ]) => ArchiveState(
    archivedOn: JsonReader.date(json, 'archivedOn', path),
    hideFromCalendar: JsonReader.boolean(json, 'hideFromCalendar', path),
    hideFromAnalytics: JsonReader.boolean(json, 'hideFromAnalytics', path),
  );

  final DateTime archivedOn;
  final bool hideFromCalendar;
  final bool hideFromAnalytics;

  Map<String, dynamic> toJson() => {
    'archivedOn': AppDateUtils.formatDay(archivedOn),
    'hideFromCalendar': hideFromCalendar,
    'hideFromAnalytics': hideFromAnalytics,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ArchiveState &&
          archivedOn == other.archivedOn &&
          hideFromCalendar == other.hideFromCalendar &&
          hideFromAnalytics == other.hideFromAnalytics;

  @override
  int get hashCode =>
      Object.hash(archivedOn, hideFromCalendar, hideFromAnalytics);

  @override
  String toString() =>
      'ArchiveState(${archivedOn.toIso8601String()}, '
      'calendar ${hideFromCalendar ? 'hidden' : 'shown'}, '
      'analytics ${hideFromAnalytics ? 'hidden' : 'counted'})';
}
