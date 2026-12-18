import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants/app_colors.dart';
import '../../../../../core/constants/ui_constants.dart';
import '../../../services/time_grain_presentation.dart';
import '../selection_tile.dart';
import '../widget_builder_state.dart';
import 'filters_step.dart';

/// Step 4: choose a grouping (or no grouping at all).
///
/// Three groupings are offered:
///   - **No grouping** → produces a single number (scalar result)
///   - **Time grouping** → bucket records by a date field at a chosen
///     granularity (day / week / month). Best for trends.
///   - **Field grouping** → bucket records by a categorical field
///     (label, status, etc.). Best for comparisons.
///
/// For streak measures, the entire step is replaced by a "cannot be
/// grouped" message — streak measures always emit one row per task and
/// cannot be combined with `groupBy`. The user can still tap "Next"
/// because group-by is optional anyway.
class GroupByStep extends StatelessWidget {
  const GroupByStep({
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
    final groupableFields = source.fields.where((f) => f.groupable).toList();
    final dateFields = groupableFields
        .where((f) => f.fieldType == FieldType.dateTime)
        .toList();
    final categoricalFields = groupableFields
        .where((f) => f.fieldType != FieldType.dateTime)
        .toList();

    final isStreak = state.isStreak;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          isStreak
              ? 'Streak measures cannot be grouped — they always emit one '
                    'row per task. Skip this step.'
              : 'Bucket the records before computing the measure. Time '
                    'grouping is best for trends; field grouping is best '
                    'for comparisons. Skip this step for a single number.',
          style: const TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingL),

        if (!isStreak) ...[
          SelectionTile(
            label: 'No grouping',
            subtitle: 'Produces a single number',
            icon: Icons.numbers,
            selected: state.groupBy == null,
            onTap: () {
              state.groupBy = null;
              state.resetBelow(4);
              onChanged();
            },
          ),
          if (dateFields.isNotEmpty) ...[
            const SizedBox(height: UIConstants.spacingS),
            const Text(
              'By time',
              style: TextStyle(
                fontSize: UIConstants.fontSizeCompact,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            for (final field in dateFields)
              for (final grain in builderGrainOptions)
                SelectionTile(
                  label: '${field.displayName} by ${labelTimeGrain(grain)}',
                  icon: Icons.calendar_today,
                  selected:
                      state.groupBy is TimeGroupBy &&
                      (state.groupBy as TimeGroupBy).dateFieldRef ==
                          field.ref &&
                      (state.groupBy as TimeGroupBy).grain == grain,
                  onTap: () {
                    state.resetBelow(4);
                    state.groupBy = TimeGroupBy(
                      dateFieldRef: field.ref,
                      grain: grain,
                    );
                    onChanged();
                  },
                ),
          ],
          if (categoricalFields.isNotEmpty) ...[
            const SizedBox(height: UIConstants.spacingS),
            const Text(
              'By field',
              style: TextStyle(
                fontSize: UIConstants.fontSizeCompact,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            for (final field in categoricalFields)
              SelectionTile(
                label: 'By ${field.displayName}',
                icon: Icons.category,
                selected:
                    state.groupBy is FieldGroupBy &&
                    (state.groupBy as FieldGroupBy).fieldRef == field.ref,
                onTap: () {
                  state.resetBelow(4);
                  state.groupBy = FieldGroupBy(fieldRef: field.ref);
                  onChanged();
                },
              ),
          ],
        ],

        // ── Secondary breakdown ─────────────────────────────────────
        if (state.groupBy != null && state.measure is! StreakMeasure) ...[
          const SizedBox(height: UIConstants.spacingL),
          const Text(
            'Break down by (optional)',
            style: TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: UIConstants.spacingXS),
          SelectionTile(
            label: 'No breakdown',
            icon: Icons.remove,
            selected: state.secondaryGroupBy == null,
            onTap: () {
              // A change of breakdown clears the chosen display: the
              // result shape can switch between series and multiSeries,
              // which have different compatible displays.
              state.secondaryGroupBy = null;
              state.displayType = null;
              onChanged();
            },
          ),
          // The categorical fields again, the primary grouping left out.
          for (final field in categoricalFields)
            if (state.groupBy is! FieldGroupBy ||
                (state.groupBy as FieldGroupBy).fieldRef != field.ref)
              SelectionTile(
                label: field.displayName,
                subtitle: fieldTypeLabel(field.fieldType),
                icon: Icons.category,
                selected:
                    state.secondaryGroupBy is FieldGroupBy &&
                    (state.secondaryGroupBy as FieldGroupBy).fieldRef ==
                        field.ref,
                onTap: () {
                  // As for 'No breakdown', the display is cleared here
                  // rather than through resetBelow(4), which would also
                  // clear the breakdown being chosen.
                  state.secondaryGroupBy = FieldGroupBy(fieldRef: field.ref);
                  state.displayType = null;
                  onChanged();
                },
              ),
        ],
      ],
    );
  }
}
