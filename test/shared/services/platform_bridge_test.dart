import 'package:docket/shared/services/platform_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('io.resengi.docket/platform');

  /// The calls the native side received.
  final calls = <MethodCall>[];

  /// Answers every call with [reply], recording it.
  void answer(Object? reply) => binding.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return reply;
      });

  setUp(calls.clear);

  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  test('reads the versions and labels them as About shows them', () async {
    answer({
      'version': '1.0.0',
      'build': '25',
      'osName': 'iOS',
      'osVersion': '26.2',
    });

    final info = await PlatformBridge.appInfo();

    expect(calls.single.method, 'appInfo');
    expect(info.versionLabel, '1.0.0 (25)');
    expect(info.osLabel, 'iOS 26.2');
  });

  test('a reply without every version throws', () async {
    answer({'version': '1.0.0', 'build': '25', 'osName': 'iOS'});
    await expectLater(
      PlatformBridge.appInfo(),
      throwsA(isA<PlatformException>()),
    );

    answer(null);
    await expectLater(
      PlatformBridge.appInfo(),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'asks the platform to open the address, and says whether it did',
    () async {
      final address = Uri.parse(
        'mailto:help@example.com?subject=On%20the%20Docket',
      );

      answer(true);
      expect(await PlatformBridge.openUrl(address), isTrue);
      answer(false);
      expect(await PlatformBridge.openUrl(address), isFalse);

      expect(calls, hasLength(2));
      for (final call in calls) {
        expect(call.method, 'openUrl');
        expect(call.arguments, {'url': address.toString()});
      }
    },
  );

  test('a link without a reply throws', () async {
    answer(null);

    await expectLater(
      PlatformBridge.openUrl(Uri.parse('https://example.com/')),
      throwsA(isA<PlatformException>()),
    );
  });

  test('reads the elapsed time in milliseconds', () async {
    answer(90061001);

    expect(
      await PlatformBridge.elapsedTime(),
      const Duration(hours: 25, minutes: 1, seconds: 1, milliseconds: 1),
    );
    expect(calls.single.method, 'elapsedTime');
  });

  test('an elapsed time without a reply throws', () async {
    answer(null);

    await expectLater(
      PlatformBridge.elapsedTime(),
      throwsA(isA<PlatformException>()),
    );
  });

  test('sends the text to share and the area the sheet points at', () async {
    answer(null);

    await PlatformBridge.shareText(
      'the key',
      origin: const Rect.fromLTWH(10, 20, 30, 40),
    );

    expect(calls.single.method, 'shareText');
    expect(calls.single.arguments, {
      'text': 'the key',
      'originX': 10.0,
      'originY': 20.0,
      'originWidth': 30.0,
      'originHeight': 40.0,
    });
  });

  test('sends what the app hides as it leaves', () async {
    answer(null);

    await PlatformBridge.setLeavingBehaviour(
      coverAppSwitcher: true,
      closeSheets: false,
    );

    expect(calls.single.method, 'setLeavingBehaviour');
    expect(calls.single.arguments, {
      'coverAppSwitcher': true,
      'closeSheets': false,
    });
  });
}
