import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../utils/date_utils.dart';

/// The clock the user interface reads: the current minute and the current
/// day, as local wall time, each published when it changes.
///
/// [minute] holds the current minute, seconds zero, and changes at every
/// minute boundary. [day] holds the current day and changes only when the
/// day does. A standing presentation listens to the one it depends on and
/// takes `now` from its value; a read made at a tap, and a read that stamps
/// an event, go through [AppDateUtils.now], the one clock this one ticks
/// from.
///
/// The ticks stop while the app is not resumed and start again, from the
/// current time, when it is. The clock must outlive every listener; the
/// calendar's controller is one.
class UIClock {
  UIClock() : _minute = ValueNotifier(_currentMinute()) {
    _day = ValueNotifier(AppDateUtils.normalizeDate(_minute.value));
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycleChange);
    _arm();
  }

  final ValueNotifier<DateTime> _minute;
  late final ValueNotifier<DateTime> _day;
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;

  /// The current minute, with seconds zero; a new value at every minute
  /// boundary.
  ValueListenable<DateTime> get minute => _minute;

  /// The current day, at midnight; a new value only when the day changes.
  ValueListenable<DateTime> get day => _day;

  static DateTime _currentMinute() {
    final now = AppDateUtils.now();
    return DateTime(now.year, now.month, now.day, now.hour, now.minute);
  }

  /// Publishes the current minute and day, then waits for the next
  /// boundary. Armed from the wall clock each time, so a late tick does not
  /// accumulate.
  void _tick() {
    final current = _currentMinute();
    _minute.value = current;
    _day.value = AppDateUtils.normalizeDate(current);
    _arm();
  }

  void _arm() {
    _timer?.cancel();
    final now = AppDateUtils.now();
    final next = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute + 1,
    );
    _timer = Timer(next.difference(now), _tick);
  }

  void _onLifecycleChange(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _tick();
    } else {
      _timer?.cancel();
    }
  }

  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    _minute.dispose();
    _day.dispose();
  }
}
