import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/constants/ui_constants.dart';
import '../../../../shared/utils/date_utils.dart';
import 'month_picker_dialog.dart';
import 'year_picker_dialog.dart';

class CalendarHeader extends StatelessWidget {
  const CalendarHeader({
    required this.currentMonth,
    required this.today,
    required this.onMonthChanged,
    this.overdueCount = 0,
    this.onOverdueTapped,
    this.onTodayTapped,
    this.enabled = true,
    this.dimmed = false,
    super.key,
  });

  final DateTime currentMonth;

  /// The day that counts as today: the Today button fades when
  /// [currentMonth] is its month.
  final DateTime today;
  final void Function(DateTime) onMonthChanged;
  final int overdueCount;
  final VoidCallback? onOverdueTapped;
  final VoidCallback? onTodayTapped;

  /// Whether the chevrons, the pickers and the Today button respond. The
  /// overdue badge always does.
  final bool enabled;

  /// Whether the whole row is drawn at half opacity.
  final bool dimmed;

  Future<void> _previousMonth() async {
    if (!enabled) return;
    await HapticFeedback.lightImpact();
    onMonthChanged(DateTime(currentMonth.year, currentMonth.month - 1));
  }

  Future<void> _nextMonth() async {
    if (!enabled) return;
    await HapticFeedback.lightImpact();
    onMonthChanged(DateTime(currentMonth.year, currentMonth.month + 1));
  }

  Future<void> _selectMonth(BuildContext context) async {
    if (!enabled) return;
    final selected = await showDialog<DateTime>(
      context: context,
      builder: (_) => MonthPickerDialog(initialDate: currentMonth),
    );
    if (selected != null) {
      await HapticFeedback.mediumImpact();
      onMonthChanged(selected);
    }
  }

  Future<void> _selectYear(BuildContext context) async {
    if (!enabled) return;
    final selected = await showDialog<int>(
      context: context,
      builder: (_) => YearPickerDialog(initialYear: currentMonth.year),
    );
    if (selected != null) {
      await HapticFeedback.heavyImpact();
      onMonthChanged(DateTime(selected, currentMonth.month));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCurrentMonth =
        currentMonth.year == today.year && currentMonth.month == today.month;

    return LayoutBuilder(
      builder: (context, constraints) {
        final fontSize = (constraints.maxWidth * 0.06).clamp(24.0, 36.0);

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: UIConstants.spacingM),
          child: Opacity(
            opacity: dimmed ? UIConstants.opacityMedium : 1.0,
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: enabled ? _previousMonth : null,
                  color: AppColors.textPrimary,
                  iconSize: fontSize * 0.8,
                ),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        InkWell(
                          onTap: enabled ? () => _selectMonth(context) : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: UIConstants.spacingS,
                              vertical: UIConstants.spacingS,
                            ),
                            child: Text(
                              AppDateUtils.months[currentMonth.month - 1],
                              style: AppTypography.of(
                                context,
                              ).displayLarge.copyWith(fontSize: fontSize),
                            ),
                          ),
                        ),
                        const SizedBox(width: UIConstants.spacingXL),
                        InkWell(
                          onTap: enabled ? () => _selectYear(context) : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: UIConstants.spacingS,
                              vertical: UIConstants.spacingS,
                            ),
                            child: Text(
                              currentMonth.year.toString(),
                              style: AppTypography.of(
                                context,
                              ).displayLarge.copyWith(fontSize: fontSize),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Overdue badge.
                if (overdueCount > 0)
                  GestureDetector(
                    onTap: onOverdueTapped,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: UIConstants.badgeInset,
                        vertical: UIConstants.spacingXXS,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.overdue.withValues(
                          alpha: UIConstants.opacityLight,
                        ),
                        borderRadius: BorderRadius.circular(
                          UIConstants.radiusPill,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            size: UIConstants.iconSizeS,
                            color: AppColors.overdue,
                          ),
                          const SizedBox(width: UIConstants.badgeIconGap),
                          Text(
                            '$overdueCount',
                            style: const TextStyle(
                              fontSize: UIConstants.fontSizeSmall,
                              fontWeight: FontWeight.w700,
                              color: AppColors.overdue,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Today button.
                if (onTodayTapped != null)
                  Opacity(
                    opacity: isCurrentMonth
                        ? UIConstants.opacityOtherMonth
                        : 1.0,
                    child: IconButton(
                      icon: const Icon(Icons.today),
                      onPressed: enabled ? onTodayTapped : null,
                      color: AppColors.accentPrimary,
                      iconSize: UIConstants.iconSizeToolbar,
                      tooltip: 'Go to today',
                    ),
                  ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: enabled ? _nextMonth : null,
                  color: AppColors.textPrimary,
                  iconSize: fontSize * 0.8,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
