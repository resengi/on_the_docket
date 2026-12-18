import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

/// The displays for a result shape ([displaysFor]), the aggregations for a
/// field type ([aggregationsFor]) and the filter operators for a field
/// type ([filterOperatorsFor]), as the display, measure and filters steps
/// offer them.
///
/// Not the validator: `WidgetBuilderState.validate` runs the analytics core's
/// validator on the complete payload, and the last step's Save waits on it.
abstract class BuilderCompatibility {
  BuilderCompatibility._();

  /// Display options the builder can offer for a given result shape.
  ///
  /// Constraints enforced here:
  ///   1. The option's result shape must match what `buildPayload`
  ///      produces (a `SingleQuerySpec`), so no paired-only display is
  ///      offered.
  ///   2. Multi-series displays — stacked bar and multi-line —
  ///      are available when both `groupBy` and `secondaryGroupBy`
  ///      are set.
  ///   3. [streak] widens the table shape with the leaderboard
  ///      layout (entity id hidden, friendly headers). Offered
  ///      first since it's the right default for streak results;
  ///      the raw table remains available.
  static List<DisplayOption> displaysFor(
    ResultShape shape, {
    bool streak = false,
  }) {
    switch (shape) {
      case ResultShape.scalar:
        return const [_scalarBigNumber];
      case ResultShape.series:
        return const [_seriesBar, _seriesLine];
      case ResultShape.table:
        return streak
            ? const [_tableStreakLeaderboard, _tableTable]
            : const [_tableTable];
      case ResultShape.multiSeries:
        return const [_multiStackedBar, _multiLine];
      case ResultShape.pairedSeries:
        // Unreachable from the builder: `buildPayload` only emits
        // `SingleQuerySpec`.
        return const [];
      case ResultShape.multiMeasureSeries:
        // Unreachable from the builder: `buildQuerySpec` always emits a
        // single measure, and multi-measure series require N>1. Offer
        // nothing, same as the paired case above.
        return const [];
    }
  }

  /// Aggregations the builder can offer for a field of [type]: of the five
  /// it offers, those the core's `FieldAggregation.compatibleWith` accepts,
  /// the table the validator itself consults.
  static List<FieldAggregation> aggregationsFor(FieldType type) => const [
    SumAgg(),
    AverageAgg(),
    MinAgg(),
    MaxAgg(),
    DistinctCountAgg(),
  ].where((a) => a.compatibleWith(type)).toList();

  /// Filter operators the builder can offer for a given field type.
  ///
  /// The core validator's operator table (`_operatorCompatible`, private to
  /// analytics_toolkit) less `inList`.
  ///
  /// `inList` is offered for no type: a `FieldDef` lists no values to pick
  /// from.
  static List<FilterOperator> filterOperatorsFor(FieldType type) {
    switch (type) {
      case FieldType.string:
      case FieldType.enumeration:
        return const [FilterOperator.equals, FilterOperator.notEquals];
      case FieldType.boolean:
        return const [FilterOperator.equals, FilterOperator.notEquals];
      case FieldType.integer:
      case FieldType.double:
      case FieldType.duration:
      case FieldType.dateTime:
        return const [
          FilterOperator.equals,
          FilterOperator.notEquals,
          FilterOperator.lessThan,
          FilterOperator.lessThanOrEqual,
          FilterOperator.greaterThan,
          FilterOperator.greaterThanOrEqual,
        ];
    }
  }
}

/// A display option the builder can offer in the display step.
class DisplayOption {
  const DisplayOption({
    required this.id,
    required this.label,
    required this.icon,
    this.subtitle,
  });

  final String id;
  final String label;
  final String? subtitle;
  final IconData icon;
}

// Display option constants. Defined at module scope so `displaysFor`
// can return `const` lists — that keeps the call cheap even if a
// builder step rebuilds constantly.
//
// Drift invariant: every `id` below must match the canonical name of a
// `HandDrawnVisualizationKind` value from `hand_drawn_analytics` —
// `HandDrawnVisualizationKind.<kind>.canonicalName`. The id flows
// unchanged through `DisplaySpec.displayType` into persisted JSON, then
// back through `HandDrawnVisualizationKind.resolve(...)` at render
// time; a typo here would silently fall through to "unrecognized
// display type" at runtime. The string form is deliberate (the
// toolkit's `DisplaySpec.displayType` is a `String` at the API
// boundary); nothing checks the constants below against the enum.
const _scalarBigNumber = DisplayOption(
  id: 'bigNumber',
  label: 'Big number',
  subtitle: 'A single value, large and bold',
  icon: Icons.numbers,
);
const _seriesBar = DisplayOption(
  id: 'bar',
  label: 'Bar chart',
  subtitle: 'One bar per bucket',
  icon: Icons.bar_chart,
);
const _seriesLine = DisplayOption(
  id: 'line',
  label: 'Line chart',
  subtitle: 'Best for time-based data',
  icon: Icons.show_chart,
);
const _multiStackedBar = DisplayOption(
  id: 'stackedBar',
  label: 'Stacked bar',
  subtitle: 'Stacked segments per bucket',
  icon: Icons.stacked_bar_chart,
);
const _multiLine = DisplayOption(
  id: 'multiLine',
  label: 'Multi-line',
  subtitle: 'One line per breakdown value',
  icon: Icons.show_chart,
);
const _tableTable = DisplayOption(
  id: 'table',
  label: 'Table',
  subtitle: 'Sortable rows and columns',
  icon: Icons.table_chart,
);
const _tableStreakLeaderboard = DisplayOption(
  id: 'streakLeaderboard',
  label: 'Streak leaderboard',
  subtitle: 'Ranked by current streak, friendly headers',
  icon: Icons.emoji_events,
);
