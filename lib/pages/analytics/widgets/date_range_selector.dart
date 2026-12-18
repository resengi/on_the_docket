import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/ui_constants.dart';
import '../../../shared/utils/date_utils.dart';
import '../../../shared/utils/editor_messages.dart';
import '../analytics_controller.dart';

/// Row of preset chips for page-level date range selection.
/// "All Time" intentionally excluded at page level.
class DateRangeSelector extends StatelessWidget {
  const DateRangeSelector({required this.controller, super.key});

  final AnalyticsController controller;

  static const _presets = [
    (DateRangePreset.last7Days, '7D'),
    (DateRangePreset.last14Days, '14D'),
    (DateRangePreset.last30Days, '30D'),
    (DateRangePreset.last90Days, '90D'),
  ];

  @override
  Widget build(BuildContext context) {
    // Listen on `lastChange` so the selected-chip highlight updates
    // when `setPreset` / `setCustomRange` fire. Filtering by change
    // kind isn't worth the StatefulWidget overhead here — this widget
    // is a small chip row and the rebuild is essentially free.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListenableBuilder(
          listenable: controller.lastChange,
          builder: (context, _) => _buildRow(context),
        ),
        const SizedBox(height: UIConstants.headingGap),
        Text(
          'Applies to the widgets below. The Overview above is always '
          'the last 7 days.',
          style: TextStyle(
            fontSize: UIConstants.fontSizeXS,
            color: AppColors.textSecondary.withValues(
              alpha: UIConstants.opacityTextSoft,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRow(BuildContext context) {
    final selected = controller.dateRange.preset;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (preset, label) in _presets)
            Padding(
              padding: const EdgeInsets.only(right: UIConstants.spacingS),
              child: _chip(
                label: label,
                selected: selected == preset,
                onTap: () async {
                  if (!await controller.setPreset(preset) && context.mounted) {
                    EditorMessages.showSaveError(context, 'date range');
                  }
                },
              ),
            ),
          _chip(
            label: 'Custom',
            selected: controller.dateRange.isCustom,
            onTap: () => _showCustomPicker(context),
          ),
        ],
      ),
    );
  }

  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: UIConstants.rangeChipPaddingHorizontal,
          vertical: UIConstants.rangeChipPaddingVertical,
        ),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accentPrimary.withValues(
                  alpha: UIConstants.opacityLight,
                )
              : Colors.transparent,
          borderRadius: BorderRadius.circular(UIConstants.radiusChipLarge),
          border: Border.all(
            color: selected ? AppColors.accentPrimary : AppColors.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: UIConstants.fontSizeCompact,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
            color: selected ? AppColors.accentPrimary : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }

  /// One range picker for the custom window: from the shared picker floor to
  /// today, seeded with the stored range clamped to today, which it passes
  /// only when the clock moved back since it was stored.
  Future<void> _showCustomPicker(BuildContext context) async {
    final today = AppDateUtils.today;
    final range = controller.dateRange;
    DateTimeRange? seed;
    if (range.isCustom) {
      final end = range.customEnd!.isAfter(today) ? today : range.customEnd!;
      final start = range.customStart!.isAfter(end) ? end : range.customStart!;
      seed = DateTimeRange(start: start, end: end);
    }
    final picked = await showDateRangePicker(
      context: context,
      firstDate: AppDateUtils.pickerBounds().first,
      lastDate: today,
      initialDateRange: seed,
      helpText: 'Custom range',
    );
    if (picked == null) return;
    if (!await controller.setCustomRange(picked.start, picked.end) &&
        context.mounted) {
      EditorMessages.showSaveError(context, 'date range');
    }
  }
}
