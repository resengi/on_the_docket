import 'dart:io';

/// Refuses the connections that Dart code in the app's main isolate opens
/// through [HttpClient], [Socket.connect], [Socket.startConnect] and
/// [ServerSocket.bind].
///
/// The app has no networking code. `tool/check_no_network.sh` checks the
/// Dart code of the app and of the packages it ships for the `dart:io` and
/// Flutter networking APIs and for known networking packages. This guard
/// is the runtime layer for the common paths only: raw, datagram and
/// secure sockets and host lookups don't pass through these overrides, so
/// only that check looks for them.
abstract final class NetworkGuard {
  /// Installs the guard. Call it before anything else runs.
  static void install() {
    HttpOverrides.global = _RefuseHttp();
    IOOverrides.global = _RefuseSockets();
  }
}

final class _RefuseHttp extends HttpOverrides {
  @override
  Never createHttpClient(SecurityContext? context) => _refuse();
}

final class _RefuseSockets extends IOOverrides {
  @override
  Never socketConnect(
    Object? host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) => _refuse();

  @override
  Never socketStartConnect(
    Object? host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
  }) => _refuse();

  @override
  Never serverSocketBind(
    Object? address,
    int port, {
    int backlog = 0,
    bool v6Only = false,
    bool shared = false,
  }) => _refuse();
}

Never _refuse() =>
    throw UnsupportedError('On the Docket refuses network connections.');
