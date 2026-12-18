/// Formats the delta between two dates into a human-readable string.
///
/// Used on occurrence pages to show how far a moved occurrence is
/// from its original anchor date (e.g. "2 days later", "1 day earlier").
library;

import '../../core/constants/app_strings.dart';
import 'date_utils.dart';

/// Returns a human-readable string describing the offset between
/// [anchor] (the original occurrence date) and [effective] (the
/// day the occurrence is moved to).
///
/// Examples:
///   same day   → 'same day'
///   +1 day     → '1 day later'
///   -3 days    → '3 days earlier'
String formatDateDelta(DateTime anchor, DateTime effective) {
  final diff = AppDateUtils.daysBetween(anchor, effective);

  if (diff == 0) return 'same day';
  final abs = diff.abs();
  final direction = diff > 0 ? 'later' : 'earlier';
  return '${AppStrings.plural(abs, 'day')} $direction';
}
