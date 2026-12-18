import 'package:material_ui/material_ui.dart';

import 'ui_constants.dart';

/// Semantic task status for color / display purposes.
///
/// Distinct from the data-layer `TaskStatus` enum (which is
/// `{pending, completed, skipped}` — no `overdue`, because overdue
/// isn't a stored status; it's a derived state for a pending task
/// whose scheduled date is in the past). Extending the data enum
/// with `overdue` would break exhaustive switches at every use site.
/// [SemanticStatus] is purpose-built for color/display and includes
/// the derived `overdue` state.
enum SemanticStatus {
  completed,
  skipped,
  overdue,
  pending;

  /// The [SemanticStatus] a status name names, or `null` when none does.
  /// The analytics colour resolver asks it for a series' `semanticTag`
  /// and, failing that, for a bucket key that names a status.
  ///
  /// Lookup is case-insensitive on the canonical English identifiers,
  /// not localization-aware.
  static SemanticStatus? fromName(String name) {
    switch (name.toLowerCase()) {
      case 'completed':
        return SemanticStatus.completed;
      case 'skipped':
        return SemanticStatus.skipped;
      case 'overdue':
        return SemanticStatus.overdue;
      case 'pending':
        return SemanticStatus.pending;
      default:
        return null;
    }
  }
}

/// Canonical color for a [SemanticStatus].
///
/// Use this when you have an enum value in hand (e.g. the analytics
/// mapper picking a series color from a `semanticTag`). Use the
/// static const fields on [AppColors] directly when you're in a
/// `const` expression — this function can't be const-evaluated.
Color statusColor(SemanticStatus s) {
  switch (s) {
    case SemanticStatus.completed:
      return AppColors.completed;
    case SemanticStatus.skipped:
      return AppColors.skipped;
    case SemanticStatus.overdue:
      return AppColors.overdue;
    case SemanticStatus.pending:
      return AppColors.pending;
  }
}

/// Color palette for the Docket app.
///
/// Warm journal aesthetic — aged paper, ink, and muted red accent.
/// This is the single source of truth for every color in the app,
/// including task status indicators and analytics chart colors.
abstract final class AppColors {
  // ── Backgrounds ──────────────────────────────────────────────────────────
  static const Color backgroundPrimary = Color(0xFFF5EFE0); // Warm sand
  static const Color cardBackground = Color(0xFFFFFDF7); // Cream white
  static const Color cardShadow = Color(0xFF5C4D40); // Warm dark brown
  static const Color dayPopupBackground = Color(0xFFFBF7EE); // Warm ivory

  // ── Text ─────────────────────────────────────────────────────────────────
  static const Color textPrimary = Color(0xFF2B2320); // Warm ink
  static const Color textSecondary = Color(0xFF8C7B6B); // Warm taupe

  // ── Accent ───────────────────────────────────────────────────────────────
  static const Color accentPrimary = Color(0xFFC85C51); // Rich muted red
  static const Color accentSecondary = Color(0xFFE8A594); // Warm rose-peach

  // ── Problems, warnings and destructive actions ───────────────────────────
  static const Color error = Color(0xFFF44336); // Material red
  static const Color errorSoft = Color(0xFFE57373); // Material red 300
  static const Color warning = Color(0xFFFF9800); // Material orange

  /// A control that deletes stored data: delete, reset, the end of a series,
  /// the settings' danger row. Removing an item from a draft the form saves or
  /// discards is not one, nor is a cancel (the day is marked, and reinstated
  /// from its page); the task rows' trash can alone keeps the colour in both
  /// its roles.
  static const Color destructive = Color(0xFFF44336);

  // ── Borders & subtle UI ──────────────────────────────────────────────────
  static const Color borderSubtle = Color(0xFFD1C7B8); // Intentional border
  static const Color ruledLineColor = Color(0xFFE0D5C5); // Faint ruled lines
  static const Color inputFieldBackground = Color(0xFFF7F2E8); // Paper indent

  // ── Navigation ───────────────────────────────────────────────────────────
  static const Color navigationIconDefault = Color(0xFFA89888); // Muted tan
  static const Color navigationIconSelected = Color(0xFF2B2320); // Ink

