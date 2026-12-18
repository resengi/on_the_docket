import 'dart:io';

import 'package:docket/shared/services/network_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(NetworkGuard.install);

  tearDown(() {
    HttpOverrides.global = null;
    IOOverrides.global = null;
  });

  final refused = throwsA(isA<UnsupportedError>());
  final loopback = InternetAddress.loopbackIPv4;

  test('refuses an HttpClient', () {
    expect(HttpClient.new, refused);
  });

  test('refuses a socket connection', () {
    expect(() => Socket.connect(loopback, 9), refused);
    expect(() => Socket.startConnect(loopback, 9), refused);
  });

  test('refuses a server socket', () {
    expect(() => ServerSocket.bind(loopback, 0), refused);
  });

  test('leaves files alone', () async {
    final directory = await Directory.systemTemp.createTemp('network_guard');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/kept.txt');

    await file.writeAsString('kept');

    expect(await file.readAsString(), 'kept');
  });
}
