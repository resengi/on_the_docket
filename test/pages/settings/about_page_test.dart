import 'package:docket/app.dart';
import 'package:docket/core/constants/links.dart';
import 'package:docket/pages/settings/about_page.dart';
import 'package:docket/shared/widgets/action_row.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const channel = MethodChannel('io.resengi.docket/platform');

  /// The links whose addresses carry the app's and the system's versions.
  const sendingVersions = [
    'Email Support',
    'Report a Problem',
    'Request a Feature',
  ];

  /// The other links.
  const others = [
    'Privacy Policy',
    'Support',
    'Vote on Features',
    'Source Code',
    'Licences',
  ];

  /// The platform's answer to the version request.
  const version = {
    'version': '1.0.0',
    'build': '25',
    'osName': 'iOS',
    'osVersion': '26.2',
  };

  /// The addresses the platform was asked to open.
  final opened = <Object?>[];

  setUp(opened.clear);

  /// Shows About, with the platform answering the version request with
  /// [reply], and each request to open a link with [opens].
  Future<void> showAbout(
    WidgetTester tester,
    Object? reply, {
    bool opens = true,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      switch (call.method) {
        case 'appInfo':
          return reply;
        case 'openUrl':
          opened.add(call.arguments);
          return opens;
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(const GateApp(home: AboutPage()));
    await tester.pumpAndSettle();
  }

  bool isOn(WidgetTester tester, String label) =>
      tester.widget<ActionRow>(find.widgetWithText(ActionRow, label)).onTap !=
      null;

  testWidgets('shows the version, with every link on', (tester) async {
    await showAbout(tester, version);

    expect(find.text('Version 1.0.0 (25)'), findsOneWidget);
    for (final label in [...sendingVersions, ...others]) {
      expect(isOn(tester, label), isTrue, reason: label);
    }
  });

  testWidgets(
    'without the version, says so and turns off the links that send it',
    (tester) async {
      await showAbout(tester, {'osName': 'iOS', 'osVersion': '26.2'});

      expect(
        find.text(
          'The version couldn’t be read, so the links that send it are off.',
        ),
        findsOneWidget,
      );
      for (final label in sendingVersions) {
        expect(isOn(tester, label), isFalse, reason: label);
      }
      for (final label in others) {
        expect(isOn(tester, label), isTrue, reason: label);
      }
    },
  );

  testWidgets('a tapped link asks the system to open its address', (
    tester,
  ) async {
    await showAbout(tester, version);

    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();

    expect(opened, [
      {'url': Links.privacyPolicy.toString()},
    ]);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a link the system can’t open says so', (tester) async {
    await showAbout(tester, version, opens: false);

    await tester.tap(find.text('Vote on Features'));
    await tester.pumpAndSettle();

    expect(opened, [
      {'url': Links.feedback.toString()},
    ]);
    expect(find.text('The link couldn’t open.'), findsOneWidget);
  });
}
