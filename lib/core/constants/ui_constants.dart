import 'package:material_ui/material_ui.dart';

/// Spacing and sizing constants used across the app.
abstract final class UIConstants {
  // ── Card ─────────────────────────────────────────────────────────────────
  static const double cardBorderRadius = 12.0;
  static const double cardShadowSpread = 2.0;
  static const double cardShadowBlur = 2.0;
  static const Offset cardShadowOffset = Offset(-5, 5);
  static const double cardShadowOpacity = 0.35;

  // ── Interactive ──────────────────────────────────────────────────────────
  static const double chipHeight = 28.0;
  static const double chipBorderRadius = 14.0;

  // ── Typography ─────────────────────────────────────────────────────────
  /// The small texts: a calendar cell's task titles and an event block's
  /// time line (micro); a badge, a timeline tab, an hour label (badge).
  static const double fontSizeMicro = 9.0;
  static const double fontSizeBadge = 10.0;
  static const double fontSizeXS = 11.0;
  static const double fontSizeSmall = 12.0;
  static const double fontSizeCompact = 13.0;
  static const double fontSizeBody = 14.0;
  static const double fontSizeMedium = 16.0;

  // ── Label dot ──────────────────────────────────────────────────────────
  static const double eventDotSize = 6.0;

  // ── Spacing scale ──────────────────────────────────────────────────────
  static const double spacingXXS = 2.0;
  static const double spacingXS = 4.0;
  static const double spacingS = 8.0;
  static const double spacingM = 12.0;
  static const double spacingL = 16.0;
  static const double spacingXL = 20.0;
  static const double spacingXXL = 24.0;

  /// Page margin for ruled notebook sections: content is inset this far
  /// from each edge while the rules span the full width beneath.
  static const double notebookPageMargin = spacingS;

  /// Gap between a small icon and its adjacent text label (e.g. inline
  /// option buttons, overdue rows, compact list items).
  static const double iconTextGap = 6.0;

  /// Between the stacked or side-by-side parts of one row or block: a field
  /// label and its body, the review's decision cells, a row and its note
  /// editor, a label row and its swatches.
  static const double partGap = 6.0;

  // ── Border radii ───────────────────────────────────────────────────────
  static const double radiusSmall = 4.0;
  static const double radiusMedium = 8.0;
  static const double radiusLarge = 12.0;

  // ── Icon sizes ─────────────────────────────────────────────────────────
  static const double iconSizeXS = 12.0;
  static const double iconSizeS = 14.0;
  static const double iconSizeM = 16.0;
  static const double iconSizeL = 20.0;
  static const double iconSizeXL = 24.0;

  /// The least tap box of a bare icon button in a row.
  static const double iconButtonTapTarget = 28.0;

  /// The painted side of a task row's status square: the day popup's, the
  /// Agenda's and the overdue rows'.
  static const double taskStatusSquareSize = 14.0;

  /// A one-pixel stroke: a pill's outline, a divider between names.
  static const double strokeThin = 1.0;

  // ── Compact controls ───────────────────────────────────────────────────
  static const double compactButtonHeight = 32.0;

  // ── The review's decisions ──
  /// The field-name column beside the two value cells.
  static const double decisionLabelWidth = 68.0;

  /// The label box of a form's inline rows (Date, Starts, Ends, Duration),
  /// sized for "Duration" so the values align.
  static const double fieldLabelWidth = 72.0;

  /// The label box of the occurrence page's time line, sized for "Starts"
  /// so the two clocks and "Make all-day" share the line; the Agenda row's
  /// time column, the same width.
  static const double clockLabelWidth = 56.0;

  /// The label box of a short inline label ("Due", a date row's default),
  /// the narrowest of the three.
  static const double shortLabelWidth = 44.0;

  /// A value cell's least height, so single-line and two-line cells match.
  static const double decisionCellMinHeight = 48.0;

  /// The Both strip's least height.
  static const double decisionStripMinHeight = 30.0;

  /// The line down the left of a block of rows that belong together.
  static const double decisionGutterWidth = 2.0;

  /// A value cell's inner padding; the field label's top offset is the
  /// same, so the label's first line sits level with the cell's.
  static const double decisionCellPadding = 10.0;

  /// A value cell's border, and the chosen cell's heavier one.
  static const double decisionCellBorderWidth = 1.0;
  static const double decisionCellBorderWidthChosen = 1.5;

