import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/security/recovery_key_controller.dart';
import '../../providers/settings_provider.dart';
import '../../shared/services/platform_bridge.dart';
import '../../shared/utils/dialog_utils.dart';
import '../../shared/widgets/notice.dart';

/// Why the recovery key page is open.
enum RecoveryKeyPurpose {
  /// The planner's database was just created with a new key.
  newDatabase,

  /// The user just replaced the key.
  replacedKey,

  /// The user opened the key from Settings.
  viewing,
}

/// The recovery key, with the ways to keep a copy: the share sheet
/// (password managers, Print, AirDrop), Copy, and, on Apple devices, a
/// synced copy in iCloud Keychain.
class RecoveryKeyPage extends StatefulWidget {
  const RecoveryKeyPage({
    required this.controller,
    required this.purpose,
    super.key,
  });

  final RecoveryKeyController controller;
  final RecoveryKeyPurpose purpose;

  @override
  State<RecoveryKeyPage> createState() => _RecoveryKeyPageState();
}

class _RecoveryKeyPageState extends State<RecoveryKeyPage> {
  final _shareButtonKey = GlobalKey();
  bool _confirming = false;

  /// Whether iCloud Keychain holds a copy of the key, as last read: null
  /// until it has been read, while the switch changes it, and when it
  /// can't be read.
  bool? _syncedCopy;
  bool _syncedCopyUnreadable = false;

