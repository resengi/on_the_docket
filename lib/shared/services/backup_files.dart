import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/json_reader.dart';
import '../../data/security/backup_container.dart';
import '../../data/security/recovery_key.dart';
import '../../data/services/docket_import_export_service.dart';
import '../../data/services/import_validator.dart';

/// A backup file that cannot be imported, with the message saying why.
class BackupFileException implements Exception {
  const BackupFileException(this.message, {this.keyRejected = false});

  final String message;

  /// Whether the problem may be the key: another key may open the file.
  final bool keyRejected;

  @override
  String toString() => 'BackupFileException: $message';
}

/// A file the user picked to import, in the file picker's temporary copy:
/// an encrypted backup (`.docketbackup`) or a plain JSON export.
final class PickedBackup {
  const PickedBackup(this.path);

  final String path;

  /// Whether the file is an encrypted backup rather than plain JSON.
  bool get isEncrypted =>
      path.toLowerCase().endsWith('.${BackupContainer.fileExtension}');

  /// The JSON text of a plain file.
  Future<String> readPlain() => File(path).readAsString();

  /// The JSON text of an encrypted backup, decrypted with [key].
  Future<String> readEncrypted(RecoveryKey key) async {
    try {
      return await BackupContainer.read(path, key);
    } on BackupContainerException catch (e) {
      throw switch (e.problem) {
        BackupContainerProblem.wrongKeyOrDamaged => const BackupFileException(
          'This key doesn’t open this backup, or the file is damaged. '
          'Check the key and try again.',
          keyRejected: true,
        ),
        BackupContainerProblem.damaged => const BackupFileException(
          'This backup is damaged or incomplete, so it can’t be read. Try '
          'another copy of it.',
        ),
        BackupContainerProblem.notABackup => const BackupFileException(
          'This file isn’t an On the Docket backup.',
        ),
        BackupContainerProblem.newerFormat => const BackupFileException(
          'This backup was made by a newer version of On the Docket. '
          'Update the app to restore it.',
        ),
      };
    }
  }

  /// The full backup document in an encrypted backup, decrypted with
  /// [key], with its envelope checked: a full On the Docket backup in a
  /// version this app reads. Its content is checked against the planner
  /// it is restored onto, in the change review.
  Future<Map<String, dynamic>> openFullBackup(RecoveryKey key) async {
    final Map<String, dynamic> document;
    try {
      document = BackupFiles.documentOf(await readEncrypted(key));
    } on FormatException {
      throw const BackupFileException(
        'This backup can’t be read: it isn’t valid.',
      );
    }
    final problems = ImportValidator.envelopeProblems(
      document,
      DocketImportExportService.kindBackup,
    );
    if (problems.isNotEmpty) {
      throw BackupFileException(
        'This backup can’t be restored. ${problems.join(' ')}',
      );
    }
    return document;
  }
}

/// The files the user imports and exports: picked through the system's
/// file picker, and saved through its save sheet.
abstract final class BackupFiles {
  /// The document a file holds, read through the reader: an object, or the
  /// problem naming what it is not.
  static Map<String, dynamic> documentOf(String jsonString) =>
      JsonReader.element(json.decode(jsonString), 'file');

  /// Lets the user pick an encrypted backup or a plain JSON export.
  static Future<PickedBackup?> pickAny() =>
      _pick(['json', BackupContainer.fileExtension]);

  /// Lets the user pick an encrypted backup. Throws a [BackupFileException]
  /// for a file of another type, which Android's picker offers.
  static Future<PickedBackup?> pickEncrypted() async {
    final picked = await _pick([BackupContainer.fileExtension]);
    if (picked != null && !picked.isEncrypted) {
      throw const BackupFileException(
        'This file isn’t an encrypted On the Docket backup '
        '(.${BackupContainer.fileExtension}).',
      );
    }
    return picked;
  }

  static Future<PickedBackup?> _pick(List<String> extensions) async {
    // Android's picker filters by MIME type, and has none for an encrypted
    // backup, so it would leave those files out: there, every file can be
    // picked, and the file's type is checked once it is.
    final filtered = !Platform.isAndroid;
    final picked = await FilePicker.pickFile(
      type: filtered ? FileType.custom : FileType.any,
      allowedExtensions: filtered ? extensions : null,
    );
    final path = picked?.path;
    return path == null ? null : PickedBackup(path);
  }

  /// Saves [content] as a plain file named [fileName] where the user
  /// chooses.
  static Future<void> savePlain(String content, String fileName) =>
      FilePicker.saveFile(
        dialogTitle: 'Save Export',
        fileName: fileName,
        bytes: Uint8List.fromList(utf8.encode(content)),
      );

  /// Saves [document] as an encrypted backup named [name], encrypted with
  /// [key], where the user chooses. Returns whether the user saved it.
  ///
  /// The backup is built in its own temporary directory and deleted once
  /// the save sheet closes; [discardTemporaryFiles] deletes one the app
  /// stopped with.
  static Future<bool> saveEncrypted(
    String document,
    RecoveryKey key,
    String name,
  ) async {
    final fileName = '$name.${BackupContainer.fileExtension}';
    final directory = await _exportDirectory();
    await directory.create(recursive: true);
    final file = File('${directory.path}/$fileName');
    try {
      await BackupContainer.write(file.path, document, key);
      return await FilePicker.saveFile(
            dialogTitle: 'Save Backup',
            fileName: fileName,
            bytes: await file.readAsBytes(),
          ) !=
          null;
    } finally {
      await _delete(file);
    }
  }

  /// Deletes the temporary files imports and exports make: the file
  /// picker's copies of the files picked and saved, and the encrypted
  /// backup being built. Every import calls it as it ends, and the app as
  /// it starts, for files left by an import or export the app stopped in.
  ///
  /// A failure is reported; the files then stay in the app's temporary
  /// directory, which device backups leave out and the system clears from
  /// time to time.
  static Future<void> discardTemporaryFiles() async {
    try {
      await FilePicker.clearTemporaryFiles();
    } on Exception catch (error, stack) {
      _reportFailedDelete(error, stack);
    }
    await _delete(await _exportDirectory());
  }

  /// Where [saveEncrypted] builds the backup.
  static Future<Directory> _exportDirectory() async =>
      Directory('${(await getTemporaryDirectory()).path}/docket_export');

  static Future<void> _delete(FileSystemEntity entity) async {
    try {
      if (await entity.exists()) await entity.delete(recursive: true);
    } on FileSystemException catch (error, stack) {
      _reportFailedDelete(error, stack);
    }
  }

  static void _reportFailedDelete(Object error, StackTrace stack) =>
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'backup files',
          context: ErrorDescription('while deleting temporary backup files'),
        ),
      );
}