  // ── Hand-drawn strokes ──
  /// The thin hand-drawn divider between rows that belong together (the
  /// day popup's footer, the review's decisions).
  static const double dividerThicknessThin = 0.5;

  /// The day popup's heading rule, under its header and between its tasks and
  /// its events, and the space below it under the header.
  static const double popupRuleThickness = 1.2;
  static const double popupRuleIrregularity = 2.0;
  static const double popupHeaderRuleGap = 14.0;

  /// A hand-drawn action button's frame and inner padding.
  static const double actionButtonStrokeWidth = 1.5;
  static const double actionButtonIrregularity = 2.0;
  static const EdgeInsets actionButtonPadding = EdgeInsets.symmetric(
    vertical: 10.0,
    horizontal: 8.0,
  );

  /// A hand-drawn card's or panel's frame (the event card, the day popup's
  /// timeline panel).
  static const double cardIrregularity = 2.0;

  /// The Plans page's hand-drawn buttons (the view tabs, "hide completed"):
  /// the frame when chosen and when not, and its irregularity.
  static const double plansButtonStrokeSelected = 1.8;
  static const double plansButtonStroke = 1.2;
  static const double plansButtonIrregularity = 2.5;

  /// An analytics table's hand-drawn dividers.
  static const double tableDividerIrregularity = 3.0;

  /// The calendar grid's lines.
  static const double calendarGridLineWidth = 0.5;

  /// A selection tile's frame when chosen; [strokeThin] when not.
  static const double selectionTileBorderSelected = 2.0;
  static const EdgeInsets compactButtonPadding = EdgeInsets.symmetric(
    horizontal: 16,
  );

  // ── Common opacities ───────────────────────────────────────────────────
  static const double opacityFaint = 0.08;
  static const double opacitySubtle = 0.12;
  static const double opacityLight = 0.15;

  /// The wash of a status colour behind a timed task's badge and tab.
  static const double opacityStatusWash = 0.18;
  static const double opacityMedium = 0.5;
  static const double opacityMuted = 0.7;

  /// Fade applied to whole cards in the historical sections of the Plans
  /// list (Prior Events, Ended Recurring Tasks, Archived), to an archived
  /// task's rows, and to an archived definition's read-only fields.
  static const double opacityInactiveSection = 0.6;

  // ── FAB spacing ────────────────────────────────────────────────────────
  static const double fabInset = 12.0;

  // ── Type scale, the rest ────────────────────────────────────────────────
  /// The calendar cell's overflow count ("… / 5"), and its compact form.
  static const double fontSizeCellOverflow = 8.0;
  static const double fontSizeCellOverflowCompact = 7.0;

  /// A row's title and an empty state's message.
  static const double fontSizeBodyLarge = 15.0;

  /// A sheet's or a step's title.
  static const double fontSizeSheetTitle = 17.0;

  /// A page title: the app bar's, a popup's, a picker's.
  static const double fontSizeTitle = 18.0;

  /// A page's display heading (the analytics page, the occurrence page).
  static const double fontSizeDisplay = 22.0;

  /// The overview card's primary value.
  static const double fontSizeOverviewValue = 26.0;

  /// A small section label's tracking (the analytics page's headings).
  static const double letterSpacingLabel = 0.6;

  /// A recovery key's tracking, keeping similar characters apart.
  static const double recoveryKeyLetterSpacing = 1.5;

  /// A recovery key's line height, for a key that wraps onto two lines.
  static const double recoveryKeyLineHeight = 1.5;

  /// A single-line text's line height as a multiple of its font size (the
  /// day cell's status glyph).
  static const double lineHeightSingle = 1.0;

  // ── Icon sizes, the rest ────────────────────────────────────────────────
  /// The calendar cell's marks.
  static const double iconSizeXXS = 10.0;

  /// An action icon in a row or a field: add, close, calendar, check.
  static const double iconSizeAction = 18.0;

  /// A toolbar icon: the Plans sort menu, the calendar header's today
  /// button, the overdue popup's warning icon.
  static const double iconSizeToolbar = 22.0;

  /// A preset card's glyph on the quick-create page.
  static const double iconSizePreset = 28.0;

  /// An empty state's illustration.
  static const double iconSizeEmptyState = 48.0;

  // ── Spacing, the rest ───────────────────────────────────────────────────
  /// The calendar cell's one-pixel insets.
  static const double spacingHairline = 1.0;
  static const double spacingSM = 10.0;
  static const double spacingML = 14.0;
  static const double spacingXXXL = 32.0;

  /// Under a page's last section, before its bottom edge.
  static const double spacingSection = 40.0;

