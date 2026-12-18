/// Fails when the app's shipped Dart code uses a networking API or package
/// that this check lists. Run it through `tool/check_no_network.sh`.
///
/// The shipped code is every library reachable from `lib/main.dart` and
/// from the Dart plugin implementations Flutter registers at startup,
/// following imports, exports and parts the way a native (non-web) build
/// selects them. The check fails when any of that code:
///
/// * is a library of a package in [networkingPackages];
/// * refers to an API in [networkApis], unless the library is one of the
///   Flutter SDK's network loaders in [loaderLibraries] or belongs to a
///   package in [reviewedPackages]. The loaders implement the Flutter APIs
///   listed in [networkApis], so using a loader anywhere else fails the
///   check.
///
/// Native code, such as plugins' Swift, Objective-C, Kotlin or Java and
/// calls through `dart:ffi`, is outside what this check sees.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:package_config/package_config.dart';
import 'package:yaml/yaml.dart';

/// Packages that exist to make network connections.
const Set<String> networkingPackages = {
  'cronet_http',
  'cupertino_http',
  'dio',
  'firebase_core',
  'flutter_inappwebview',
  'grpc',
  'http',
  'http2',
  'ok_http',
  'socket_io_client',
  'web_socket',
  'web_socket_channel',
  'webview_flutter',
};

/// APIs that open network connections or look up network addresses, by
/// the library that declares them: a class, or `Class.member`.
const Map<String, Set<String>> networkApis = {
  'dart:_http': {
    'HttpClient',
    'HttpOverrides.createHttpClient',
    'HttpServer',
    'WebSocket',
    'WebSocketTransformer',
  },
  'dart:io': {
    'ConnectionTask',
    'InternetAddress',
    'IOOverrides.serverSocketBind',
    'IOOverrides.socketConnect',
    'IOOverrides.socketStartConnect',
    'NetworkInterface',
    'RawDatagramSocket',
    'RawSecureServerSocket',
    'RawSecureSocket',
    'RawServerSocket',
    'RawSocket',
    'RawSynchronousSocket',
    'SecureServerSocket',
    'SecureSocket',
    'ServerSocket',
    'Socket',
  },
  'package:flutter': {
    'FadeInImage.assetNetwork',
    'FadeInImage.memoryNetwork',
    'Image.network',
    'NetworkAssetBundle',
    'NetworkImage',
    'consolidateHttpClientResponseBytes',
    'debugNetworkImageHttpClientProvider',
  },
};

/// The Flutter SDK libraries that implement its network loaders.
final Set<Uri> loaderLibraries = {
  Uri.parse('package:flutter/src/foundation/consolidate_response.dart'),
  Uri.parse('package:flutter/src/painting/_network_image_io.dart'),
  Uri.parse('package:flutter/src/painting/debug.dart'),
  Uri.parse('package:flutter/src/painting/image_provider.dart'),
  Uri.parse('package:flutter/src/services/asset_bundle.dart'),
  Uri.parse('package:flutter/src/widgets/fade_in_image.dart'),
  Uri.parse('package:flutter/src/widgets/image.dart'),
};

/// Packages whose uses of [networkApis] were reviewed, and why they are
/// allowed.
const Map<String, String> reviewedPackages = {
  'dbus':
      'the D-Bus client of the Linux implementations of '
      'flutter_local_notifications and file_picker, which '
      'flutter_local_notifications re-exports; it talks to the Linux '
      "desktop's message bus and runs only on Linux",
};

/// The `dart:` libraries a native Flutter build provides, which decide
/// `if (dart.library.…)` conditional imports.
const Set<String> nativeLibraries = {
  'async',
  'collection',
  'convert',
  'core',
  'developer',
  'ffi',
  'io',
  'isolate',
  'math',
  'typed_data',
  'ui',
};

/// The `dart:` libraries a native Flutter build doesn't provide: the web
/// platform's, and the standalone Dart VM's `mirrors`.
const Set<String> absentLibraries = {
  'html',
  'indexed_db',
  'js',
  'js_interop',
  'js_interop_unsafe',
  'js_util',
  'mirrors',
  'svg',
  'ui_web',
  'web_audio',
  'web_gl',
};

/// The platforms whose Dart plugin implementations Flutter registers in a
/// native build.
const Set<String> nativePlatforms = {
  'android',
  'ios',
  'linux',
  'macos',
  'windows',
};

