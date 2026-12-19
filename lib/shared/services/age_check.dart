import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform_bridge.dart';

/// Asks Apple's age check, with [ageGates] dividing the age ranges; see
/// [PlatformBridge.requestAgeRange].
typedef AgeRangeRequest = Future<AgeRangeReply> Function(List<int> ageGates);

/// What the age check found, as the app acts on it.
enum AgeFinding {
  /// The system didn't indicate that the app must ask for the person's
  /// age range, or is too old to run the check: the app knows nothing of
  /// their age.
  notChecked,

  /// The person shared an age range of 13 or older.
  atLeast13,

  /// The person shared an age range that may be under 13.
  mayBeUnder13,

  /// No age range was shared, and a law where the person is may require
  /// one: they declined, or the check failed before it could tell.
  notShared,
}

/// Apple's age check, which some US states' laws require apps to run for
/// the people using them there. The app acts on what it finds in one
/// place: About's contact and feedback links are off for anyone who may be
/// under 13, and while no age range is shared where a law may require
/// one.
///
/// One check serves the app's whole run, and makes one request of the
/// system at a time. Every finding but [AgeFinding.notShared] settles it:
/// the check keeps that finding, in memory only, and asks the system
/// nothing more. Nothing the check finds is stored or sent.
class AgeCheck {
  AgeCheck({AgeRangeRequest request = PlatformBridge.requestAgeRange})
    : _request = request;

  final AgeRangeRequest _request;

  /// The youngest age for which the app turns on its contact and feedback
  /// links.
  static const int minimumContactAge = 13;

  /// The ages dividing the age ranges the app asks for: the bands the US
  /// state laws on app stores use, under 13, 13 to 15, 16 to 17, and 18 or
  /// older.
  static const List<int> ageGates = [minimumContactAge, 16, 18];

  AgeFinding? _settled;

  /// The request the system is answering; null when there is none.
  Future<AgeFinding>? _asking;

  /// What the check finds: the settled finding once there is one, or else
  /// the system's answer. Finds made while the system is answering share
  /// that answer. The system may show its own sheet over the app to
  /// answer.
  Future<AgeFinding> find() async {
    if (_settled case final settled?) return settled;
    return _asking ??= _askAndSettle();
  }

  /// Asks the system, and keeps the finding when it settles the check.
  Future<AgeFinding> _askAndSettle() async {
    try {
      final finding = await _ask();
      if (finding != AgeFinding.notShared) _settled = finding;
      return finding;
    } finally {
      _asking = null;
    }
  }

  /// Asks the system. A check the system refuses or can't finish is
  /// reported as an error, and finds no age range shared.
  Future<AgeFinding> _ask() async {
    final AgeRangeReply reply;
    try {
      reply = await _request(ageGates);
    } on PlatformException catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'age check',
          context: ErrorDescription('while asking for the age range'),
        ),
      );
      return AgeFinding.notShared;
    }
    return switch (reply) {
      AgeRangeNotRequired() || AgeRangeUnavailable() => AgeFinding.notChecked,
      AgeRangeDeclined() => AgeFinding.notShared,
      AgeRangeShared(:final lowerBound?) when lowerBound >= minimumContactAge =>
        AgeFinding.atLeast13,
      AgeRangeShared() => AgeFinding.mayBeUnder13,
    };
  }
}
