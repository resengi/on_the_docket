import 'dart:async';

import 'package:docket/shared/services/age_check.dart';
import 'package:docket/shared/services/platform_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// The age gates of each request a check made.
  final requests = <List<int>>[];

  setUp(requests.clear);

  /// A check whose requests answer with [replies] in turn, throwing each
  /// [PlatformException] among them.
  AgeCheck checkAnswering(List<Object> replies) {
    final pending = [...replies];
    return AgeCheck(
      request: (gates) async {
        requests.add(gates);
        return switch (pending.removeAt(0)) {
          final PlatformException error => throw error,
          final reply => reply as AgeRangeReply,
        };
      },
    );
  }

  /// A check whose requests wait on [answers], one for each request in
  /// turn.
  AgeCheck checkAwaiting(List<Completer<AgeRangeReply>> answers) {
    final pending = [...answers];
    return AgeCheck(
      request: (gates) {
        requests.add(gates);
        return pending.removeAt(0).future;
      },
    );
  }

  test('asks with the age gates of the state laws’ age bands', () async {
    await checkAnswering([const AgeRangeNotRequired()]).find();

    expect(requests, [
      [13, 16, 18],
    ]);
  });

  test('finds what each answer says of the person’s age', () async {
    final cases = [
      (const AgeRangeNotRequired(), AgeFinding.notChecked),
      (const AgeRangeUnavailable(), AgeFinding.notChecked),
      (const AgeRangeShared(lowerBound: 13), AgeFinding.atLeast13),
      (const AgeRangeShared(lowerBound: 18), AgeFinding.atLeast13),
      // A law's own age gates can start a range below 13.
      (const AgeRangeShared(lowerBound: 10), AgeFinding.mayBeUnder13),
      (const AgeRangeShared(lowerBound: null), AgeFinding.mayBeUnder13),
      (const AgeRangeDeclined(), AgeFinding.notShared),
    ];
    for (final (index, (reply, finding)) in cases.indexed) {
      expect(
        await checkAnswering([reply]).find(),
        finding,
        reason: 'case $index',
      );
    }
  });

  test('a finding settles the check, which then asks nothing more', () async {
    for (final reply in [
      const AgeRangeNotRequired(),
      const AgeRangeUnavailable(),
      const AgeRangeShared(lowerBound: 18),
      const AgeRangeShared(lowerBound: null),
    ]) {
      requests.clear();
      final check = checkAnswering([reply]);

      final found = await check.find();

      expect(await check.find(), found);
      expect(requests, hasLength(1));
    }
  });

  test('until an age range is shared, each find asks again', () async {
    final check = checkAnswering([
      const AgeRangeDeclined(),
      const AgeRangeDeclined(),
      const AgeRangeShared(lowerBound: 18),
    ]);

    expect(await check.find(), AgeFinding.notShared);
    expect(await check.find(), AgeFinding.notShared);
    expect(await check.find(), AgeFinding.atLeast13);
    expect(await check.find(), AgeFinding.atLeast13);
    expect(requests, hasLength(3));
  });

  test('finds made while the system answers share its one request', () async {
    final answer = Completer<AgeRangeReply>();
    final check = checkAwaiting([answer]);

    final first = check.find();
    final second = check.find();
    answer.complete(const AgeRangeDeclined());

    expect(await first, AgeFinding.notShared);
    expect(await second, AgeFinding.notShared);
    expect(requests, hasLength(1));
  });

  test('an error the check doesn’t handle fails every find that shared its '
      'request, and the next find asks again', () async {
    final failed = Completer<AgeRangeReply>();
    final answered = Completer<AgeRangeReply>();
    final check = checkAwaiting([failed, answered]);

    final first = expectLater(
      check.find(),
      throwsA(isA<MissingPluginException>()),
    );
    final second = expectLater(
      check.find(),
      throwsA(isA<MissingPluginException>()),
    );
    failed.completeError(MissingPluginException());
    await Future.wait([first, second]);

    answered.complete(const AgeRangeNotRequired());
    expect(await check.find(), AgeFinding.notChecked);
    expect(requests, hasLength(2));
  });

  test('a check the system can’t finish is reported and finds no age '
      'range shared, and the next find asks again', () async {
    final errors = <FlutterErrorDetails>[];
    final onError = FlutterError.onError;
    FlutterError.onError = errors.add;
    addTearDown(() => FlutterError.onError = onError);
    final check = checkAnswering([
      PlatformException(code: 'age-check-failed'),
      const AgeRangeNotRequired(),
    ]);

    expect(await check.find(), AgeFinding.notShared);
    expect(errors.single.exception, isA<PlatformException>());

    expect(await check.find(), AgeFinding.notChecked);
    expect(requests, hasLength(2));
  });
}
