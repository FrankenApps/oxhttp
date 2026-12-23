import 'dart:io' hide HttpHeaders;
import 'dart:typed_data';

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
        } else if (request.uri.pathSegments case ['redirect', final left]
            when left != '0') {
          response.statusCode = HttpStatus.found;
          response.headers.set('location', '/redirect/${int.parse(left) - 1}');
        } else if (request.uri.path == '/stalled') {
          // Sends a part of the body and then nothing until the client gives up.
          response.statusCode = int.parse(
            request.uri.queryParameters['status'] ?? '200',
          );
          response.contentLength = 100;
          final socket = await response.detachSocket();
          socket.add([1, 2, 3]);
          await socket.drain<void>();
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
  Future<OxHttpClient> createClient({
    List<Interceptor>? interceptors,
    Duration? timeout,
    RedirectSettings? redirectSettings,
  }) async {
    final client = await OxHttpClient.create(
      settings: ClientSettings(
        proxySettings: const ProxySettings.noProxy(),
        timeoutSettings: TimeoutSettings(timeout: timeout),
        redirectSettings: redirectSettings,
      ),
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

  test('Should throw an OxHttpException on a malformed URL', () async {
    final client = await createClient();

    for (final query in [
      null,
      {'a': 'b'},
    ]) {
      await expectLater(
        client.get('http://[malformed', query: query),
        throwsA(isA<OxHttpUnknownException>()),
      );
    }
  });

  test('Should stream a large binary body unchanged', () async {
    final client = await createClient();
    final body = Uint8List.fromList(List.generate(3000000, (i) => i * 7 % 251));

    final response = await client.requestStream(
      method: HttpMethod.post,
      url: url(),
      body: HttpBody.bytes(body),
    );
    final chunks = await response.body.toList();

    expect(chunks.expand((chunk) => chunk), body);
    // The chunks belong to the caller, who may modify them.
    expect(() => chunks.first[0] = 1, returnsNormally);
  });

  group('redirects', () {
    test('Should follow up to the limit', () async {
      final client = await createClient(
        redirectSettings: RedirectSettings.limited(2),
      );

      expect((await client.get(url('/redirect/2'))).statusCode, 200);
      await expectLater(
        client.get(url('/redirect/3')),
        throwsA(isA<OxHttpRedirectException>()),
      );
    });

    test('Should follow no redirect with a limit of 0', () async {
      final client = await createClient(
        redirectSettings: RedirectSettings.limited(0),
      );

      await expectLater(
        client.get(url('/redirect/1')),
        throwsA(isA<OxHttpRedirectException>()),
      );
    });

    test('Should follow every redirect if unlimited', () async {
      final client = await createClient(
        redirectSettings: const RedirectSettings.unlimited(),
      );

      expect((await client.get(url('/redirect/50'))).statusCode, 200);
    });
  });

  group('timeout while reading the body', () {
    for (final (name, send) in <(String, Future<void> Function(OxHttpClient))>[
      ('text', (client) => client.getText(url('/stalled'))),
      ('bytes', (client) => client.getBytes(url('/stalled'))),
      (
        'bytes with receive progress',
        (client) =>
            client.getBytes(url('/stalled'), onReceiveProgress: (_, _) {}),
      ),
      (
        'stream',
        (client) async =>
            (await client.getStream(url('/stalled'))).body.drain<void>(),
      ),
      ('error status', (client) => client.getText(url('/stalled?status=500'))),
    ]) {
      test('Should throw an OxHttpTimeoutException for $name', () async {
        final client = await createClient(
          timeout: const Duration(milliseconds: 500),
        );

        await expectLater(send(client), throwsA(isA<OxHttpTimeoutException>()));
      });
    }
  });

  group('failing body stream', () {
    /// Emits [size] bytes and then an error.
    Stream<List<int>> failingBody(int size) async* {
      yield List.filled(size, 1);
      throw StateError('disk read failed');
    }

    // Bodies above 1 MiB are partly sent before the stream fails.
    for (final (name, size) in [('small', 10), ('large', 2000000)]) {
      for (final length in [null, 2 * size]) {
        test('Should abort a $name body '
            '${length == null ? 'without' : 'with'} a length', () async {
          final client = await createClient();

          await expectLater(
            client.post(
              url(),
              body: HttpBody.stream(failingBody(size), length: length),
            ),
            throwsA(
              isA<OxHttpUnknownException>().having(
                (e) => e.message,
                'message',
                'The request body stream failed: '
                    'Bad state: disk read failed',
              ),
            ),
          );

          expect(received, isEmpty);
        });
      }
    }
  });

  test('Should retry a bytes body with send progress', () async {
    final client = await createClient(interceptors: [RetryInterceptor()]);
    final body = Uint8List.fromList(List.generate(5000, (i) => i % 256));
    final progress = <(int, int)>[];
    failures = 1;

    final response = await client.post(
      url(),
      body: HttpBody.bytes(body),
      onSendProgress: (count, total) => progress.add((count, total)),
    );

    expect(response.statusCode, 200);
    expect(received, [body, body]);
    expect(progress.last, (5000, 5000));
    expect(response.request.body, isA<HttpBodyBytes>());
  });

  group('bytes response with receive progress', () {
    /// Requests bytes from [path] with receive progress.
    Future<HttpBytesResponse> getBytes(
      OxHttpClient client, [
      String path = '/',
    ]) => client.requestBytes(
      method: HttpMethod.post,
      url: url(path),
      body: const HttpBody.text('hello'),
      onReceiveProgress: (_, _) {},
    );

    test('Should be returned by a retry', () async {
      final client = await createClient(interceptors: [RetryInterceptor()]);
      failures = 1;

      final response = await getBytes(client);

      expect(response.body, 'hello'.codeUnits);
      expect(response.request.expectBody, HttpExpectBody.bytes);
      expect(received, hasLength(2));
    });

    test('Should include the body of an error status', () async {
      final client = await createClient();
      failures = 1;

      await expectLater(
        getBytes(client),
        throwsA(
          isA<OxHttpStatusCodeException>()
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.body, 'body', 'failed'.codeUnits),
        ),
      );
    });

    test('Should pass a failure while reading the body to onError', () async {
      final errors = <OxHttpException>[];
      final client = await createClient(
        interceptors: [
          SimpleInterceptor(
            onError: (exception) async {
              errors.add(exception);
              return Interceptor.next();
            },
          ),
        ],
      );

      await expectLater(
        getBytes(client, '/truncated'),
        throwsA(isA<OxHttpConnectionException>()),
      );

      expect(errors, hasLength(1));
    });
  });
}
