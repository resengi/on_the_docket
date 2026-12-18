import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/security/recovery_key.dart';
import '../../shared/services/backup_files.dart';
import '../../shared/utils/keyboard_utils.dart';

/// Asks for a recovery key on a page with [title] and [explanation] saying
/// which key, until [open] opens what the key is for. Returns what [open]
/// returned, or null when the user backs out. When [open] throws an
/// [Exception], the page shows its [failureMessage] and the user can try
/// again.
Future<T?> askForKey<T extends Object>(
  BuildContext context, {
  required String title,
  required String explanation,
  required Future<T> Function(RecoveryKey key) open,
  required String Function(Exception failure) failureMessage,
}) => Navigator.of(context).push<T>(
  MaterialPageRoute<T>(
    builder: (pageContext) => EnterRecoveryKeyPage(
      title: title,
      explanation: explanation,
      onSubmit: (key) async {
        final T opened;
        try {
          opened = await open(key);
        } on Exception catch (e) {
          return failureMessage(e);
        }
        if (pageContext.mounted) Navigator.of(pageContext).pop(opened);
        return null;
      },
    ),
  ),
);

/// Asks for the recovery key of an encrypted backup with [askForKey]. The
/// page shows the message of a [BackupFileException] from [open], or says
/// the backup couldn't be opened for any other exception.
Future<T?> askForBackupKey<T extends Object>(
  BuildContext context, {
  required String explanation,
  required Future<T> Function(RecoveryKey key) open,
}) => askForKey(
  context,
  title: 'The backup’s recovery key',
  explanation: explanation,
  open: open,
  failureMessage: (failure) => failure is BackupFileException
      ? failure.message
      : 'The backup couldn’t be opened just now. Try again.',
);

/// A page where the user types a recovery key, with or without its dashes
/// and in any letter case. Text that is not a valid key is explained under
/// the field; a valid key goes to [onSubmit].
class EnterRecoveryKeyPage extends StatefulWidget {
  const EnterRecoveryKeyPage({
    required this.title,
    required this.explanation,
    required this.onSubmit,
    super.key,
  });

  final String title;
  final String explanation;

  /// Tries the key: returns the message to show when it does not work, so
  /// the user can try again, or null when it did and the caller has moved
  /// on. It says what went wrong rather than throwing.
  final Future<String?> Function(RecoveryKey key) onSubmit;

  @override
  State<EnterRecoveryKeyPage> createState() => _EnterRecoveryKeyPageState();
}

class _EnterRecoveryKeyPageState extends State<EnterRecoveryKeyPage> {
  final _controller = TextEditingController();
  String? _error;
  bool _trying = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final RecoveryKey key;
    try {
      key = RecoveryKey.parse(_controller.text);
    } on RecoveryKeyFormatException catch (e) {
      setState(() => _error = _problemMessage(e.problem));
      return;
    }
    setState(() {
      _error = null;
      _trying = true;
    });
    String? error;
    try {
      error = await widget.onSubmit(key);
    } finally {
      // The page takes input again whatever happened.
      if (mounted) {
        setState(() {
          _error = error;
          _trying = false;
        });
      }
    }
  }

  /// The key's shape, with X for every character.
  static final String _hint = List.filled(
    RecoveryKey.length ~/ RecoveryKey.groupLength,
    'X' * RecoveryKey.groupLength,
  ).join('-');

  static String _problemMessage(RecoveryKeyProblem problem) =>
      switch (problem) {
        RecoveryKeyProblem.invalidCharacter =>
          'A recovery key has only letters and digits, with dashes between '
              'the groups. Check for a character that doesn’t belong.',
        RecoveryKeyProblem.wrongLength =>
          'A recovery key has ${RecoveryKey.length} letters and digits, in '
              'groups of ${RecoveryKey.groupLength}. Check for a missing or '
              'extra character.',
        RecoveryKeyProblem.typo =>
          'At least one character isn’t right. Check the key and try again.',
      };

  @override
  Widget build(BuildContext context) {
    // The page stays while a key is being tried: what the caller does with
    // it goes on, and the screen below shouldn't start anything meanwhile.
    return PopScope(canPop: !_trying, child: _buildPage(context));
  }

  Widget _buildPage(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(UIConstants.spacingL),
          children: [
            Text(widget.explanation),
            const SizedBox(height: UIConstants.spacingL),
            TextField(
              controller: _controller,
              enabled: !_trying,
              onTapOutside: KeyboardUtils.dismissOnTapOutside,
              onSubmitted: (_) => _submit(),
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.done,
              maxLines: 2,
              minLines: 1,
              style: AppTypography.recoveryKey(
                fontSize: UIConstants.fontSizeBodyLarge,
              ),
              decoration: InputDecoration(
                labelText: 'Recovery key',
                hintText: _hint,
                errorText: _error,
                errorMaxLines: 4,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: UIConstants.spacingL),
            FilledButton(
              onPressed: _trying ? null : _submit,
              child: _trying
                  ? const SizedBox.square(
                      dimension: UIConstants.iconSizeM,
                      child: CircularProgressIndicator(
                        strokeWidth: UIConstants.progressStrokeWidth,
                        color: AppColors.onAccent,
                      ),
                    )
                  : const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }
}
