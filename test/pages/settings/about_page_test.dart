import 'dart:async';

import 'package:docket/app.dart';
import 'package:docket/core/constants/links.dart';
import 'package:docket/pages/settings/about_page.dart';
import 'package:docket/shared/services/age_check.dart';
import 'package:docket/shared/services/platform_bridge.dart';
import 'package:docket/shared/widgets/action_row.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

void main() {
  const channel = MethodChannel('io.resengi.docket/platform');

  /// The contact and feedback links that send a message, whose addresses
  /// carry the app's and the system's versions.
  const sendingVersions = [
    'Email Support',
    'Report a Problem',
    'Request a Feature',
  ];

  /// The contact and feedback link that sends no versions.
  const voteOnFeatures = 'Vote on Features';

  /// The contact and feedback links, which wait for the age check.
  const contactAndFeedback = [...sendingVersions, voteOnFeatures];

  /// The other links, which are always on.
  const others = ['Privacy Policy', 'Support', 'Source Code', 'Licences'];

  /// The platform's answer to the version request.
  const version = {
    'version': '1.0.0',
    'build': '25',
    'osName': 'iOS',
    'osVersion': '26.2',
  };

  /// What About says for each age check finding that turns off the contact
  /// and feedback links.
  const mayBeUnder13 =
      'Your age range may be under 13, so the contact and feedback links are '
      'off. A parent or guardian can find help on the Support page.';
  const notShared =
      'Your age range couldn’t be checked, so the contact and feedback links '
      'are off. Open About again to try again.';

  /// The addresses the platform was asked to open.
  final opened = <Object?>[];

  /// How many times the age check asked the system.
  var ageRequests = 0;

  setUp(() {
    opened.clear();
    ageRequests = 0;
  });

  /// An age check whose requests answer with [reply].
  AgeCheck ageCheckAnswering(AgeRangeReply reply) => AgeCheck(
    request: (_) async {
      ageRequests++;
      return reply;
    },
  );

  /// Opens About, with the platform answering the version request with
  /// [reply], each request to open a link with [opens], and the age check
  /// [age]; by default, no law requires the age check.
  Future<void> showAbout(
    WidgetTester tester,
    Object? reply, {
    bool opens = true,
    AgeCheck? age,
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
    await tester.pumpWidget(
      Provider<AgeCheck>.value(
        value: age ?? ageCheckAnswering(const AgeRangeNotRequired()),
        // A new About each time.
        child: GateApp(key: UniqueKey(), home: const AboutPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool isOn(WidgetTester tester, String label) =>
      tester.widget<ActionRow>(find.widgetWithText(ActionRow, label)).onTap !=
      null;

  testWidgets('shows the version, with every link on', (tester) async {
    await showAbout(tester, version);

    expect(find.text('Version 1.0.0 (25)'), findsOneWidget);
    for (final label in [...contactAndFeedback, ...others]) {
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
      for (final label in [voteOnFeatures, ...others]) {
        expect(isOn(tester, label), isTrue, reason: label);
      }
    },
  );

  testWidgets('with an age range of 13 or older, every link is on', (
    tester,
  ) async {
    await showAbout(
      tester,
      version,
      age: ageCheckAnswering(const AgeRangeShared(lowerBound: 13)),
    );

    for (final label in [...contactAndFeedback, ...others]) {
      expect(isOn(tester, label), isTrue, reason: label);
    }
    expect(find.text(mayBeUnder13), findsNothing);
    expect(find.text(notShared), findsNothing);
  });

  testWidgets(
    'for an age range that may be under 13, says so and turns off the '
    'contact and feedback links',
    (tester) async {
      await showAbout(
        tester,
        version,
        age: ageCheckAnswering(const AgeRangeShared(lowerBound: null)),
      );

      expect(find.text(mayBeUnder13), findsOneWidget);
      for (final label in contactAndFeedback) {
        expect(isOn(tester, label), isFalse, reason: label);
      }
      for (final label in others) {
        expect(isOn(tester, label), isTrue, reason: label);
      }
    },
  );

  testWidgets(
    'without an age range shared, says so, turns off the contact and feedback '
    'links, and asks again when About opens again',
    (tester) async {
      final age = ageCheckAnswering(const AgeRangeDeclined());
      await showAbout(tester, version, age: age);

      expect(find.text(notShared), findsOneWidget);
      for (final label in contactAndFeedback) {
        expect(isOn(tester, label), isFalse, reason: label);
      }
      for (final label in others) {
        expect(isOn(tester, label), isTrue, reason: label);
      }
      expect(ageRequests, 1);

      await showAbout(tester, version, age: age);
      expect(ageRequests, 2);
    },
  );

  testWidgets('the contact and feedback links wait for the age check', (
    tester,
  ) async {
    final answer = Completer<AgeRangeReply>();
    await showAbout(
      tester,
      version,
      age: AgeCheck(request: (_) => answer.future),
    );

    for (final label in contactAndFeedback) {
      expect(isOn(tester, label), isFalse, reason: label);
    }

    answer.complete(const AgeRangeNotRequired());
    await tester.pumpAndSettle();

    for (final label in contactAndFeedback) {
      expect(isOn(tester, label), isTrue, reason: label);
    }
  });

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

    await tester.tap(find.text(voteOnFeatures));
    await tester.pumpAndSettle();

    expect(opened, [
      {'url': Links.feedback.toString()},
    ]);
    expect(find.text('The link couldn’t open.'), findsOneWidget);
  });
}
