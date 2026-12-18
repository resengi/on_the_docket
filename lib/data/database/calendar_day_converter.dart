import 'package:drift/drift.dart';

import '../../shared/utils/date_utils.dart';

/// A calendar day stored as `yyyy-mm-dd` text, so the day reads back as
/// itself in every device zone. A `dateTime()` column stores an instant,
/// and local midnight in one zone is the previous day in a zone to its
/// west. The text sorts and compares as the day does.
class CalendarDayConverter extends TypeConverter<DateTime, String> {
  const CalendarDayConverter();

  @override
  DateTime fromSql(String fromDb) => AppDateUtils.parseDay(fromDb);

  @override
  String toSql(DateTime value) => AppDateUtils.formatDay(value);
}
