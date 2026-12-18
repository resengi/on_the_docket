import 'package:material_ui/material_ui.dart';
import 'package:recurrence_kit/recurrence_kit.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/models/series_rule.dart';
import '../../domain/occurrence/in_force.dart';
import '../utils/date_utils.dart';
import '../utils/editor_text.dart';

/// The line under a field whose value in force comes from a dated rule: "since
/// Sep 15 (was Gym)" for a value, "shifted by 2 days since Sep 20" for a
/// shift; the day's text shows its year when that is not this year. Shown on
/// the definition page and the occurrence page only.
class SinceLine extends StatelessWidget {
  const SinceLine._(this.text, {super.key});

  /// A value in force since [since]; [was], when given, names the value it
  /// replaced.
  factory SinceLine.value(DateTime since, {String? was, Key? key}) =>
      SinceLine._(
        was == null
            ? 'since ${AppDateUtils.formatShortDate(since)}'
            : 'since ${AppDateUtils.formatShortDate(since)} (was $was)',
        key: key,
      );

  /// A displacement of [amount] days in force since [since].
  factory SinceLine.shift(int amount, DateTime since, {Key? key}) =>
      SinceLine._(
        'shifted by ${AppStrings.plural(amount, 'day')} since '
        '${AppDateUtils.formatShortDate(since)}',
        key: key,
      );

  /// The line for [field]'s dated rule [rule]: a shift names its
  /// displacement; a title, label, location, timing or cadence names the
  /// value it replaced; a description or checklist names the date alone.
  /// [labelName] resolves a label id for the label line.
  factory SinceLine.forRule(
    RuleField field,
    RuleSince rule, {
    required String? Function(String id) labelName,
    Key? key,
  }) {
    if (field == RuleField.shiftDays) {
      return SinceLine.shift(rule.value as int, rule.since, key: key);
    }
    final was = switch (field) {
      RuleField.title => rule.previous as String,
      RuleField.labelId => switch (rule.previous) {
        final String id => labelName(id) ?? 'no label',
        _ => 'no label',
      },
      RuleField.location => (rule.previous as String?) ?? 'none',
      RuleField.timing => EditorText.describeTiming(
        rule.previous as OccurrenceTiming,
      ),
      RuleField.recurrence => (rule.previous as RecurrenceRule).displayText,
      _ => null,
    };
    return SinceLine.value(rule.since, was: was, key: key);
  }

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: UIConstants.spacingXS),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: UIConstants.fontSizeXS,
        fontStyle: FontStyle.italic,
        color: AppColors.textSecondary,
      ),
    ),
  );
}
