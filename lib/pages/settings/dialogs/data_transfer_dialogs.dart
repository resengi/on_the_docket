import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/constants/ui_constants.dart';
import '../../../shared/widgets/notice.dart';

/// Where a plain-text export goes.
enum PlainDestination { file, clipboard }

/// Where a full backup goes: an encrypted file, or plain text.
enum BackupDestination {
  /// An encrypted backup file, which opens with the recovery key.
  encryptedFile,
  plainFile,
  plainClipboard;

  /// Where the plain text goes; null for the encrypted file.
  PlainDestination? get plain => switch (this) {
    encryptedFile => null,
    plainFile => PlainDestination.file,
    plainClipboard => PlainDestination.clipboard,
  };
}

// ── Export Options Sheets ────────────────────────────────────────────────────

/// Bottom sheet offering where a full backup goes: an encrypted file first,
/// then a plain-text file and the clipboard.
Future<BackupDestination?> showBackupExportSheet(BuildContext context) =>
    _showExportSheet(
      context,
      encrypted: BackupDestination.encryptedFile,
      plainFile: BackupDestination.plainFile,
      plainClipboard: BackupDestination.plainClipboard,
    );

/// Bottom sheet offering where a plain-text export goes: a file or the
/// clipboard. [note] is shown above the options.
Future<PlainDestination?> showPlainExportSheet(
  BuildContext context, {
  String? note,
}) => _showExportSheet(
  context,
  plainFile: PlainDestination.file,
  plainClipboard: PlainDestination.clipboard,
  note: note,
);

/// The export options, offering [encrypted] first when given.
Future<T?> _showExportSheet<T extends Object>(
  BuildContext context, {
  required T plainFile,
  required T plainClipboard,
  T? encrypted,
  String? note,
}) {
  return showModalBottomSheet<T>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: UIConstants.spacingM),
            child: Text(
              'Export Options',
              style: TextStyle(
                fontSize: UIConstants.fontSizeMedium,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: UIConstants.spacingL,
                vertical: UIConstants.spacingXS,
              ),
              child: Notice(icon: Icons.info_outline, text: note),
            ),
          if (encrypted != null)
            ListTile(
              leading: const Icon(Icons.lock_outline),
              title: const Text('Save Encrypted Backup'),
              subtitle: const Text('Opens with your recovery key'),
              onTap: () => Navigator.pop(ctx, encrypted),
            ),
          ListTile(
            leading: const Icon(Icons.save_outlined),
            title: const Text('Save as Plain Text'),
            subtitle: const Text('Not encrypted'),
            onTap: () => Navigator.pop(ctx, plainFile),
          ),
          ListTile(
            leading: const Icon(Icons.copy),
            title: const Text('Copy as Plain Text'),
            subtitle: const Text('Not encrypted'),
            onTap: () => Navigator.pop(ctx, plainClipboard),
          ),
          const SizedBox(height: UIConstants.spacingS),
        ],
      ),
    ),
  );
}

// ── Plain-Text Warning ───────────────────────────────────────────────────────

/// The user's answer to the plain-text warning.
typedef PlainExportAnswer = ({bool proceed, bool dontShowAgain});

/// Warns that an export leaves the app unencrypted, before it is made.
/// [clipboard] adds, on iOS, what the clipboard can do with it.
Future<PlainExportAnswer> showPlainExportWarning(
  BuildContext context, {
  required bool clipboard,
}) async {
  final answer = await showDialog<PlainExportAnswer>(
    context: context,
    builder: (_) => _PlainExportWarning(clipboard: clipboard),
  );
  return answer ?? (proceed: false, dontShowAgain: false);
}

class _PlainExportWarning extends StatefulWidget {
  const _PlainExportWarning({required this.clipboard});

  final bool clipboard;

  @override
  State<_PlainExportWarning> createState() => _PlainExportWarningState();
}

class _PlainExportWarningState extends State<_PlainExportWarning> {
  bool _dontShowAgain = false;

  @override
  Widget build(BuildContext context) {
    final isIos = Theme.of(context).platform == TargetPlatform.iOS;
    return AlertDialog(
      title: const Text('This copy is not encrypted'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Anyone who gets it can read everything in it. Where you keep '
              'it is up to you. On the Docket can’t protect data once it '
              'leaves the app unencrypted.',
            ),
            if (widget.clipboard && isIos) ...[
              const SizedBox(height: UIConstants.spacingM),
              const Text(
                'iOS can also share the clipboard with your other Apple '
                'devices nearby (Universal Clipboard).',
              ),
            ],
            const SizedBox(height: UIConstants.spacingS),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Don’t show again'),
              value: _dontShowAgain,
              onChanged: (v) => setState(() => _dontShowAgain = v ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.pop(context, (proceed: false, dontShowAgain: false)),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            proceed: true,
            dontShowAgain: _dontShowAgain,
          )),
          child: Text(widget.clipboard ? 'Copy' : 'Save'),
        ),
      ],
    );
  }
}

// ── Import Source Sheet ──────────────────────────────────────────────────────

/// Where an import comes from.
enum ImportSource { file, clipboard }

/// Bottom sheet that lets the user choose between file and clipboard import.
/// Null when dismissed.
Future<ImportSource?> showImportSourceSheet(BuildContext context) {
  return showModalBottomSheet<ImportSource>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: UIConstants.spacingM),
            child: Text(
              'Import From',
              style: TextStyle(
                fontSize: UIConstants.fontSizeMedium,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.file_open_outlined),
            title: const Text('File'),
            subtitle: const Text('An encrypted backup or a plain-text export'),
            onTap: () => Navigator.pop(ctx, ImportSource.file),
          ),
          ListTile(
            leading: const Icon(Icons.paste_outlined),
            title: const Text('Clipboard'),
            onTap: () => Navigator.pop(ctx, ImportSource.clipboard),
          ),
          const SizedBox(height: UIConstants.spacingS),
        ],
      ),
    ),
  );
}
