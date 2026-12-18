import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants/app_colors.dart';
import '../../../../../core/constants/ui_constants.dart';
import '../../../docket_source_catalog.dart';
import '../builder_compatibility.dart';
import '../selection_tile.dart';
import '../widget_builder_state.dart';

/// Step 2: pick a measure.
///
/// Three measure families:
///   - **Count**: how many records match the filters
///   - **Field aggregation**: sum / avg / min / max / distinct count of
///     a numeric, date, or duration field. The set of valid aggregations
///     is gated by the field type.
///   - **Streak** (tasks source only): per-task current and longest
///     streak. The state answers `NoDateRange` for a streak, so the user
///     can never reach an invalid streak + date-range combination, and
///     picking streak seeds `DocketSourceCatalog.liveStreakFilters` (live
///     series, the cancelled left out) — visible and removable in the
///     filters step.
class MeasureStep extends StatelessWidget {
  const MeasureStep({
    required this.state,
    required this.sources,
    required this.onChanged,
    super.key,
  });

  final WidgetBuilderState state;
  final List<SourceDef> sources;
  final VoidCallback onChanged;

  SourceDef get source =>
      sources.firstWhere((s) => s.sourceId == state.sourceId);

  @override
  Widget build(BuildContext context) {
    final aggregatableFields = source.fields
        .where((f) => f.aggregatable)
        .toList();
    final isCount = state.measure is CountMeasure;
    final fieldMeasure = state.measure is FieldMeasure
        ? state.measure as FieldMeasure
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'What do you want to compute? Count records, aggregate a '
          'field, or compute streaks.',
          style: TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingL),

        // Count
        SelectionTile(
          label: 'Count records',
          subtitle: 'How many ${source.displayName.toLowerCase()}?',
          icon: Icons.numbers,
          selected: isCount,
          onTap: () {
            state.setMeasure(const CountMeasure());
            onChanged();
          },
        ),

        // Field measures
        if (aggregatableFields.isNotEmpty) ...[
          const SizedBox(height: UIConstants.spacingS),
          const Text(
            'Aggregate a field',
            style: TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: UIConstants.spacingXS),
          for (final field in aggregatableFields)
            for (final agg in BuilderCompatibility.aggregationsFor(
              field.fieldType,
            ))
              SelectionTile(
                label: '${_aggLabel(agg)} of ${field.displayName}',
                icon: Icons.functions,
                selected:
                    fieldMeasure != null &&
                    fieldMeasure.fieldRef == field.ref &&
                    fieldMeasure.aggregation == agg,
                onTap: () {
                  state.setMeasure(
                    FieldMeasure(fieldRef: field.ref, aggregation: agg),
                  );
                  onChanged();
                },
              ),
        ],

        // Streak (only for tasks source which has the required fields)
        if (state.sourceId == DocketSourceCatalog.tasksSourceId) ...[
          const SizedBox(height: UIConstants.spacingS),
          SelectionTile(
            label: 'Compute streaks',
            subtitle: 'Per-task current and longest streak',
            icon: Icons.local_fire_department,
            selected: state.measure is StreakMeasure,
            onTap: () {
              // setMeasure seeds the live-series filters; the state answers
              // the streak's date range itself.
              state.setMeasure(DocketSourceCatalog.taskStreak());
              onChanged();
            },
          ),
        ],
      ],
    );
  }

  String _aggLabel(FieldAggregation a) {
    return switch (a) {
      SumAgg() => 'Sum',
      AverageAgg() => 'Average',
      MinAgg() => 'Min',
      MaxAgg() => 'Max',
      DistinctCountAgg() => 'Distinct count',
      PercentileAgg(p: final p) => 'P${(p * 100).round()}',
    };
  }
}
