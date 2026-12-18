/// App-wide constants for the Docket app.
abstract final class AppConstants {
  // ── Navigation ───────────────────────────────────────────────────────────
  static const double navBarHeight = 65;
  static const double navIconHeight = 20;

  // ── Undo ─────────────────────────────────────────────────────────────────
  /// How long an undo is offered: its bar shows until the action expires.
  static const Duration undoExpiry = Duration(seconds: 5);

  // ── Defaults ─────────────────────────────────────────────────────────────
  static const int defaultMaxAnimatedMonths = 12;
  static const int whatsOnTheDocketDefaultMinutes = 480; // 8:00 AM
  static const int overdueNudgeDefaultMinutes = 1260; // 9:00 PM
  static const int daysBeforeReminderDefaultMinutes = 1200; // 8:00 PM

  /// The clock a form starts a new time at.
  static const int defaultClockMinutes = 540; // 9:00 AM

  /// How long a new timed event is: its end is its start plus this.
  static const int defaultEventDurationMinutes = 60;

  /// How far from today a first-party date picker lets the user reach,
  /// in either direction. A UI bound only: never a generation horizon or
  /// a semantic limit on stored dates.
  static const int datePickerYearsFromToday = 100;

  /// Reminder choices available when adding reminders to events and tasks.
  static const Map<int, String> reminderChoices = {
    0: 'At time of event',
    5: '5 min',
    10: '10 min',
    15: '15 min',
    30: '30 min',
    60: '1 hour',
    120: '2 hours',
    1440: '1 day',
  };
}

/// Animation timing constants.
abstract final class AnimationConstants {
  static const Duration popupExpandDuration = Duration(milliseconds: 350);

  /// A part of the UI coming into view and going away again, at the framework's
  /// bottom sheet timings: the timeline's "N tasks due" list, and anything that
  /// reveals the same way.
  static const Duration revealDuration = Duration(milliseconds: 250);
  static const Duration hideDuration = Duration(milliseconds: 200);
  static const Duration searchDebounce = Duration(milliseconds: 300);

  /// The quick-create page's step switch.
  static const Duration stepSwitchDuration = Duration(milliseconds: 200);

  /// The calendar's month flip.
  static const Duration monthFlipDuration = Duration(milliseconds: 400);

  /// How far, in degrees, a month's page held by a swipe leans toward a pull
  /// at a slant.
  static const double monthFlipMaxLeanAngle = 30;

  /// The share of a month's page, in from its free edge, where a swipe takes
  /// the page by that edge.
  static const double monthFlipFreeEdgeGrip = 0.25;

  /// A swiped row settling open or closed.
  static const Duration swipeSnapDuration = Duration(milliseconds: 220);
}
