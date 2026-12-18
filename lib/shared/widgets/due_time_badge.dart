import 'package:material_ui/material_ui.dart';

import '../../core/constants/ui_constants.dart';
import '../utils/task_status_utils.dart';

/// The time badge before a timed task's title, in the task's mark style.
class DueTimeBadge extends StatelessWidget {
  const DueTimeBadge({required this.time, required this.style, super.key});

  final String time;
  final TaskMarkStyle style;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: UIConstants.badgeInset,
      vertical: UIConstants.spacingXXS,
    ),
    decoration: BoxDecoration(
      color: style.fill,
      borderRadius: BorderRadius.circular(UIConstants.badgeRadius),
      border: Border.all(color: style.border),
    ),
    child: Text(
      time,
      style: TextStyle(
        fontSize: UIConstants.fontSizeBadge,
        fontWeight: FontWeight.w500,
        color: style.text,
      ),
    ),
  );
}
