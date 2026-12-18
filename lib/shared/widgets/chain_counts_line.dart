import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/schedule.dart';
import '../utils/editor_text.dart';

/// "N total · M remaining" for the chain a series editor's save would
/// write, with the per-window breakdown as a tap-to-show tooltip. Sits
/// directly below the recurrence picker in both editors.
class ChainCountsLine extends StatelessWidget {
  const ChainCountsLine({required this.series, super.key});

  final RecurringSchedule series;

  @override
  Widget build(BuildContext context) {
    final counts = EditorText.describeChainCounts(series);
    return Tooltip(
      message: counts.tooltip,
      triggerMode: TooltipTriggerMode.tap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            counts.line,
            style: const TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(width: UIConstants.spacingXS),
          const Icon(
            Icons.info_outline,
            size: UIConstants.iconSizeS,
            color: AppColors.textSecondary,
          ),
        ],
      ),
    );
  }
}
