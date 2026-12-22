import 'dart:io' hide HttpHeaders;

import 'package:oxhttp/oxhttp.dart' hide HttpRequest;
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

  /// Answers with the received body, and with status 500 as long as [failures]
  /// is positive.
  late HttpServer server;

  /// The number of requests that are still answered with status 500.
  late int failures;

  /// The complete request bodies the server received.
  late List<List<int>> received;

  setUp(() async {
    failures = 0;
    received = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      try {
        final body = await request.expand((chunk) => chunk).toList();
        received.add(body);
        if (failures > 0) {
          failures--;
          response.statusCode = HttpStatus.internalServerError;
          response.write('failed');
        } else if (request.uri.path == '/truncated') {
          // Announces more than it sends, so reading the body fails.
          response.contentLength = 100;
          final socket = await response.detachSocket();
          socket.add([1, 2, 3]);
          await socket.flush();
          socket.destroy();
          return;
        } else {
          response.add(body);
        }
        await response.close();
      } on HttpException {
        // The client aborted the request body.
      }
    });
    addTearDown(() => server.close(force: true));
  });

  /// Creates a client that bypasses any proxy.
  Future<OxHttpClient> createClient({List<Interceptor>? interceptors}) async {
    final client = await OxHttpClient.create(
      settings: const ClientSettings(proxySettings: ProxySettings.noProxy()),
      interceptors: interceptors,
    );
    addTearDown(client.dispose);
    return client;
  }

  /// Returns the URL of [path] on the local server.
  String url([String path = '/']) => 'http://127.0.0.1:${server.port}$path';

  test('Should throw on an invalid method', () async {
    final client = await createClient();

    for (final method in ['BAD METHOD', '']) {
      await expectLater(
        client.request(
          method: HttpMethod(method),
          url: url(),
          expectBody: HttpExpectBody.text,
        ),
        throwsA(
          isA<OxHttpUnknownException>().having(
            (e) => e.message,
            'message',
            contains('Invalid HTTP method'),
          ),
        ),
      );
    }
  });
}
