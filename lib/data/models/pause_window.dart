import '../../shared/utils/date_utils.dart';
import '../json_reader.dart';

/// A contiguous range of calendar days on which a recurring task or
/// event is paused.
///
/// [start] and [end] are calendar days (normalized to midnight), both
/// inclusive. An occurrence is hidden when the day it lands on — after every
/// rule and move, a multi-day span by its start day — falls inside any range; a
/// completed occurrence stays. [end] may be null, making the range open-ended
/// from [start] onward until it is closed; [end], when set, must not precede
/// [start] — the constructor enforces it.
///
/// A definition's paused ranges are stored as entered: they are never
/// merged, and overlapping ranges are legal. A date is paused when any
/// range contains it, so overlap simply means redundant coverage.
class PauseWindow {
  PauseWindow({required DateTime start, DateTime? end})
    : start = AppDateUtils.normalizeDate(start),
      end = end == null ? null : AppDateUtils.normalizeDate(end) {
    final rangeEnd = this.end;
    if (rangeEnd != null && rangeEnd.isBefore(this.start)) {
      throw ArgumentError.value(end, 'end', 'must not precede start');
    }
  }

  factory PauseWindow.fromJson(Map<String, dynamic> json, [String path = '']) =>
      JsonReader.guarded(
        path,
        () => PauseWindow(
          start: JsonReader.date(json, 'start', path),
          end: JsonReader.optionalDate(json, 'end', path),
        ),
      );

  /// First hidden day (inclusive).
  final DateTime start;

  /// Last hidden day (inclusive), or null for an open-ended range.
  final DateTime? end;

  bool get isOpenEnded => end == null;

  /// Whether [day] falls inside this range (inclusive on both ends).
  bool containsDate(DateTime day) {
    final normalized = AppDateUtils.normalizeDate(day);
    if (normalized.isBefore(start)) return false;
    final rangeEnd = end;
    return rangeEnd == null || !normalized.isAfter(rangeEnd);
  }

  Map<String, dynamic> toJson() => {
    'start': AppDateUtils.formatDay(start),
    'end': end == null ? null : AppDateUtils.formatDay(end!),
  };

  /// Applies a resume on [resumeDay] to [windows]: every window containing
  /// [resumeDay] is trimmed to end the day before it, and a window the trim
  /// empties is dropped. Windows that do not contain [resumeDay] pass
  /// through unchanged, so ranges scheduled for later days are unaffected.
  static List<PauseWindow> resumedAt(
    List<PauseWindow> windows,
    DateTime resumeDay,
  ) {
    final day = AppDateUtils.normalizeDate(resumeDay);
    final result = <PauseWindow>[];
    for (final window in windows) {
      if (!window.containsDate(day)) {
        result.add(window);
        continue;
      }
      final trimmedEnd = AppDateUtils.addDays(day, -1);
      if (trimmedEnd.isBefore(window.start)) continue;
      result.add(PauseWindow(start: window.start, end: trimmedEnd));
    }
    return result;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PauseWindow && start == other.start && end == other.end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() =>
      'PauseWindow(${start.toIso8601String()} – '
      '${end?.toIso8601String() ?? 'open'})';
}
