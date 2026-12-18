import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/constants/app_colors.dart';
import '../../../../../core/constants/ui_constants.dart';
import '../../../analytics_date_range.dart';
import '../selection_tile.dart';
import '../widget_builder_state.dart';

/// Step 6: choose a date range mode.
///
/// Two options:
///   - **Use page range**: the widget follows the dashboard's page-level
///     date selector. Most widgets want this.
///   - **Fixed override**: pin a specific window (one of the presets, from
///     the last 7 days to all time) regardless of the page selector, for
///     widgets that should always show the same window.
///
/// A streak has no date range to pick: the builder page skips this step for
/// one, and the state answers `NoDateRange` for it.
class DateRangeStep extends StatelessWidget {
  const DateRangeStep({
    required this.state,
    required this.onChanged,
    super.key,
  });

  final WidgetBuilderState state;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'How should the widget pick its date range? Use the page-level '
          'selector for widgets that should follow the dashboard, or pin '
          'a fixed window.',
          style: TextStyle(
            fontSize: UIConstants.fontSizeBody,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingL),
        SelectionTile(
          label: 'Use page range',
          subtitle: 'Follow the dashboard date selector',
          icon: Icons.sync,
          selected: state.dateRangeMode is UsePageRange,
          onTap: () {
            state.dateRangeMode = const UsePageRange();
            onChanged();
          },
        ),
        const SizedBox(height: UIConstants.spacingS),
        const Text(
          'Or fix a window',
          style: TextStyle(
            fontSize: UIConstants.fontSizeCompact,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        for (final preset in const [
          DateRangePreset.last7Days,
          DateRangePreset.last14Days,
          DateRangePreset.last30Days,
          DateRangePreset.last90Days,
          // Calendar-aligned
          DateRangePreset.thisWeek,
          DateRangePreset.thisMonth,
          DateRangePreset.lastMonth,
          DateRangePreset.quarterToDate,
          DateRangePreset.allTime,
        ])
          SelectionTile(
            label: 'Always: ${dateRangePresetLabel(preset)}',
            icon: Icons.calendar_today,
            selected:
                state.dateRangeMode is FixedOverride &&
                (state.dateRangeMode as FixedOverride).range is PresetRange &&
                ((state.dateRangeMode as FixedOverride).range as PresetRange)
                        .preset ==
                    preset,
            onTap: () {
              state.dateRangeMode = FixedOverride(
                range: PresetRange(preset: preset),
              );
              onChanged();
            },
          ),
      ],
    );
  }
}
