import 'package:analytics_toolkit/analytics_toolkit.dart';

/// The closed list of time grains the Docket builder UI offers.
///
/// `TimeGrain` is a parameterized class in the toolkit, not an enum;
/// there is no `TimeGrain.values` to iterate. Keeping this list
/// explicit and closed bounds what the aggregation and presentation
/// layers must support; quarter, year and custom-anchor grains are
/// deliberately not offered.
final List<TimeGrain> builderGrainOptions = [
  TimeGrain.day,
  TimeGrain.week,
  TimeGrain.month,
];

/// Human-readable label for a `TimeGrain`. Used by the intent
/// compiler's auto-generated title and by the builder's group-by tiles.
String labelTimeGrain(TimeGrain grain) => grain.unit.name;
