import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_typography.dart';
import '../../core/constants/links.dart';
import '../../core/constants/ui_constants.dart';
import '../../shared/services/platform_bridge.dart';
import '../../shared/widgets/action_row.dart';

/// About On the Docket: the version, the licences, the privacy policy and
/// the ways to get help or give feedback. Every link opens outside the
/// app, in the browser or in Mail.
class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  late final Future<AppInfo> _info = PlatformBridge.appInfo();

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
            // The links that send the versions wait for them.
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
                info == null
                    ? null
                    : Links.emailSupport(
                        appVersion: info.versionLabel,
                        osVersion: info.osLabel,
                      ),
              ),
              link(
                Icons.bug_report_outlined,
                'Report a Problem',
                info == null
                    ? null
                    : Links.reportProblem(
                        appVersion: info.versionLabel,
                        osVersion: info.osLabel,
                      ),
              ),
              link(
                Icons.lightbulb_outline,
                'Request a Feature',
                info == null
                    ? null
                    : Links.requestFeature(
                        appVersion: info.versionLabel,
                        osVersion: info.osLabel,
                      ),
              ),
              link(
                Icons.how_to_vote_outlined,
                'Vote on Features',
                Links.feedback,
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
