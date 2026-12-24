import 'dart:async';
import 'dart:io';

import 'package:oxhttp/oxhttp.dart' hide HttpResponse;
import 'package:test/test.dart';

/// Connections of clients that let the platform verify certificates, which are opened
/// in a task of their own.
void main() {
  setUpAll(OxHttp.init);

  /// Accepts connections, but never answers the TLS handshake.
  late ServerSocket server;

  /// Completes with the first connection.
  late Completer<Socket> connected;

  setUp(() async {
    connected = Completer();
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((socket) {
      socket.done.ignore();
      if (!connected.isCompleted) {
        connected.complete(socket);
      }
    });
    addTearDown(server.close);
  });

  /// Creates a client that uses the platform roots.
  Future<OxHttpClient> createClient({TimeoutSettings? timeouts}) =>
      OxHttpClient.create(
        settings: ClientSettings(
          tlsSettings: const TlsSettings(
            rootCertSource: RootCertSource.platform,
          ),
          timeoutSettings: timeouts,
          proxySettings: const ProxySettings.noProxy(),
        ),
      );

  test('Should report a timeout during the handshake', () async {
    const short = Duration(milliseconds: 300);
    for (final timeouts in const [
      TimeoutSettings(connectTimeout: short),
      TimeoutSettings(timeout: short),
      TimeoutSettings(readTimeout: short),
    ]) {
      final client = await createClient(timeouts: timeouts);
      await expectLater(
        client.get('https://127.0.0.1:${server.port}'),
        throwsA(isA<OxHttpTimeoutException>()),
      );
    }
  });

  test('Should close the connection when cancelled', () async {
    final client = await createClient();
    final abort = Completer<void>();
    final request = expectLater(
      client.get(
        'https://127.0.0.1:${server.port}',
        abortTrigger: abort.future,
      ),
      throwsA(isA<OxHttpCancelException>()),
    );
    final socket = await connected.future;
    abort.complete();
    await request;
    // Ends once the client closes the connection.
    await socket
        .drain<void>()
        .catchError((_) {}, test: (e) => e is SocketException)
        .timeout(const Duration(seconds: 10));
  });

  test('Should report a refused connection', () async {
    final port = server.port;
    await server.close();
    final client = await createClient();
    await expectLater(
      client.get('https://127.0.0.1:$port'),
      throwsA(isA<OxHttpConnectionException>()),
    );
  });

  test('Should send plain HTTP requests', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    http.listen((request) => request.response.close());
    final client = await createClient();
    final response = await client.get('http://127.0.0.1:${http.port}');
    expect(response.statusCode, 200);
  });
}
