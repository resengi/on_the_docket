# Contributing to On the Docket

Thanks for your interest in On the Docket.

## Ideas, bugs and questions

- **Ideas and votes:** start or join a thread in the [Ideas discussions](https://github.com/resengi/on_the_docket/discussions/categories/ideas).
- **Feature requests:** open an issue with the **Request a feature** form. In the app, Settings → About → Request a Feature fills in the versions for you.
- **Bugs:** open an issue with the **Report a problem** form. In the app, Settings → About → Report a Problem fills in the versions for you.
- **Questions:** see the [support page](https://docket.resengi.io/support).
- **Security problems:** don't open a public issue. See [`SECURITY.md`](SECURITY.md).

## Pull requests

Pull requests are open to the project's collaborators.

## Rules for changes

- **No network access.** The app is designed to make no network requests, and it has no analytics, ads, crash reporting or accounts. A change that adds any of these isn't accepted. After adding or updating a Dart dependency, run `tool/check_no_network.sh`.
- **The analyzer is clean.** It runs with `flutter_lints`, the extra rules in `analysis_options.yaml` and the strict modes (`strict-casts`, `strict-inference`, `strict-raw-types`): `flutter analyze`.
- **The tests pass:** `flutter test`.
- **Generated code isn't committed.** The README's "Building and testing" section has the commands that generate it.
- **A schema change keeps every user's data.** A change to the database tables comes with:
  1. `AppDatabase.schemaVersion` raised, and the migration from the previous version in `AppDatabase.migration`;
  2. the new version's snapshot, and the migration test's helpers regenerated from all snapshots:

     ```bash
     dart run drift_dev schema dump lib/data/database/app_database.dart drift_schemas/drift_schema_v<version>.json
     dart run drift_dev schema generate drift_schemas/ test/drift/generated/
     ```

  3. `test/drift/migration_test.dart` passing: it migrates a database at every earlier version to the new one.

## Licence

By contributing, you agree that your contributions are licensed under the Apache License 2.0, the same as the rest of the code (see [`LICENSE`](LICENSE)).
