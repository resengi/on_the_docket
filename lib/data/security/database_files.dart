import 'dart:io';

/// A SQLite database file together with its companion: the rollback journal
/// that a crash in the middle of a change leaves beside it, which SQLite
/// plays back to read the file as it was before the change. So a database
/// file is moved, copied and deleted with its journal. The app's
/// databases keep SQLite's rollback journal; none uses write-ahead
/// logging, which would add files of its own.
abstract final class DatabaseFiles {
  static const List<String> _companionSuffixes = ['-journal'];

  /// The database file at [path] and its companions, whether or not they
  /// exist.
  static List<File> at(String path) => [
    for (final suffix in ['', ..._companionSuffixes]) File('$path$suffix'),
  ];

  /// Whether the database file at [path] or any of its companions exists.
  static bool anyExists(String path) => at(path).any((f) => f.existsSync());

  /// Deletes the database file at [path] and its companions, the database
  /// file last: when a delete fails, what is left is still found by the
  /// database file's name.
  static Future<void> delete(String path) async {
    for (final file in at(path).reversed) {
      if (file.existsSync()) await file.delete();
    }
  }

  /// Renames the database file at [from], with its companions, to [to].
  /// When a rename fails, the files already renamed move back.
  static Future<void> move(String from, String to) async {
    final moved = <(File, String)>[];
    try {
      for (final (file, target) in _pairs(from, to)) {
        if (!file.existsSync()) continue;
        await file.rename(target.path);
        moved.add((target, file.path));
      }
    } on Object {
      for (final (file, back) in moved.reversed) {
        await file.rename(back);
      }
      rethrow;
    }
  }

  /// Copies the database file at [from], with its companions, to [to], in
  /// place of any files there. Throws a [PathNotFoundException] when there
  /// is no database file at [from].
  static Future<void> copy(String from, String to) async {
    await delete(to);
    final [(database, target), ...companions] = _pairs(from, to);
    await database.copy(target.path);
    for (final (companion, target) in companions) {
      if (companion.existsSync()) await companion.copy(target.path);
    }
  }

  /// Each file of the database at [from] with its counterpart at [to].
  static List<(File, File)> _pairs(String from, String to) => [
    for (final suffix in ['', ..._companionSuffixes])
      (File('$from$suffix'), File('$to$suffix')),
  ];
}
