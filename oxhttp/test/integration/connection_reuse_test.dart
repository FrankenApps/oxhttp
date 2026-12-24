import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:oxhttp/oxhttp.dart'
    show
        ClientSettings,
        HttpBody,
        OxHttp,
        OxHttpClient,
        PoolSettings,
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

  group('PoolSettings', () {
    /// Creates a client with [pool] that is disposed after the test.
    Future<OxHttpClient> createClient(PoolSettings pool) async {
      final client = await OxHttpClient.create(
        settings: ClientSettings(
          proxySettings: const ProxySettings.noProxy(),
          poolSettings: pool,
        ),
      );
      addTearDown(client.dispose);
      return client;
    }

    /// Sends three requests to [url] with pauses longer than a second.
    Future<void> sendRequests(OxHttpClient client, String url) async {
      for (var i = 0; i < 3; i++) {
        await client.get(url);
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      }
    }

    test('Should close idle connections after the timeout', () async {
      final (url, ports) = await _startServer();
      final client = await createClient(
        const PoolSettings(idleTimeout: Duration(milliseconds: 300)),
      );
      await sendRequests(client, url);
      expect(ports.toSet(), hasLength(3));
    });

    for (final (name, timeout) in [
      ('before the timeout', const Duration(seconds: 30)),
      ('without a timeout', null),
    ]) {
      test('Should keep idle connections $name', () async {
        final (url, ports) = await _startServer();
        final client = await createClient(PoolSettings(idleTimeout: timeout));
        await sendRequests(client, url);
        expect(ports, hasLength(3));
        expect(ports.toSet(), hasLength(1));
      });
    }

    for (final (name, pool) in [
      ('timeout', const PoolSettings(idleTimeout: Duration.zero)),
      ('limit', const PoolSettings(maxIdlePerHost: 0)),
      ('limit alone', const PoolSettings(idleTimeout: null, maxIdlePerHost: 0)),
    ]) {
      test('Should close connections at once if the $name is zero', () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        var connections = 0;
        final closed = StreamController<void>();
        server.listen((socket) {
          connections++;
          socket.listen(
            (_) => socket.write('HTTP/1.1 200 OK\r\ncontent-length: 0\r\n\r\n'),
            onDone: () {
              socket.destroy();
              closed.add(null);
            },
          );
        });
        final client = await createClient(pool);
        final closings = StreamIterator(closed.stream);

        for (var i = 1; i <= 2; i++) {
          await client.get('http://127.0.0.1:${server.port}');
          await closings.moveNext().timeout(const Duration(seconds: 5));
          expect(connections, i);
        }
      });
    }

    test('Should limit the idle connections per host', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final ports = <int>[];
      final waiting = <HttpRequest>[];
      server.listen((request) {
        ports.add(request.connectionInfo!.remotePort);
        waiting.add(request);
        // Answers when all are there, so that each needs its own connection.
        if (waiting.length == 3) {
          for (final request in waiting) {
            request.response.close();
          }
          waiting.clear();
        }
      });
      final client = await createClient(const PoolSettings(maxIdlePerHost: 1));
      for (var i = 0; i < 2; i++) {
        await [
          for (var j = 0; j < 3; j++)
            client.get('http://127.0.0.1:${server.port}'),
        ].wait;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(ports, hasLength(6));
      expect(ports.toSet(), hasLength(5));
    });
  });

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
