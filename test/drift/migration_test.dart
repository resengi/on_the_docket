import 'package:docket/data/database/app_database.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/schema.dart';

/// The database against the schema snapshots in `drift_schemas/`: a new
/// database must have exactly the schema of the latest snapshot, and a
/// database at every earlier snapshotted version must migrate to it.
void main() {
  final latest = GeneratedHelper.versions.last;
  late SchemaVerifier verifier;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('a new database has the schema of the latest snapshot', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    expect(database.schemaVersion, latest);
    await verifier.migrateAndValidate(database, latest);
  });

  for (final version in GeneratedHelper.versions.where((v) => v != latest)) {
    test(
      'a database at version $version migrates to the latest snapshot',
      () async {
        final database = AppDatabase(await verifier.startAt(version));
        addTearDown(database.close);

        await verifier.migrateAndValidate(database, latest);
      },
    );
  }
}
