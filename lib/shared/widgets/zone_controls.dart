import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../utils/date_utils.dart';
import '../utils/zone_clock.dart';

/// "Same time across all time zones": the timed clock floats, read in whatever
/// zone the phone is in, instead of being fixed to a zone. Off by default: a
/// new item's clock is fixed to the phone's zone.
class SameTimeEverywhereSwitch extends StatelessWidget {
  const SameTimeEverywhereSwitch({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Text(
        AppStrings.sameTimeAcrossZones,
        style: TextStyle(fontSize: UIConstants.fontSizeBody),
      ),
      const Spacer(),
      Switch(value: value, onChanged: onChanged),
    ],
  );
}

/// "Reset to current time zone": shown only while a stored zone differs from
/// the phone's and the clock is not floating. Pressing it keeps the clock the
/// phone shows and stores it in the phone's zone; nothing moves that day, and
/// the item's reminders follow.
class ResetZoneButton extends StatelessWidget {
  const ResetZoneButton({
    required this.zone,
    required this.floating,
    required this.onPressed,
    super.key,
  });

  /// The stored zone; null for a new item (nothing to reset).
  final String? zone;
  final bool floating;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final stored = zone;
    if (stored == null || floating || stored == AppDateUtils.deviceZone) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: UIConstants.spacingXS),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Time zone: ${ZoneClock.displayName(stored)}',
              style: const TextStyle(
                fontSize: UIConstants.fontSizeCompact,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          TextButton(
            onPressed: onPressed,
            child: const Text('Reset to current time zone'),
          ),
        ],
      ),
    );
  }
}
