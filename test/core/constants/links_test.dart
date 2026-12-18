import 'package:docket/core/constants/links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const appVersion = '1.0.0 (25)';
  const osVersion = 'iOS 26.2';

  test('every link is https, except the email', () {
    for (final uri in [
      Links.privacyPolicy,
      Links.support,
      Links.feedback,
      Links.sourceCode,
      Links.reportProblem(appVersion: appVersion, osVersion: osVersion),
      Links.requestFeature(appVersion: appVersion, osVersion: osVersion),
    ]) {
      expect(uri.scheme, 'https', reason: '$uri');
    }
    expect(
      Links.emailSupport(appVersion: appVersion, osVersion: osVersion).scheme,
      'mailto',
    );
  });

  test('a problem report fills in the bug form with both versions', () {
    final uri = Links.reportProblem(
      appVersion: appVersion,
      osVersion: osVersion,
    );

    expect(uri.host, 'github.com');
    expect(uri.path, '/resengi/on_the_docket/issues/new');
    expect(uri.queryParameters, {
      'template': Links.bugReportForm,
      Links.appVersionField: '1.0.0 (25)',
      Links.osVersionField: 'iOS 26.2',
    });
  });

  test('a feature request fills in the feature form with both versions', () {
    final uri = Links.requestFeature(
      appVersion: appVersion,
      osVersion: osVersion,
    );

    expect(uri.queryParameters['template'], Links.featureRequestForm);
    expect(uri.queryParameters[Links.appVersionField], '1.0.0 (25)');
    expect(uri.queryParameters[Links.osVersionField], 'iOS 26.2');
  });

  test('a support email encodes spaces as %20 and names both versions', () {
    final uri = Links.emailSupport(
      appVersion: appVersion,
      osVersion: osVersion,
    );

    expect(uri.path, 'onthedocketapp@gmail.com');
    expect(uri.query, isNot(contains('+')));
    expect(uri.query, contains('subject=On%20the%20Docket%20support'));
    final body = Uri.decodeComponent(
      uri.query
          .split('&')
          .firstWhere((p) => p.startsWith('body='))
          .substring(5),
    );
    expect(body, contains('On the Docket 1.0.0 (25)'));
    expect(body, contains('iOS 26.2'));
  });
}
