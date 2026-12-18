import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_no_network.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('network_check_'));
  tearDown(() => root.deleteSync(recursive: true));

  void write(String path, String content) => File('${root.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  /// A package whose `lib/main.dart` is [main], with [libraries] beside it,
  /// depending on the local [packages], each given as its libraries. A
  /// package named in [pubspecs] has the rest of its `pubspec.yaml` there.
  Future<List<String>> check(
    String main, {
    Map<String, String> libraries = const {},
    Map<String, Map<String, String>> packages = const {},
    Map<String, String> pubspecs = const {},
  }) async {
    write('pubspec.yaml', '''
name: app
dependencies:
${[for (final name in packages.keys) '  $name:\n    path: $name'].join('\n')}
''');
    write('lib/main.dart', main);
    libraries.forEach((name, content) => write('lib/$name', content));
    for (final MapEntry(key: name, value: files) in packages.entries) {
      write('$name/pubspec.yaml', 'name: $name\n${pubspecs[name] ?? ''}');
      files.forEach((file, content) => write('$name/lib/$file', content));
    }
    write(
      '.dart_tool/package_config.json',
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {'name': 'app', 'rootUri': '../', 'packageUri': 'lib/'},
          for (final name in packages.keys)
            {'name': name, 'rootUri': '../$name/', 'packageUri': 'lib/'},
        ],
      }),
    );
    // Under `flutter test` the running executable is not a Dart SDK's.
    final (:findings, summary: _) = await NetworkCheck(
      root.absolute.uri,
      sdkPath: '${Platform.environment['FLUTTER_ROOT']!}/bin/cache/dart-sdk',
    ).run();
    return findings;
  }

  test('passes code that names a socket only in a comment', () async {
    expect(
      await check('''
/// Opens no Socket.
void main() {}
'''),
      isEmpty,
    );
  });

  test('finds each reference to a socket class and its members', () async {
    final findings = await check('''
import 'dart:io';

void main() {
  RawSynchronousSocket.connectSync('example.com', 80);
  Socket.connect('example.com', 80);
}
''');

    expect(findings, [
      'package:app/main.dart:4:3: uses dart:io RawSynchronousSocket',
      'package:app/main.dart:4:24: uses dart:io RawSynchronousSocket',
      'package:app/main.dart:5:3: uses dart:io Socket',
      'package:app/main.dart:5:10: uses dart:io Socket',
    ]);
  });

  test('finds an HttpClient and its members', () async {
    final findings = await check('''
import 'dart:io';

void main() {
  HttpClient().getUrl(Uri.parse('https://example.com'));
}
''');

    expect(findings, [
      'package:app/main.dart:4:3: uses dart:_http HttpClient',
      'package:app/main.dart:4:16: uses dart:_http HttpClient',
    ]);
  });

  test('finds a library of a networking package', () async {
    final findings = await check(
      "import 'package:http/http.dart';\n\nvoid main() => get;\n",
      packages: {
        'http': {'http.dart': 'void get() {}\n'},
      },
    );

    expect(findings, [
      'package:http/http.dart: a library of the networking package `http`',
    ]);
  });

  test('finds a networking library reached through an export', () async {
    final findings = await check(
      "import 'transport.dart';\n\nvoid main() => get;\n",
      libraries: {'transport.dart': "export 'package:http/http.dart';\n"},
      packages: {
        'http': {'http.dart': 'void get() {}\n'},
      },
    );

    expect(findings, [
      'package:http/http.dart: a library of the networking package `http`',
    ]);
  });

  test('checks the Dart code a plugin registers on the native platforms, '
      'which the app never imports', () async {
    const socket = "import 'dart:io';\n\nvoid register() => Socket;\n";
    final findings = await check(
      'void main() {}\n',
      packages: {
        'plugin': {
          'plugin.dart': socket,
          'src/ios.dart': socket,
          'web.dart': socket,
        },
      },
      pubspecs: {
        'plugin': '''
flutter:
  plugin:
    platforms:
      android:
        dartPluginClass: PluginAndroid
      ios:
        dartPluginClass: PluginIos
        dartFileName: src/ios.dart
      web:
        pluginClass: PluginWeb
        fileName: web.dart
''',
      },
    );

    expect(
      findings,
      unorderedEquals([
        'package:plugin/plugin.dart:3:20: uses dart:io Socket',
        'package:plugin/src/ios.dart:3:20: uses dart:io Socket',
      ]),
    );
  });

  test('follows the import a native build selects, and only that', () async {
    final findings = await check(
      "import 'web.dart' if (dart.library.io) 'native.dart';\n\n"
      'void main() => connect();\n',
      libraries: {
        'web.dart': "import 'dart:io';\n\nvoid connect() => Socket;\n",
        'native.dart':
            "import 'dart:io';\n\nvoid connect() => RawDatagramSocket;\n",
      },
    );

    expect(findings, [
      'package:app/native.dart:3:19: uses dart:io RawDatagramSocket',
    ]);
  });

  test('stops at an import condition it cannot decide', () async {
    await expectLater(
      check(
        "import 'a.dart' if (dart.library.unknown) 'b.dart';\n\n"
        'void main() {}\n',
        libraries: {'a.dart': '', 'b.dart': ''},
      ),
      throwsA(isA<CheckException>()),
    );
  });
}
