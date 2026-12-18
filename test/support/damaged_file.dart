import 'dart:io';

import 'package:docket/data/security/encrypted_database.dart';
import 'package:docket/data/security/recovery_key.dart';
import 'package:sqlite3/sqlite3.dart';

/// Changes a byte in every page of the encrypted database [file] after the
/// first, so [key] still opens the file but no other page passes its check.
void damagePagesAfterFirst(File file, RecoveryKey key) {
  final database = sqlite3.open(file.path, mode: OpenMode.readOnly);
  final int pageSize;
  try {
    EncryptedDatabase.unlock(database, key);
    pageSize = database.select('pragma page_size').single.values.single! as int;
  } finally {
    database.close();
  }
  final bytes = file.readAsBytesSync();
  final pages = bytes.length ~/ pageSize;
  if (pages < 2) throw StateError('The file has no page after the first.');
  for (var page = 1; page < pages; page++) {
    bytes[page * pageSize + pageSize ~/ 2] ^= 0xff;
  }
  file.writeAsBytesSync(bytes);
}
