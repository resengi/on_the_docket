/// Every address the app links to. The links open in the browser or in
/// Mail, outside the app, and only when the user taps them: the app itself
/// sends nothing.
///
/// The website's addresses are preferred over GitHub's, so they survive a
/// rename of the repository; GitHub's are used only for what lives there:
/// the source code and the prefilled issue forms.
///
/// The links that name the versions take them as the About screen shows
/// them: the app's as `version (build)`, and the system's as its name and
/// version, such as `iOS 26.2`.
abstract final class Links {
  static const String _website = 'https://docket.resengi.io';

  static final Uri privacyPolicy = Uri.parse('$_website/privacy');
  static final Uri support = Uri.parse('$_website/support');

  /// The website's feedback page: how to request a feature or vote on
  /// ideas, on GitHub.
  static final Uri feedback = Uri.parse('$_website/feedback');

  static const String _repository = 'https://github.com/resengi/on_the_docket';

  static const String _supportEmail = 'onthedocketapp@gmail.com';

  /// The GitHub issue forms the links open, by file name in the
  /// repository's `.github/ISSUE_TEMPLATE` folder, and the ids of the form
  /// fields the app fills in. The forms must exist there and declare
  /// fields with these ids for the values to appear.
  static const String bugReportForm = 'bug_report.yml';
  static const String featureRequestForm = 'feature_request.yml';
  static const String appVersionField = 'app-version';
  static const String osVersionField = 'os-version';

  static final Uri sourceCode = Uri.parse(_repository);

  /// A new bug report, with the app's and the system's versions filled in.
  static Uri reportProblem({
    required String appVersion,
    required String osVersion,
  }) => _issueForm(bugReportForm, appVersion, osVersion);

  /// A new feature request, with the app's and the system's versions
  /// filled in.
  static Uri requestFeature({
    required String appVersion,
    required String osVersion,
  }) => _issueForm(featureRequestForm, appVersion, osVersion);

  /// An email to support, with the app's and the system's versions in the
  /// body.
  static Uri emailSupport({
    required String appVersion,
    required String osVersion,
  }) => Uri(
    scheme: 'mailto',
    path: _supportEmail,
    query: _encodeQuery({
      'subject': 'On the Docket support',
      'body': '\n\n—\nOn the Docket $appVersion\n$osVersion\n',
    }),
  );

  static Uri _issueForm(String form, String appVersion, String osVersion) =>
      Uri.parse('$_repository/issues/new').replace(
        queryParameters: {
          'template': form,
          appVersionField: appVersion,
          osVersionField: osVersion,
        },
      );

  /// Percent-encodes [parameters] for a `mailto:` address, where a space
  /// must be `%20`: Mail shows a `+` as it is.
  static String _encodeQuery(Map<String, String> parameters) => parameters
      .entries
      .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
      .join('&');
}
