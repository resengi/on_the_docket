import 'package:flutter/services.dart';

/// The app's version and the operating system it runs on.
final class AppInfo {
  const AppInfo({
    required this.version,
    required this.build,
    required this.osName,
    required this.osVersion,
  });

  /// The marketing version, such as `1.2.3`.
  final String version;

  /// The build number, such as `42`.
  final String build;

  /// The operating system's name, such as `iOS`.
  final String osName;

  /// The operating system's version, such as `26.2`.
  final String osVersion;

  /// The version as the About screen and problem reports show it:
  /// `1.2.3 (42)`.
  String get versionLabel => '$version ($build)';

  /// The operating system as problem reports show it: `iOS 26.2`.
  String get osLabel => '$osName $osVersion';
}

/// What Apple's age check answered: see [PlatformBridge.requestAgeRange].
sealed class AgeRangeReply {
  const AgeRangeReply();
}

/// The system didn't indicate that the app must ask for the person's age
/// range, so it was asked nothing more.
final class AgeRangeNotRequired extends AgeRangeReply {
  const AgeRangeNotRequired();
}

/// The system is older than Apple's age check (before iOS 26.2), so it
/// can't indicate whether the app must ask, and was asked nothing more.
final class AgeRangeUnavailable extends AgeRangeReply {
  const AgeRangeUnavailable();
}

/// The person declined to share their age range.
final class AgeRangeDeclined extends AgeRangeReply {
  const AgeRangeDeclined();
}

/// The person shared an age range.
final class AgeRangeShared extends AgeRangeReply {
  const AgeRangeShared({required this.lowerBound});

  /// The youngest age in the range; null when the range starts below the
  /// lowest age gate.
  final int? lowerBound;
}

/// The app's own native code, in `DocketPlatform.swift`: the app's
/// version, a clock the user can't set, the system share sheet, links
/// opened in other apps, what the app hides as it leaves the foreground,
/// and Apple's age check.
///
/// A call the native code refuses, or answers without what it asks for,
/// throws a [PlatformException].
abstract final class PlatformBridge {
  static const MethodChannel _channel = MethodChannel(
    'io.resengi.docket/platform',
  );

  /// The app's version and the operating system's.
  static Future<AppInfo> appInfo() async {
    final info = await _channel.invokeMapMethod<String, String>('appInfo');
    String field(String name) =>
        info?[name] ??
        (throw PlatformException(
          code: 'bad-reply',
          message: 'appInfo returned no $name.',
        ));
    return AppInfo(
      version: field('version'),
      build: field('build'),
      osName: field('osName'),
      osVersion: field('osVersion'),
    );
  }

  /// Opens the system share sheet with [text]: password managers, AirDrop,
  /// Print on iOS, and the other places the user can send it. [origin] is
  /// the area, in global coordinates, the sheet points at where the
  /// platform shows it as a popover.
  static Future<void> shareText(String text, {required Rect origin}) =>
      _channel.invokeMethod<void>('shareText', {
        'text': text,
        'originX': origin.left,
        'originY': origin.top,
        'originWidth': origin.width,
        'originHeight': origin.height,
      });

  /// Opens [uri] outside the app, in the app the system chooses for it:
  /// the browser for a web address, the mail app for an email address.
  /// Returns whether the system opened it.
  static Future<bool> openUrl(Uri uri) async {
    final opened = await _channel.invokeMethod<bool>('openUrl', {
      'url': uri.toString(),
    });
    if (opened == null) {
      throw PlatformException(
        code: 'bad-reply',
        message: 'openUrl returned nothing.',
      );
    }
    return opened;
  }

  /// The time since the device started, counting while it sleeps. Setting
  /// the date and time doesn't change it.
  static Future<Duration> elapsedTime() async {
    final milliseconds = await _channel.invokeMethod<int>('elapsedTime');
    if (milliseconds == null) {
      throw PlatformException(
        code: 'bad-reply',
        message: 'elapsedTime returned nothing.',
      );
    }
    return Duration(milliseconds: milliseconds);
  }

  /// What the app hides as it leaves the foreground. [coverAppSwitcher]
  /// shows a plain cover in the app switcher instead of the app's screen.
  /// [closeSheets] closes the system sheets open over the app, such as the
  /// share sheet and the file pickers, so that none of them is open over
  /// the app lock when the app comes back. Android has no such sheets: its
  /// share and file screens are activities of their own, which stay open.
  static Future<void> setLeavingBehaviour({
    required bool coverAppSwitcher,
    required bool closeSheets,
  }) => _channel.invokeMethod<void>('setLeavingBehaviour', {
    'coverAppSwitcher': coverAppSwitcher,
    'closeSheets': closeSheets,
  });

  /// Apple's age check: asks the system whether a law where the person is
  /// requires apps to ask for their age range and, only when it indicates
  /// so, asks for it. [ageGates], one to three ages in increasing order,
  /// divide the ranges the person can share; the system may use other ages
  /// where a law sets its own. The system may show its own sheet over the
  /// app to answer.
  static Future<AgeRangeReply> requestAgeRange(List<int> ageGates) async {
    final reply = await _channel.invokeMapMethod<String, Object?>(
      'requestAgeRange',
      {'ageGates': ageGates},
    );
    return switch ((reply?['status'], reply?['lowerBound'])) {
      ('notRequired', _) => const AgeRangeNotRequired(),
      ('unavailable', _) => const AgeRangeUnavailable(),
      ('declined', _) => const AgeRangeDeclined(),
      ('shared', final int? lowerBound) => AgeRangeShared(
        lowerBound: lowerBound,
      ),
      _ => throw PlatformException(
        code: 'bad-reply',
        message: 'requestAgeRange returned no known answer.',
      ),
    };
  }
}
