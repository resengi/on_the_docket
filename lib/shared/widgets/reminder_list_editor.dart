import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/reminder.dart';
import '../utils/clock_math.dart';
import '../utils/date_utils.dart';
import 'cupertino_time_picker.dart';

/// A reusable editor for managing a list of reminders.
///
/// Supports relative reminders ("30 min before"), absolute reminders
/// ("Mar 15, 9:00 AM"), day-of reminders ("At 8:00 PM"), and
/// days-before reminders ("1 day before at 8:00 PM").
///
/// The available options depend on [hasStartTime]:
///
/// - **hasStartTime: true** (a timed task or event): Offers relative
///   presets, days-before, and a specific date & time picker.
/// - **hasStartTime: false** (an all-day task or event): Offers day-of,
///   days-before, and a specific date & time picker.
class ReminderListEditor extends StatelessWidget {
  const ReminderListEditor({
    required this.reminders,
    required this.onChanged,
    required this.hasStartTime,
    required this.entityDate,
    required this.zone,
    super.key,
  });

  final List<Reminder> reminders;
  final ValueChanged<List<Reminder>> onChanged;

  /// The zone a new clock reminder takes: the item's own, null when the item's
  /// clock floats, the phone's for a date-only item.
  final String? zone;

  /// Whether the parent entity has a concrete start time.
  /// Determines if relative reminder presets are shown.
  final bool hasStartTime;

  /// The date of the parent event or task, used as the default
  /// for the absolute reminder date picker.
  final DateTime entityDate;

  /// Returns relative reminder presets that haven't been selected yet.
  Map<int, String> get _availableRelativeChoices {
    final selectedMinutes = reminders
        .whereType<RelativeReminder>()
        .map((r) => r.minutesBefore)
        .toSet();
    return Map.fromEntries(
      AppConstants.reminderChoices.entries.where(
        (e) => !selectedMinutes.contains(e.key),
      ),
    );
  }

  void _addReminder(BuildContext context) {
    if (hasStartTime) {
      _showTimedReminderSheet(context);
    } else {
      _showUntiedReminderSheet(context);
    }
  }