Future<void> main() async {
  final root = Directory.current.absolute.uri;
  try {
    final (:findings, :summary) = await NetworkCheck(root).run();
    summary.forEach(stdout.writeln);
    if (findings.isNotEmpty) {
      findings.forEach(stderr.writeln);
      stderr.writeln(
        'The shipped Dart code can reach the network '
        '(${findings.length} finding(s)).',
      );
      exitCode = 1;
    }
  } on CheckException catch (e) {
    stderr.writeln('The check could not run: ${e.message}');
    exitCode = 2;
  }
}

/// A reason the check can't give an answer, such as an import condition
/// it doesn't know how a native build decides.
final class CheckException implements Exception {
  CheckException(this.message);

  final String message;

  @override
  String toString() => 'CheckException: $message';
}

/// The check for the package at [root].
final class NetworkCheck {
  NetworkCheck(this.root, {this.sdkPath});

  /// The package's directory.
  final Uri root;

  /// The Dart SDK that `dart:` libraries resolve against; by default, the
  /// one running the check.
  final String? sdkPath;

  late final PackageConfig _packages;
  late final AnalysisSession _session;

  /// Libraries and parts reached so far, by URI.
  final Set<Uri> _reached = {};

  /// The reached URIs that are libraries rather than parts.
  final Set<Uri> _libraries = {};

  /// Walks the shipped code. Returns one line per finding, and a summary
  /// of what was checked: how many libraries, the shipped dependencies none
  /// of them come from, and the reached packages in [reviewedPackages].
  Future<({List<String> findings, List<String> summary})> run() async {
    final config = await findPackageConfig(Directory.fromUri(root));
    if (config == null) {
      throw CheckException('No package config; run `flutter pub get`.');
    }
    _packages = config;
    _session = AnalysisContextCollection(
      includedPaths: [root.resolve('lib').toFilePath()],
      sdkPath: sdkPath,
    ).contextFor(root.resolve('lib/main.dart').toFilePath()).currentSession;

    final shipped = _shippedPackages();
    final entryPoints = [
      _packages.toPackageUri(root.resolve('lib/main.dart'))!,
      ..._pluginEntryPoints(shipped),
    ];
    entryPoints.forEach(_reach);

    final findings = <String>[];
    for (final uri in _reached) {
      final package = uri.pathSegments.first;
      if (networkingPackages.contains(package)) {
        findings.add('$uri: a library of the networking package `$package`');
      }
    }
    for (final library in _libraries) {
      if (loaderLibraries.contains(library) ||
          reviewedPackages.containsKey(library.pathSegments.first)) {
        continue;
      }
      findings.addAll(await _apiUses(library));
    }

    final reachedPackages = {
      for (final uri in _reached) uri.pathSegments.first,
    };
    final unreached = shipped.difference(reachedPackages).toList()..sort();
    return (
      findings: findings,
      summary: [
        'Checked ${_libraries.length} libraries in '
            '${reachedPackages.length} packages.',
        'Shipped dependencies with no reachable library: '
            '${unreached.isEmpty ? 'none' : unreached.join(', ')}.',
        for (final MapEntry(:key, :value) in reviewedPackages.entries)
          if (reachedPackages.contains(key))
            'Reviewed, not checked: $key, $value.',
      ],
    );
  }

  /// The root package and every package its `dependencies` (not its
  /// `dev_dependencies`) bring in.
  Set<String> _shippedPackages() {
    final rootName = _packages.packageOf(root.resolve('lib/main.dart'))!.name;
    final shipped = <String>{};
    final pending = [rootName];
    while (pending.isNotEmpty) {
      final name = pending.removeLast();
      if (!shipped.add(name)) continue;
      final dependencies = _pubspec(name)['dependencies'];
      if (dependencies is YamlMap) {
        pending.addAll(dependencies.keys.cast<String>());
      }
    }
    return shipped;
  }

  /// The libraries Flutter's generated plugin registrant imports for the
  /// native platforms: `package:<plugin>/<dartFileName>` for every plugin
  /// platform with a `dartPluginClass`.
  Iterable<Uri> _pluginEntryPoints(Set<String> shipped) sync* {
    for (final name in shipped) {
      if (_pubspec(name) case {
        'flutter': {
          'plugin': {'platforms': final Map<dynamic, dynamic> platforms},
        },
      }) {
        for (final platform in nativePlatforms) {
          if (platforms[platform] case final Map<dynamic, dynamic> entry
              when entry['dartPluginClass'] != null) {
            final fileName = entry['dartFileName'] as String? ?? '$name.dart';
            yield Uri.parse('package:$name/$fileName');
          }
        }
      }
    }
  }

