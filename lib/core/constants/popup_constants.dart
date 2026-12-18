/// Constants for the day popup layout.
abstract final class PopupConstants {
  static const double popupScreenCoverage = 0.9;
  static const double popupPadding = 22.0;
  static const double popupBorderRadius = 20.0;

  /// The height of the embedded timeline's viewport inside the popup.
  /// The timeline renders a 24-hour canvas (24 × [hourSlotHeight]) with
  /// its own scroll; this height keeps it from dominating the notebook page.
  static const double timelineMaxHeight = 240.0;

  /// One hour of the timeline's grid, unscaled.
  static const double hourSlotHeight = 48.0;

  // ── The timeline's marks ────────────────────────────────────────────────
  /// The hour labels' column, and the gap between a label and the grid.
  static const double hourLabelWidth = 42.0;
  static const double hourLabelGap = 4.0;

  /// The hour grid's rule.
  static const double gridLineThickness = 0.5;

  /// An event block: its least height, the gap between side-by-side
  /// blocks, its left edge, its horizontal inner padding, and the wash of
  /// its colour behind the text.
  static const double eventBlockMinHeight = 24.0;
  static const double eventBlockGap = 2.0;
  static const double eventBlockEdge = 3.0;
  static const double eventBlockInset = 6.0;
  static const double eventBlockTint = 0.2;

  /// A timed task's tab: its inset from the right edge and its padding.
  static const double tabInset = 6.0;
  static const double tabPaddingHorizontal = 9.0;
  static const double tabPaddingVertical = 3.0;

  /// A timed task's dashed line at its due clock.
  static const double dueLineThickness = 1.5;
  static const double dueLineDash = 1.5;
  static const double dueLineGap = 3.0;

  /// The line at the current clock and its triangle.
  static const double currentTimeLineThickness = 1.5;
  static const double currentTimeMarkerSize = 8.0;

  /// Where the timeline opens on a day that is not today: this far above
  /// its first item, or above this clock when the day is empty.
  static const int timelineOpenLeadMinutes = 30;
  static const int timelineEmptyDayOpenMinutes = 8 * 60;

  /// Vertical rhythm for notebook ruled lines.
  ///
  /// Every note row and task title line in the day popup renders at this
  /// height, scaled by `ScaledLayout`. Matches
  /// [UIConstants.compactButtonHeight] so that task main rows align cleanly
  /// with the line grid.
  static const double notebookLineHeight = 32.0;
}