  // ── Calendar ─────────────────────────────────────────────────────────────
  static const Color calendarBackground = Color.fromARGB(
    255,
    250,
    236,
    199,
  ); // Warm ivory-yellow
  static const Color calendarGridLines = Color(0xFFC4B5A3); // Light tan
  static const Color calendarHeaderBackground = Color.fromARGB(
    255,
    237,
    203,
    146,
  ); // Parchment
  static const Color calendarDayText = Color(0xFF2B2320);
  static const Color calendarDayDisabledText = Color(0xFFBBAA99);

  // ── Task status indicators (canonical — used everywhere) ─────────────────
  // These are the single source of truth for status colors, referenced
  // from both the main UI (status pills, overdue rows, agenda sections)
  // and the analytics layer (chart segments, the overview's counts). `static
  // const` so they work inside `const` constructors like
  // `const TextStyle(color: AppColors.overdue)`. For lookups by enum
  // value, use the top-level `statusColor(SemanticStatus.x)`.
  static const Color completed = Color(0xFF6A9E6A); // Sage green
  static const Color skipped = Color(0xFFC9A84E); // Amber
  static const Color overdue = accentPrimary;
  static const Color pending = Color(0xFF8E8E8E); // Neutral grey
  static const Color cancelled = Color(0xFF8E8E8E); // Neutral grey

  /// An event's colour wherever one is drawn (a bar, a block, a card's edge):
  /// its [label]'s, the accent for an event without a label, and the cancelled
  /// grey on every surface once cancelled.
  static Color eventColor(Color? label, {required bool isCancelled}) =>
      isCancelled
      ? cancelled.withValues(alpha: UIConstants.opacityMedium)
      : label ?? accentSecondary;

  // ── Day popup timeline ───────────────────────────────────────────────────
  /// The line at the current clock: a pastel blue, apart from the warm
  /// palette so it reads as "now" and nothing else.
  static const Color currentTimeTimelineColor = Color(0xFF8FB3D9);

  /// A timed task's tab on the timeline: a shade under the popup's ivory,
  /// so the tab stands off the grid without weight.
  static const Color timelineTabBackground = Color(0xFFF5EFE0);

  // ── Foregrounds on fills, scrims ────────────────────────────────────
  /// Text and icons on an accent-filled control.
  static const Color onAccent = Color(0xFFFFFFFF);

  /// The ink on a light label chip.
  static const Color inkOnLight = Color(0xDD000000);

  /// The scrim under the day popup.
  static const Color scrim = Color(0xFF000000);

  // ── Analytics text ───────────────────────────────────────────────────
  static const Color analyticsTextDefault = Color(0xFF555555);
  static const Color analyticsTextMuted = Color(0xFF888888);
  static const Color analyticsTextFaint = Color(0xFF999999);

  // ── Analytics chart colors ───────────────────────────────────────────────
  /// The blue of the overview's Events count, the quick-create presets'
  /// icons and the review's chosen option.
  static const Color seriesPrimary = Color(0xFF6B9BD2); // Soft blue

  /// Palette for multi-series charts. Cycled via
  /// `palette[i % palette.length]` per series. Used as the fallback
  /// when a series has no `semanticTag` and its bucket key doesn't
  /// match a known status.
  static const seriesPalette = <Color>[
    Color(0xFF6B9BD2), // blue (matches seriesPrimary)
    Color(0xFFE8815C), // coral
    Color(0xFF6BC285), // green
    Color(0xFFD4A843), // amber
    Color(0xFF9B7DD4), // purple
    Color(0xFF5BBCBF), // teal
  ];

  /// The overview's Best streak count: the [completed] green, so a streak
  /// reads as positive.
  static const Color streakHighlight = completed;

  // ── Label colors: the swatch picker's palette ────────────────────────────
  static const List<Color> labelColorOptions = [
    Color(0xFFC85C51), // Red
    Color(0xFFE8A594), // Rose
    Color(0xFF6A9E6A), // Green
    Color(0xFFC9A84E), // Amber
    Color(0xFF6B9BD2), // Blue
    Color(0xFF9B8EC4), // Purple
    Color(0xFFE0976E), // Orange
    Color(0xFF5FADA0), // Teal
    Color(0xFFB8866E), // Brown
    Color(0xFF8E8E8E), // Grey
  ];
}