  YamlMap _pubspec(String package) {
    final found = _packages[package];
    if (found == null) {
      throw CheckException('`$package` is not in the package config.');
    }
    final file = File.fromUri(found.root.resolve('pubspec.yaml'));
    return loadYaml(file.readAsStringSync()) as YamlMap;
  }

  /// Adds [uri] and everything it imports, exports or includes as a part.
  void _reach(Uri uri, {bool isPart = false}) {
    if (uri.isScheme('dart') || !_reached.add(uri)) return;
    if (!isPart) _libraries.add(uri);
    final unit = switch (_session.getParsedUnit(_pathOf(uri))) {
      ParsedUnitResult(:final unit) => unit,
      final other => throw CheckException('$uri could not be parsed: $other'),
    };
    for (final directive in unit.directives) {
      switch (directive) {
        case NamespaceDirective(:final configurations):
          final selected = configurations
              .where((condition) => _holds(condition, uri))
              .map((condition) => condition.uri)
              .firstOrNull;
          _reach(_resolve(uri, selected ?? directive.uri));
        case PartDirective():
          _reach(_resolve(uri, directive.uri), isPart: true);
        default:
          break;
      }
    }
  }

  /// Whether a native build selects [condition]'s URI, for an import or
  /// export in [library].
  bool _holds(Configuration condition, Uri library) {
    final name = condition.name.tokens.map((t) => t.lexeme).join();
    const prefix = 'dart.library.';
    final dartLibrary = name.startsWith(prefix)
        ? name.substring(prefix.length)
        : null;
    final provided = nativeLibraries.contains(dartLibrary)
        ? true
        : absentLibraries.contains(dartLibrary)
        ? false
        : throw CheckException(
            '$library: unknown import condition `$name`. Add its library '
            'to nativeLibraries or absentLibraries.',
          );
    return provided && (condition.value?.stringValue ?? 'true') == 'true';
  }

  Uri _resolve(Uri from, StringLiteral literal) {
    final value = literal.stringValue;
    if (value == null) {
      throw CheckException('$from: a directive URI is not a plain string.');
    }
    return from.resolve(value);
  }

  String _pathOf(Uri uri) {
    final file = uri.isScheme('package') ? _packages.resolve(uri) : uri;
    if (file == null) throw CheckException('$uri does not resolve to a file.');
    return file.toFilePath();
  }

  /// The references to [networkApis] in [library] and its parts.
  Future<List<String>> _apiUses(Uri library) async {
    final result = await _session.getResolvedLibrary(_pathOf(library));
    if (result is! ResolvedLibraryResult) {
      throw CheckException('$library could not be resolved: $result');
    }
    final findings = <String>[];
    for (final unit in result.units) {
      final errors = unit.diagnostics.where(
        (d) => d.severity == Severity.error,
      );
      if (errors.isNotEmpty) {
        throw CheckException(
          '${unit.uri} has errors, so its references are unknown: '
          '${errors.first.message}',
        );
      }
      unit.unit.accept(
        _ApiReferences((offset, api) {
          final location = unit.lineInfo.getLocation(offset);
          findings.add('${unit.uri}:$location: uses $api');
        }),
      );
    }
    return findings;
  }
}

/// Reports every reference to an API in [networkApis], outside comments.
final class _ApiReferences extends RecursiveAstVisitor<void> {
  _ApiReferences(this._report);

  final void Function(int offset, String api) _report;

  @override
  void visitComment(Comment node) {}

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    _check(node.offset, node.element);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedType(NamedType node) {
    _check(node.offset, node.element);
    super.visitNamedType(node);
  }

  void _check(int offset, Element? element) {
    final library = element?.library?.uri;
    if (element == null || library == null) return;
    final apis = networkApis[_libraryKey(library)];
    if (apis == null) return;
    var declaration = element;
    for (
      var parent = element.enclosingElement;
      parent != null && parent is! LibraryElement;
      parent = parent.enclosingElement
    ) {
      declaration = parent;
    }
    final owner = declaration.name;
    final member = identical(declaration, element) ? null : element.name;
    final api = member == null ? owner : '$owner.$member';
    if (apis.contains(owner)) {
      _report(offset, '$library $owner');
    } else if (apis.contains(api)) {
      _report(offset, '$library $api');
    }
  }

  /// `dart:io` for `dart:io`, and `package:flutter` for every library of
  /// the `flutter` package.
  static String _libraryKey(Uri library) => library.isScheme('package')
      ? 'package:${library.pathSegments.first}'
      : library.toString();
}