  /// An empty state's and a popup's outer inset.
  static const double spacingHuge = 48.0;

  /// Room at the end of a list for the floating action button.
  static const double listBottomClearance = 80.0;

  /// Between the overdue badge's icon and its count.
  static const double badgeIconGap = 3.0;

  /// A one-line icon's nudge down to its text.
  static const double iconOpticalNudge = 3.0;

  /// A chip's gap from its neighbour.
  static const double chipGap = 6.0;

  /// A badge's margin and inner padding (the card badge, the header's
  /// overdue badge, the due-time badge), and the due-time badge's corner
  /// radius.
  static const double badgeInset = 6.0;
  static const double badgeRadius = 6.0;

  /// Under a section heading.
  static const double headingGap = 6.0;

  /// The date-range chip's padding.
  static const double rangeChipPaddingHorizontal = 14.0;
  static const double rangeChipPaddingVertical = 7.0;

  // ── Strokes and radii, the rest ─────────────────────────────────────────
  /// A divider drawn at one pixel with no space around it.
  static const double dividerHeightTight = 1.0;

  /// The border of a selected chip or month.
  static const double strokeSelected = 1.5;

  /// The border of a selected colour swatch.
  static const double swatchSelectedBorder = 2.0;

  /// A progress indicator's ring.
  static const double progressStrokeWidth = 2.0;

  /// A card's hand-drawn frame.
  static const double cardStrokeWidth = 1.2;

  /// A raised surface: a dragged card, the checklist editor's handle.
  static const double elevationRaised = 2.0;

  /// The colour edge of an Agenda row and of an overdue row: its width on
  /// both, its height and radius on the overdue row (the Agenda's is the
  /// row's left border).
  static const double edgeBarWidth = 3.0;
  static const double edgeBarHeight = 16.0;
  static const double radiusEdgeBar = 1.5;
  static const double radiusTiny = 2.0;
  static const double radiusTile = 6.0;
  static const double radiusPill = 10.0;
  static const double radiusChipLarge = 16.0;

  // ── Per-widget dimensions ───────────────────────────────────────────────
  static const double swatchSizeSmall = 14.0;
  static const double swatchSizeMedium = 16.0;
  static const double swatchSize = 20.0;
  static const double progressIndicatorSize = 20.0;
  static const double settingsIconBox = 18.0;
  static const double settingsSliderWidth = 140.0;
  static const double sheetHandleWidth = 36.0;
  static const double sheetHandleHeight = 4.0;
  static const double filterBarHeight = 36.0;

  /// The square the day popup opens from when its cell is not on screen.
  static const double dayPopupFallbackOriginSize = 40.0;
  static const double eventCardBarWidth = 4.0;
  static const double eventCardBarHeight = 40.0;
  static const double overviewCardHeight = 80.0;
  static const double yearPickerWidth = 200.0;
  static const double yearPickerHeight = 300.0;
  static const double monthPickerWidth = 280.0;
  static const double timePickerHeight = 280.0;
  static const double suggestionListMaxHeight = 240.0;
  static const double overdueSectionMaxHeight = 260.0;
  static const double overduePopupMaxWidth = 400.0;
  static const double overduePopupMaxHeight = 500.0;

  /// A calendar cell's event bar.
  static const double cellEventBarHeight = 4.0;

  /// An Agenda row's margin above and below.
  static const double agendaRowMarginVertical = 3.0;

  /// The unsaved-changes bar when shown.
  static const double unsavedBarHeight = 52.0;

  /// A year row in the year picker, and its scroll offset per year.
  static const double yearPickerItemExtent = 48.0;

  /// A month cell's width to its height in the month picker.
  static const double monthPickerCellAspect = 2.2;

  /// Colour swatches: the label editor's, the picker's default, and the gap
  /// between swatches.
  static const double swatchSizeLarge = 24.0;
  static const double swatchSizePicker = 28.0;
  static const double swatchGap = 6.0;

  // ── Opacities, the rest ─────────────────────────────────────────────────
  static const double opacityHairline = 0.06;
  static const double opacityWash = 0.1;
  static const double opacityTint = 0.2;
  static const double opacityChipFill = 0.25;
  static const double opacitySoft = 0.3;
  static const double opacityDim = 0.4;
  static const double opacityStrong = 0.8;
  static const double opacityTextSoft = 0.85;

  /// A day outside the shown month, on the cell and in the header.
  static const double opacityOtherMonth = 0.35;
}
