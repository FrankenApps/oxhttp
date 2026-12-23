import 'dart:io';
import 'dart:isolate';

import 'package:oxhttp/oxhttp.dart'
    show
        ClientSettings,
        HttpBody,
        OxHttp,
        OxHttpClient,
        ProxySettings,
        TimeoutSettings;
import 'package:test/test.dart';

/// Starts a server that closes each connection after its response unless [keepAlive] is
/// set. Returns its URL and the client port of every request it received.
Future<(String, List<int>)> _startServer({bool keepAlive = true}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final ports = <int>[];
  server.listen((request) {
    ports.add(request.connectionInfo!.remotePort);
    if (keepAlive) {
      request.response.close();
    } else {
      // Without announcing it, like a server whose own idle timeout is over.
      request.response.detachSocket(writeHeaders: false).then((socket) async {
        socket.write('HTTP/1.1 200 OK\r\ncontent-length: 0\r\n\r\n');
        await socket.flush();
        socket.destroy();
      }).ignore();
    }
  });
  return ('http://127.0.0.1:${server.port}', ports);
}

void main() {
  setUpAll(OxHttp.init);

  for (final (name, timeouts) in [
    ('by default', null),
    ('with timeouts', const TimeoutSettings(timeout: Duration(seconds: 30))),
    (
      'with a keep-alive timeout',
      const TimeoutSettings(keepAliveTimeout: Duration(seconds: 1)),
    ),
  ]) {
    test('Should reuse an idle connection $name', () async {
      final (url, ports) = await _startServer();
      final client = await OxHttpClient.create(
        settings: ClientSettings(
          proxySettings: const ProxySettings.noProxy(),
          timeoutSettings: timeouts,
        ),
      );
      addTearDown(client.dispose);

      for (var i = 0; i < 2; i++) {
        await client.get(url);
        // Longer than the keep-alive timeout, which must not close the connection.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
      expect(ports, hasLength(2));
      expect(ports.toSet(), hasLength(1));
    });
  }

  test('Should reuse the connections of requests without a client', () async {
    final (url, ports) = await _startServer();
    await OxHttp.get(url);
    await OxHttp.getBytes(url);
    await Isolate.run(() async {
      await OxHttp.init();
      await OxHttp.post(url);
    });
    expect(ports, hasLength(3));
    expect(ports.toSet(), hasLength(1));
  });

  test('Should not share the connections of requests with settings', () async {
    final (url, ports) = await _startServer();
    for (var i = 0; i < 2; i++) {
      await OxHttp.get(url, settings: const ClientSettings());
    }
    expect(ports.toSet(), hasLength(2));
  });

  test(
    'Should send requests without a client after the server disconnects',
    () async {
      final (url, ports) = await _startServer(keepAlive: false);
      for (var i = 0; i < 3; i++) {
        await OxHttp.post(url, body: const HttpBody.text('body'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(ports.toSet(), hasLength(3));
    },
  );
}