  /// Bottom sheet for all-day events and tasks: day-of + days-before +
  /// absolute options.
  void _showUntiedReminderSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: UIConstants.spacingM),
              child: Text(
                AppStrings.addReminder,
                style: TextStyle(
                  fontSize: UIConstants.fontSizeMedium,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(
                Icons.schedule_outlined,
                size: UIConstants.iconSizeL,
              ),
              title: const Text('On the day at…'),
              subtitle: const Text('Repeats for each occurrence'),
              onTap: () {
                Navigator.pop(ctx);
                _pickDayOfReminder(context);
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.history_outlined,
                size: UIConstants.iconSizeL,
              ),
              title: const Text(AppStrings.daysBeforeAt),
              subtitle: const Text('E.g., the night before'),
              onTap: () {
                Navigator.pop(ctx);
                _pickDaysBeforeReminder(context);
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.calendar_today_outlined,
                size: UIConstants.iconSizeL,
              ),
              title: const Text('At a specific date & time…'),
              subtitle: const Text('One-time reminder'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAbsoluteReminder(context);
              },
            ),
            const SizedBox(height: UIConstants.spacingS),
          ],
        ),
      ),
    );
  }

  /// Time-only picker for day-of reminders.
  Future<void> _pickDayOfReminder(BuildContext context) async {
    final time = await showCupertinoTimePicker(
      context,
      initialTime: ClockMath.minutesToTimeOfDay(
        AppConstants.defaultClockMinutes,
      ),
    );
    if (time == null) {
      return;
    }

    final minutes = ClockMath.timeOfDayToMinutes(time);
    final updated = [
      ...reminders,
      DayOfReminder(timeOfDayMinutes: minutes, zone: zone),
    ];
    onChanged(updated);
  }

  /// Two-step picker for days-before reminders: pick day count, then time.
  Future<void> _pickDaysBeforeReminder(BuildContext context) async {
    final dayCount = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: UIConstants.spacingM),
              child: Text(
                'How many days before?',
                style: TextStyle(
                  fontSize: UIConstants.fontSizeMedium,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final days in [1, 2, 3, 7])
              ListTile(
                title: Text('${AppStrings.plural(days, 'day')} before'),
                onTap: () => Navigator.pop(ctx, days),
              ),
            const SizedBox(height: UIConstants.spacingS),
          ],
        ),
      ),
    );
    if (dayCount == null || !context.mounted) return;

    final time = await showCupertinoTimePicker(
      context,
      initialTime: ClockMath.minutesToTimeOfDay(
        AppConstants.daysBeforeReminderDefaultMinutes,
      ),
    );
    if (time == null) return;

    final minutes = ClockMath.timeOfDayToMinutes(time);
    final updated = [
      ...reminders,
      DayOfReminder(
        timeOfDayMinutes: minutes,
        daysBefore: dayCount,
        zone: zone,
      ),
    ];
    onChanged(updated);
  }

  /// Bottom sheet for timed tasks and events: relative presets +
  /// days-before + absolute option.
  void _showTimedReminderSheet(BuildContext context) {
    final available = _availableRelativeChoices;

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: UIConstants.spacingM),
              child: Text(
                AppStrings.addReminder,
                style: TextStyle(
                  fontSize: UIConstants.fontSizeMedium,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (available.isNotEmpty) ...[
                    ...available.entries.map(
                      (e) => ListTile(
                        leading: const Icon(
                          Icons.timer_outlined,
                          size: UIConstants.iconSizeL,
                        ),
                        title: Text(e.value),
                        onTap: () {
                          Navigator.pop(ctx);
                          final updated = [
                            ...reminders,
                            RelativeReminder(minutesBefore: e.key),
                          ];
                          onChanged(updated);
                        },
                      ),
                    ),
                    const Divider(height: UIConstants.dividerHeightTight),
                  ],
                  ListTile(
                    leading: const Icon(
                      Icons.history_outlined,
                      size: UIConstants.iconSizeL,
                    ),
                    title: const Text(AppStrings.daysBeforeAt),
                    subtitle: const Text('E.g., the night before'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickDaysBeforeReminder(context);
                    },
                  ),
                  const Divider(height: UIConstants.dividerHeightTight),
                  ListTile(
                    leading: const Icon(
                      Icons.calendar_today_outlined,
                      size: UIConstants.iconSizeL,
                    ),
                    title: const Text('At a specific time…'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickAbsoluteReminder(context);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: UIConstants.spacingS),
          ],
        ),
      ),
    );
  }

  /// Date → time picker flow for absolute reminders.
  Future<void> _pickAbsoluteReminder(BuildContext context) async {
    final date = await showDatePicker(
      context: context,
      initialDate: entityDate,
      firstDate: AppDateUtils.pickerBounds().first,
      lastDate: AppDateUtils.pickerBounds().last,
    );
    if (date == null || !context.mounted) return;

    final time = await showCupertinoTimePicker(
      context,
      initialTime: ClockMath.minutesToTimeOfDay(
        AppConstants.defaultClockMinutes,
      ),
    );
    if (time == null) return;

    final updated = [
      ...reminders,
      AbsoluteReminder(
        date: date,
        timeOfDayMinutes: ClockMath.timeOfDayToMinutes(time),
        zone: zone,
      ),
    ];
    onChanged(updated);
  }

  void _removeReminder(int index) {
    final updated = [...reminders]..removeAt(index);
    onChanged(updated);
  }

  /// Under a date-only item each clock reminder floats or is fixed on its own;
  /// under a timed item they all follow the item, so the toggle is per
  /// reminder only here.
  bool get _togglePerReminder => !hasStartTime;

  static bool _isFloating(Reminder r) => switch (r) {
    DayOfReminder d => d.isFloating,
    AbsoluteReminder a => a.isFloating,
    RelativeReminder() => false,
  };

  void _setFloating(int index, bool floating) {
    final target = floating ? null : zone;
    final updated = [...reminders];
    updated[index] = switch (reminders[index]) {
      DayOfReminder d => d.withZone(target),
      AbsoluteReminder a => a.withZone(target),
      RelativeReminder r => r,
    };
    onChanged(updated);
  }

  /// A reminder as a row: its label, the "Same time across all time zones" switch,
  /// and its delete.
  Widget _buildRow(int i) => Row(
    children: [
      Expanded(
        child: Text(
          reminders[i].label,
          style: const TextStyle(fontSize: UIConstants.fontSizeBody),
        ),
      ),
      const Text(
        AppStrings.sameTimeAcrossZones,
        style: TextStyle(
          fontSize: UIConstants.fontSizeSmall,
          color: AppColors.textSecondary,
        ),
      ),
      Switch(
        value: _isFloating(reminders[i]),
        onChanged: (v) => _setFloating(i, v),
      ),
      IconButton(
        icon: const Icon(Icons.close, size: UIConstants.iconSizeM),
        onPressed: () => _removeReminder(i),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(
          minWidth: UIConstants.iconButtonTapTarget,
          minHeight: UIConstants.iconButtonTapTarget,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          AppStrings.reminders,
          style: TextStyle(
            fontSize: UIConstants.fontSizeBody,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: UIConstants.spacingS),
        // A date-only item: a row per reminder with its floating switch. A
        // timed item: chips, its reminders following the item.
        if (_togglePerReminder)
          for (int i = 0; i < reminders.length; i++) _buildRow(i),
        Wrap(
          spacing: UIConstants.chipGap,
          runSpacing: UIConstants.chipGap,
          children: [
            if (!_togglePerReminder)
              for (int i = 0; i < reminders.length; i++)
                Chip(
                  label: Text(
                    reminders[i].label,
                    style: const TextStyle(fontSize: UIConstants.fontSizeSmall),
                  ),
                  deleteIcon: const Icon(
                    Icons.close,
                    size: UIConstants.iconSizeM,
                  ),
                  onDeleted: () => _removeReminder(i),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
            ActionChip(
              label: const Text(
                AppStrings.add,
                style: TextStyle(fontSize: UIConstants.fontSizeSmall),
              ),
              avatar: const Icon(Icons.add, size: UIConstants.iconSizeM),
              onPressed: () => _addReminder(context),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ],
    );
  }
}
