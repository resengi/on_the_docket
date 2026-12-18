import 'package:docket/data/database/app_database.dart';
import 'package:drift/drift.dart';

/// A kind of write to a table.
enum TableWrite { insert, update, delete }

/// Makes [database] refuse every [write] to [table]: each fails with an
/// SQLite error and changes nothing.
Future<void> refuseTableWrites(
  AppDatabase database,
  TableInfo<Table, Object?> table,
  TableWrite write,
) {
  final name = table.actualTableName;
  return database.customStatement(
    'create trigger refuse_${write.name}_$name before ${write.name} on $name '
    "begin select raise(abort, 'refused'); end",
  );
}
