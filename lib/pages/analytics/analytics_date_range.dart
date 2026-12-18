import 'package:analytics_toolkit/analytics_toolkit.dart';

import '../../shared/utils/date_utils.dart';

/// Page-level date range state for the analytics dashboard.
///
/// Wraps a preset selection and optional custom start/end dates. This
/// is a UI-facing value object — persistence uses the three primitive
/// fields on [UserSettings] (analyticsRangePreset, analyticsRangeStart,
/// analyticsRangeEnd).
///
/// **Custom ranges:** the toolkit's [DateRangePreset] enum has no
/// `custom` member. Docket uses `preset == null` as the sentinel for
/// "user picked a custom range; look at [customStart] / [customEnd]."
class AnalyticsDateRange {
  /// [preset], or with a null preset the custom range [customStart] to
  /// [customEnd], both given and in order: the one refusal every path to a
  /// custom range meets.
  AnalyticsDateRange({
    this.preset = DateRangePreset.last30Days,
    this.customStart,
    this.customEnd,
  }) {
    if (preset == null && !_customBounds(customStart, customEnd)) {
      throw ArgumentError('a custom range needs its start and end, in order');
    }
  }

  /// The range as the settings store it: `'custom'` with its [start] and
  /// [end], or a preset by its name. A shape the app never stores (an unknown
  /// name, a custom range missing a day or out of order) throws
  /// [ArgumentError].
  factory AnalyticsDateRange.fromSettings({
    required String presetName,
    DateTime? start,
    DateTime? end,
  }) => presetName == _customName
      ? AnalyticsDateRange(preset: null, customStart: start, customEnd: end)
      : AnalyticsDateRange(preset: DateRangePreset.values.byName(presetName));

  /// The stored name of a custom range; a preset is stored by its own name.
  static const _customName = 'custom';

  /// [preset]'s stored name, or the custom range's: what [fromSettings] reads.
  String get presetName => preset?.name ?? _customName;

  /// Whether [start] and [end] are both given and in order.
  static bool _customBounds(DateTime? start, DateTime? end) =>
      start != null && end != null && !end.isBefore(start);

  /// Selected preset, or `null` for a custom range.
  final DateRangePreset? preset;
  final DateTime? customStart;
  final DateTime? customEnd;

  bool get isCustom => preset == null;

  /// Resolves to concrete start/end dates.
  ///
  /// Returned tuple is the toolkit's `(startInclusive, endExclusive)`
  /// half-open form; `DocketSourceProvider.fetchRecords` turns the
  /// exclusive end into the last day it reads.
  ///
  /// "All Time" is intentionally excluded from the page-level selector,
  /// so this method does not need an `earliestDataDate` parameter.
  (DateTime startInclusive, DateTime endExclusive) resolve() {
    final range = preset == null
        ? CustomRange(start: customStart!, end: customEnd!)
        : PresetRange(preset: preset!);
    return DatePresetResolver.resolve(range, today: AppDateUtils.today);
  }

  /// copyWith preserves the existing preset by default. To switch to
  /// a custom range, construct a new [AnalyticsDateRange] directly
  /// with `preset: null` rather than going through copyWith — Dart's
  /// optional-arg pattern cannot distinguish "set preset to null" from
  /// "leave preset unchanged."
  AnalyticsDateRange copyWith({
    DateRangePreset? preset,
    DateTime? customStart,
    DateTime? customEnd,
    bool clearCustom = false,
  }) {
    return AnalyticsDateRange(
      preset: preset ?? this.preset,
      customStart: clearCustom ? null : (customStart ?? this.customStart),
      customEnd: clearCustom ? null : (customEnd ?? this.customEnd),
    );
  }
}

/// A preset's window in words, as the widget builder and the quick-create
/// page offer it.
String dateRangePresetLabel(DateRangePreset preset) => switch (preset) {
  DateRangePreset.last7Days => 'Last 7 days',
  DateRangePreset.last14Days => 'Last 14 days',
  DateRangePreset.last30Days => 'Last 30 days',
  DateRangePreset.last90Days => 'Last 90 days',
  DateRangePreset.thisWeek => 'This week',
  DateRangePreset.thisMonth => 'This month',
  DateRangePreset.lastMonth => 'Last month',
  DateRangePreset.quarterToDate => 'Quarter to date',
  DateRangePreset.allTime => 'All time',
};
