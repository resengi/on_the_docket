import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:recurrence_kit/recurrence_kit.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/recurrence_theme.dart';
import '../../core/constants/ui_constants.dart';
import '../../providers/settings_provider.dart';

/// The sheet "Make it repeat" opens on an unreferenced one-off's occurrence
/// page: the package's picker seeded weekly on the one-off's weekday from its
/// day, with the settings' first day of week and the app theme. The picked
/// rule, or null when dismissed.
Future<RecurrenceRule?> showMakeRepeatSheet(
  BuildContext context, {
  required DateTime startDate,
}) {
  var rule = RecurrenceRule(
    pattern: Weekly(weekdays: [startDate.weekday]),
    end: const NeverEnds(),
  );
  final firstDayOfWeek = context.read<SettingsProvider>().firstDayOfWeek;
  return showModalBottomSheet<RecurrenceRule>(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(UIConstants.spacingM),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                AppStrings.makeItRepeat,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: UIConstants.spacingM),
              RecurrencePicker(
                rule: rule,
                onChanged: (r) => setState(() => rule = r),
                startDate: startDate,
                firstDayOfWeek: firstDayOfWeek,
                theme: buildRecurrenceTheme(),
              ),
              const SizedBox(height: UIConstants.spacingM),
              FilledButton(
                onPressed: () => Navigator.pop(context, rule),
                child: const Text(AppStrings.makeItRepeat),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
