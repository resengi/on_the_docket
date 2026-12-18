import 'package:material_ui/material_ui.dart';

/// A time of day as minutes since midnight and back, the editing surfaces'
/// one clock conversion; the end arithmetic lives in `DraftTiming`.
abstract final class ClockMath {
  static int timeOfDayToMinutes(TimeOfDay t) => t.hour * 60 + t.minute;

  static TimeOfDay minutesToTimeOfDay(int minutes) =>
      TimeOfDay(hour: minutes ~/ 60 % 24, minute: minutes % 60);
}
