import 'dart:io';

import 'package:docket/data/database/app_database.dart';
import 'package:docket/data/security/encrypted_database.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:sqlite3/sqlite3.dart';

/// Inserts a day note on 11 December 2026 with the id and content given.
const _insertNote =
    'insert into day_notes (id, date, content, timestamp) '
    "values (?, '2026-12-11', ?, 0)";

/// Adds a day note reading [content], with [content] as its id, to the
/// planner [database].
Future<void> addNote(AppDatabase database, String content) =>
    database.customStatement(_insertNote, [content, content]);

/// The names of the files in [directory], sorted.
List<String> fileNames(Directory directory) =>
    [for (final entity in directory.listSync()) entity.uri.pathSegments.last]
      ..sort();

/// Leaves the encrypted database at [path] as a crash in the middle of
/// [change] leaves it: the pages [change] rewrote in the file, and beside
/// it the rollback journal SQLite plays back to undo them.
///
/// [change] runs in a transaction with a one-page cache, so each page it
/// rewrites goes to the file as it moves on to the next. The transaction
/// never commits.
void interruptChange(String path, RecoveryKey key, String change) {
  final journal = File('$path-journal');
  final database = sqlite3.open(path);
  final List<int> file;
  final List<int> journalBytes;
  try {
    EncryptedDatabase.unlock(database, key);
    database
      ..execute('pragma cache_size = 1')
      ..execute('begin immediate')
      ..execute(change);
    file = File(path).readAsBytesSync();
    journalBytes = journal.readAsBytesSync();
    database.execute('rollback');
  } finally {
    database.close();
  }
  File(path).writeAsBytesSync(file);
  journal.writeAsBytesSync(journalBytes);
}

/// Gives the planner database at [path] enough day notes to fill many
/// pages, then leaves it as a crash leaves it in the middle of rewriting
/// every note as `uncommitted`: read with its journal, the planner holds
/// its notes as they were; read without it, rewritten notes.
void interruptNotesRewrite(String path, RecoveryKey key) {
  final database = sqlite3.open(path);
  try {
    EncryptedDatabase.unlock(database, key);
    database.execute('begin');
    for (var i = 0; i < 100; i++) {
      database.execute(_insertNote, ['filler $i', 'filler ${'x' * 2000}']);
    }
    database.execute('commit');
  } finally {
    database.close();
  }
  interruptChange(path, key, "update day_notes set content = 'uncommitted'");
}