  RecoveryKeyController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    if (_controller.syncedCopiesSupported) unawaited(_readSyncedCopy());
  }

  Future<void> _readSyncedCopy() async {
    bool? found;
    try {
      found = await _controller.hasSyncedCopy();
    } on Exception {
      // Shown below the switch, which stays disabled.
    }
    if (!mounted) return;
    setState(() {
      _syncedCopy = found;
      _syncedCopyUnreadable = found == null;
    });
  }

  bool get _isIos => Theme.of(context).platform == TargetPlatform.iOS;

  String get _shareText =>
      'On the Docket recovery key\n\n'
      '${_controller.key.formatted}\n\n'
      'This key opens your On the Docket planner and its encrypted '
      'backups. Keep it private.';

  Future<void> _share() async {
    final box = _shareButtonKey.currentContext?.findRenderObject();
    final origin = box is RenderBox
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.zero;
    try {
      await PlatformBridge.shareText(_shareText, origin: origin);
    } on PlatformException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The share sheet couldn’t open.')),
      );
    }
  }

  Future<void> _copy() async {
    final confirmed = await showConfirmation(
      context,
      title: 'Copy your recovery key?',
      message: [
        if (_isIos)
          'iOS can share the clipboard with your other Apple devices '
              'nearby (Universal Clipboard).',
        'Wherever you paste the key keeps it as plain text, so paste it '
            'only into a password manager or another safe place.',
      ].join(' '),
      confirmLabel: 'Copy',
      destructive: false,
    );
    if (!confirmed) return;
    await Clipboard.setData(ClipboardData(text: _controller.key.formatted));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Recovery key copied')));
  }

  Future<void> _setSyncedCopy(bool keep) async {
    setState(() => _syncedCopy = null);
    final changed = await _controller.setSyncedCopy(keep: keep);
    // The switch shows what the store holds, whatever the change did.
    await _readSyncedCopy();
    if (!mounted) return;
    if (!changed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            keep
                ? 'The copy couldn’t be added to iCloud Keychain.'
                : 'The copy couldn’t be removed from iCloud Keychain.',
          ),
        ),
      );
    }
  }

  Future<void> _confirmSaved() async {
    setState(() => _confirming = true);
    final saved = await _controller.confirmSaved();
    if (!mounted) return;
    setState(() => _confirming = false);
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That couldn’t be saved. Try again.')),
      );
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>().settings;
    final purpose = widget.purpose;

    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(
        title: Text(switch (purpose) {
          RecoveryKeyPurpose.newDatabase => 'Save your recovery key',
          RecoveryKeyPurpose.replacedKey => 'Your new recovery key',
          RecoveryKeyPurpose.viewing => 'Your recovery key',
        }),
        automaticallyImplyLeading: purpose == RecoveryKeyPurpose.viewing,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(UIConstants.spacingL),
          children: [
            Text(switch (purpose) {
              RecoveryKeyPurpose.newDatabase =>
                'On the Docket encrypts your planner on this phone. This '
                    'recovery key opens it, and your encrypted backups, on '
                    'a new phone or whenever this one can’t open it by '
                    'itself. Keep a copy somewhere safe and away from this '
                    'phone, such as a password manager or a printed page.',
              RecoveryKeyPurpose.replacedKey =>
                'Your planner now opens with this new key, and the old one '
                    'no longer opens it. Backup files you made before keep '
                    'needing the old key. Save this one in place of the old '
                    'one, and keep the old key as long as you keep those '
                    'backups.',
              RecoveryKeyPurpose.viewing =>
                'This key opens your planner on a new phone, and your '
                    'encrypted backups.',
            }),
            const SizedBox(height: UIConstants.spacingM),
            const Notice(
              icon: Icons.warning_amber_rounded,
              text:
                  'If you lose both this phone and this key, nobody can '
                  'recover your planner: not Apple, not Google, not us.',
            ),
            const SizedBox(height: UIConstants.spacingL),
            _KeyText(_controller.key.formatted),
            const SizedBox(height: UIConstants.spacingL),
            FilledButton.icon(
              key: _shareButtonKey,
              onPressed: _share,
              icon: const Icon(Icons.ios_share),
              label: const Text('Save or share…'),
            ),
            const SizedBox(height: UIConstants.spacingS),
            OutlinedButton.icon(
              onPressed: _copy,
              icon: const Icon(Icons.copy),
              label: const Text('Copy'),
            ),
            const SizedBox(height: UIConstants.spacingM),
            const Notice(
              icon: Icons.info_outline,
              text:
                  'Notes and Files keep the key as plain text that anyone '
                  'who opens them can read. A password manager or a '
                  'printed copy kept somewhere safe is better.',
            ),
            if (_controller.syncedCopiesSupported) ...[
              const SizedBox(height: UIConstants.spacingL),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep a copy in iCloud Keychain'),
                subtitle: Text(
                  _syncedCopyUnreadable
                      ? 'iCloud Keychain couldn’t be read. Open this page '
                            'again to try once more.'
                      : 'If iCloud Keychain is on for your Apple Account, a '
                            'copy of this key is kept there, and your '
                            'planner opens without asking for the key on a '
                            'new iPhone set up from a backup of this one. '
                            'Keep your own copy as well: this one works '
                            'only on Apple devices signed in to your '
                            'account.',
                ),
                value: _syncedCopy ?? false,
                onChanged: _syncedCopy == null ? null : _setSyncedCopy,
              ),
            ],
            const SizedBox(height: UIConstants.spacingXL),
            // A new or replaced key is not confirmed as saved; a key opened
            // from Settings may be.
            if (purpose != RecoveryKeyPurpose.viewing ||
                !settings.recoveryKeySaved)
              FilledButton(
                onPressed: _confirming ? null : _confirmSaved,
                child: const Text('I’ve saved my key'),
              ),
            if (purpose != RecoveryKeyPurpose.viewing) ...[
              const SizedBox(height: UIConstants.spacingS),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Not now'),
              ),
              const Text(
                'Settings reminds you until you’ve saved it.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: UIConstants.fontSizeSmall,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: UIConstants.spacingSection),
          ],
        ),
      ),
    );
  }
}

/// The key in large monospaced characters. It is not selectable: copying
/// goes through Copy, which says where a copied key can end up.
class _KeyText extends StatelessWidget {
  const _KeyText(this.formatted);

  final String formatted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(UIConstants.spacingL),
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        border: Border.all(color: AppColors.borderSubtle),
        borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
      ),
      child: Semantics(
        label: 'Recovery key: ${formatted.split('').join(' ')}',
        excludeSemantics: true,
        child: Text(
          formatted,
          textAlign: TextAlign.center,
          style: AppTypography.recoveryKey(fontSize: UIConstants.fontSizeTitle)
              .copyWith(
                fontWeight: FontWeight.w600,
                height: UIConstants.recoveryKeyLineHeight,
                color: AppColors.textPrimary,
              ),
        ),
      ),
    );
  }
}
