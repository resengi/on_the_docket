import 'dart:convert';
import 'dart:io';

import 'package:docket/data/repositories/docket_repository.dart';
import 'package:docket/shared/utils/date_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;

import '../../support/test_planner.dart';

/// `test/fixtures/backup_v1.json` is a full backup in version 1 of the
/// format, exported at 09:00 on 1 December 2026, the time the test's clock
/// reads. Its planner holds a label; a weekly task with a checklist, a
/// reminder and one completion; a timed event with a reminder; a day note;
/// and a task in the Trash.
const _backup = 'test/fixtures/backup_v1.json';

void main() {
  late DocketRepository repository;

  setUpAll(tz.initializeTimeZones);

  setUp(() async {
    AppDateUtils.now = () => DateTime(2026, 12, 1, 9);
    repository = (await TestPlanner.open()).repository;
  });

  tearDown(() => AppDateUtils.now = DateTime.now);

  test('a version-1 full backup restores in full, and the restored planner '
      'exports as the same document', () async {
    final backup =
        json.decode(File(_backup).readAsStringSync()) as Map<String, dynamic>;

    final changes = await repository.validateFullImport(backup);
    expect(changes.documentProblems, isEmpty);
    expect(await repository.apply(changes), isNull);

    expect(json.decode(await repository.exportAsJson()), backup);
  });
}
