import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/links.dart';
import '../../core/constants/ui_constants.dart';
import '../../shared/services/age_check.dart';
import '../../shared/services/platform_bridge.dart';
import '../../shared/widgets/action_row.dart';

/// About On the Docket: the version, the licences, the privacy policy and
/// the ways to get help or give feedback. Every link opens outside the
/// app, in the browser or in Mail.
///
/// The contact and feedback links, Email Support, Report a Problem,
/// Request a Feature and Vote on Features, wait for the [AgeCheck], and
/// are off for anyone who may be under 13, and while no age range is
/// shared where a law may require one.
class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  late final Future<AppInfo> _info = PlatformBridge.appInfo();

  /// What the age check found; null until it answers.
  AgeFinding? _age;

  @override
  void initState() {
    super.initState();
    unawaited(_checkAge());
  }

  Future<void> _checkAge() async {
    final finding = await context.read<AgeCheck>().find();
    if (mounted) setState(() => _age = finding);
  }

  Future<void> _open(Uri uri) async {
    bool opened;
    try {
      opened = await PlatformBridge.openUrl(uri);
    } on PlatformException {
      opened = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('The link couldn’t open.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final typography = AppTypography.of(context);
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(title: const Text('About')),
      body: SafeArea(
        child: FutureBuilder<AppInfo>(
          future: _info,
          builder: (context, snapshot) {
            final info = snapshot.data;
            Widget link(IconData icon, String label, Uri? uri) => ActionRow(
              icon: icon,
              label: label,
              onTap: uri == null ? null : () => _open(uri),
            );
            // The contact and feedback links wait for the age check, and
            // the ones that send a message also for the versions they send.
            final contactAndFeedbackOn = switch (_age) {
              AgeFinding.notChecked || AgeFinding.atLeast13 => true,
              null || AgeFinding.mayBeUnder13 || AgeFinding.notShared => false,
            };
            final sends = contactAndFeedbackOn ? info : null;
            final ageNote = switch (_age) {
              null || AgeFinding.notChecked || AgeFinding.atLeast13 => null,
              AgeFinding.mayBeUnder13 =>
                'Your age range may be under 13, so the contact and feedback '
                    'links are off. A parent or guardian can find help on the '
                    'Support page.',
              AgeFinding.notShared =>
                'Your age range couldn’t be checked, so the contact and '
                    'feedback links are off. Open About again to try again.',
            };
            final rows = [
              link(
                Icons.privacy_tip_outlined,
                'Privacy Policy',
                Links.privacyPolicy,
              ),
              link(Icons.help_outline, 'Support', Links.support),
              link(
                Icons.mail_outline,
                'Email Support',
                sends == null
                    ? null
                    : Links.emailSupport(
                        appVersion: sends.versionLabel,
                        osVersion: sends.osLabel,
                      ),
              ),
              link(
                Icons.bug_report_outlined,
                'Report a Problem',
                sends == null
                    ? null
                    : Links.reportProblem(
                        appVersion: sends.versionLabel,
                        osVersion: sends.osLabel,
                      ),
              ),
              link(
                Icons.lightbulb_outline,
                'Request a Feature',
                sends == null
                    ? null
                    : Links.requestFeature(
                        appVersion: sends.versionLabel,
                        osVersion: sends.osLabel,
                      ),
              ),
              link(
                Icons.how_to_vote_outlined,
                'Vote on Features',
                contactAndFeedbackOn ? Links.feedback : null,
              ),
              link(Icons.code, 'Source Code', Links.sourceCode),
              ActionRow(
                icon: Icons.article_outlined,
                label: 'Licences',
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'On the Docket',
                  applicationVersion: info?.versionLabel,
                ),
              ),
            ];
            return ListView(
              padding: const EdgeInsets.all(UIConstants.spacingL),
              children: [
                Text('On the Docket', style: typography.displayLarge),
                const SizedBox(height: UIConstants.spacingXS),
                Text(switch (snapshot) {
                  AsyncSnapshot(:final data?) => 'Version ${data.versionLabel}',
                  AsyncSnapshot(hasError: true) =>
                    'The version couldn’t be read, so the links that '
                        'send it are off.',
                  _ => '',
                }, style: const TextStyle(color: AppColors.textSecondary)),
                if (ageNote != null) ...[
                  const SizedBox(height: UIConstants.spacingXS),
                  Text(
                    ageNote,
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                ],
                const SizedBox(height: UIConstants.spacingL),
                for (final row in rows) ...[
                  row,
                  const SizedBox(height: UIConstants.spacingS),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
