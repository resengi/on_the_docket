import 'dart:io';

import 'package:docket/data/security/old_planners.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:docket/shared/utils/date_utils.dart';

/// Two old planners, set aside on 1 December 2026 at 9:30 AM and on
/// 10 December at 3:41 PM, as [OldPlanners.list] gives them: the later
/// first. Only a listing makes an [OldPlanner], so this sets empty stand-in
/// files aside in a directory it then deletes. Call it outside a widget
/// test's fake async, in `setUp` or `setUpAll`.
Future<List<OldPlanner>> twoOldPlanners() async {
  final directory = await Directory.systemTemp.createTemp('old_planners');
  final oldPlanners = OldPlanners(directory);
  final now = AppDateUtils.now;
  try {
    for (final time in [
      DateTime(2026, 12, 1, 9, 30),
      DateTime(2026, 12, 10, 15, 41),
    ]) {
      final planner = File('${directory.path}/planner.sqlite')..createSync();
      AppDateUtils.now = () => time;
      await oldPlanners.setAside(planner.path);
    }
    return await oldPlanners.list();
  } finally {
    AppDateUtils.now = now;
    await directory.delete(recursive: true);
  }
}

/// [OldPlanners] in memory: [planners] are on the phone, and each opens
/// with the key in [readsAs] as the backup in it. Without [readsAs], none
/// of them can be read.
final class FakeOldPlanners implements OldPlanners {
  FakeOldPlanners(Iterable<OldPlanner> planners, {this.readsAs})
    : planners = [...planners];

  final List<OldPlanner> planners;
  final ({RecoveryKey key, String backup})? readsAs;

  /// The problem every read meets with the right key, when set.
  OldPlannerProblem? damage;

  /// When true, listing throws, as a directory that cannot be read does.
  bool refuseListing = false;

  /// When true, deleting throws, as a file that cannot be deleted does.
  bool refuseDeletes = false;

  /// When set, deleting waits for it to complete.
  Future<void>? deletesWaitFor;

  @override
  Future<List<OldPlanner>> list() async {
    if (refuseListing) throw const FileSystemException('refused');
    return [...planners];
  }

  @override
  Future<String> readBackup(OldPlanner planner, RecoveryKey key) async {
    if (!planners.contains(planner)) {
      throw PathNotFoundException(planner.path, const OSError());
    }
    final contents = readsAs;
    if (contents == null) {
      throw StateError('These old planners have no backup to read.');
    }
    if (key != contents.key) {
      throw const OldPlannerException(OldPlannerProblem.wrongKeyOrDamaged);
    }
    if (damage case final problem?) throw OldPlannerException(problem);
    return contents.backup;
  }

  @override
  Future<void> delete(OldPlanner planner) async {
    await deletesWaitFor;
    if (refuseDeletes) throw const FileSystemException('refused');
    planners.remove(planner);
  }

  @override
  Future<void> deleteAll() async {
    if (refuseDeletes) throw const FileSystemException('refused');
    planners.clear();
  }

  @override
  Future<String> setAside(String path) => throw UnimplementedError();

  @override
  Future<void> discardReadingCopy() => throw UnimplementedError();
}
