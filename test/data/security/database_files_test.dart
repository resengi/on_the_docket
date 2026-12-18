import 'dart:io';

import 'package:docket/data/security/database_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late String from;
  late String to;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('database_files_');
    from = '${directory.path}/from.sqlite';
    to = '${directory.path}/to.sqlite';
    File(from).writeAsStringSync('database');
    File('$from-journal').writeAsStringSync('journal');
  });

  tearDown(() => directory.deleteSync(recursive: true));

  List<String> names() => [
    for (final entity in directory.listSync())
      entity.path.substring(directory.path.length + 1),
  ]..sort();

  test('moves a database file with its companions', () async {
    await DatabaseFiles.move(from, to);

    expect(names(), ['to.sqlite', 'to.sqlite-journal']);
    expect(File('$to-journal').readAsStringSync(), 'journal');
  });

  test('moves the files back when one cannot move', () async {
    Directory('$to-journal').createSync();

    await expectLater(
      DatabaseFiles.move(from, to),
      throwsA(isA<FileSystemException>()),
    );

    expect(names(), [
      'from.sqlite',
      'from.sqlite-journal',
      'to.sqlite-journal',
    ]);
    expect(File(from).readAsStringSync(), 'database');
  });

  test('copies a database file with its companions', () async {
    await DatabaseFiles.copy(from, to);

    expect(names(), [
      'from.sqlite',
      'from.sqlite-journal',
      'to.sqlite',
      'to.sqlite-journal',
    ]);
    expect(File('$to-journal').readAsStringSync(), 'journal');
  });

  test('copies in place of the files at the target, its companions '
      'included', () async {
    File('$from-journal').deleteSync();
    File(to).writeAsStringSync('other');
    File('$to-journal').writeAsStringSync('other');

    await DatabaseFiles.copy(from, to);

    expect(names(), ['from.sqlite', 'to.sqlite']);
    expect(File(to).readAsStringSync(), 'database');
  });

  test('copies nothing when there is no database file, only '
      'companions', () async {
    File(from).deleteSync();

    await expectLater(
      DatabaseFiles.copy(from, to),
      throwsA(isA<PathNotFoundException>()),
    );

    expect(names(), ['from.sqlite-journal']);
  });

  test('deletes a database file with its companions', () async {
    File('${directory.path}/other.sqlite').writeAsStringSync('other');

    await DatabaseFiles.delete(from);

    expect(names(), ['other.sqlite']);
    expect(DatabaseFiles.anyExists(from), isFalse);
  });
}
