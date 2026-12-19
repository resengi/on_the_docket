# On the Docket

On the Docket is a private planner with the warm feel of a paper journal. Your tasks and events sit on a flip calendar, each day opens on ruled paper, and you can chart your own plans.

- **No account.** Open the app and start planning.
- **No ads, no analytics, no tracking.**
- **Your planner is stored on your phone, encrypted.**

This repository holds the app's source code and its website.

- Website: https://docket.resengi.io
- Privacy policy: https://docket.resengi.io/privacy
- Support: https://docket.resengi.io/support
- Feedback and ideas: https://docket.resengi.io/feedback

## The app

- **Calendar:** a monthly flip calendar. Tap a day to see its events, tasks and notes.
- **Tasks:** an Agenda of the days that have something on them, and a List of every task and event, with search and label filters.
- **Days:** complete, move or cancel a single day of a task or event, change its time, and keep a note and a checklist on it.
- **Repeating plans:** daily, weekly, monthly or yearly schedules, with pauses and reminders.
- **Analytics:** charts of your plans, from presets or a step-by-step builder.
- **Backups:** encrypted backup files that open with your recovery key.

## Privacy

- The planner's database is encrypted with ChaCha20-Poly1305 (SQLite3MultipleCiphers). Its key is derived from a recovery key that the app creates on first launch and keeps in the phone's secure storage: on iPhone, the Keychain, with an optional copy in iCloud Keychain. The code is in `lib/data/security/`.
- Full backups are encrypted by default, with the same recovery key. Plain-text exports and clipboard copies come after a warning, which the user can turn off.
- The app is designed to make no network requests. At launch it installs a guard in its main isolate (`lib/shared/services/network_guard.dart`) that refuses `HttpClient`, `Socket.connect`, `Socket.startConnect` and `ServerSocket.bind`; other socket APIs and other isolates aren't covered by it. `tool/check_no_network.sh` checks the Dart code the app ships, its packages' included, for the networking APIs and packages it lists. Native code is outside both.
- Where iOS indicates that a law may require it, the app asks iOS for the user's age range with Apple's Declared Age Range (iOS 26.2 or later). It keeps only what the check found, in memory, and turns off About's contact and feedback links for anyone who may be under 13, and while it can't get an age range where a law may require one. The code is in `lib/shared/services/age_check.dart`.

## The repository

| Path | Contents |
|---|---|
| `lib/` | The app's Dart code |
| `test/` | The app's tests |
| `ios/` | The iPhone project, with the Keychain and platform code in Swift |
| `assets/fonts/` | The bundled fonts and their licences |
| `drift_schemas/` | A snapshot of each database schema version, which the migration test checks against |
| `tool/` | The no-network check |
| `site/` | The website, docket.resengi.io (see [`site/README.md`](site/README.md)) |
| `.github/` | The issue forms, the pull request template, and the workflows that check the app and publish the website |

## Building and testing

You need Flutter on the stable channel, at the version `pubspec.yaml` requires. iPhone builds need a Mac with Xcode; `flutter doctor` reports whether yours is supported.

Generated code isn't committed. Generate it after cloning, and again after changing the database tables:

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
dart run drift_dev schema generate drift_schemas/ test/drift/generated/
```

Run the app, the analyzer, the tests and the no-network check:

```bash
flutter run
flutter analyze
flutter test
tool/check_no_network.sh
```

## Contributing

Ideas, bug reports and questions are welcome: see [`CONTRIBUTING.md`](CONTRIBUTING.md). For a security problem, see [`SECURITY.md`](SECURITY.md).

## Licence

Copyright 2026 Gilad Moskowitz. The code is licensed under the Apache License, Version 2.0; see [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE). The bundled fonts are under the SIL Open Font License. The On the Docket name and icon aren't licensed with the code; see [`TRADEMARKS.md`](TRADEMARKS.md).
