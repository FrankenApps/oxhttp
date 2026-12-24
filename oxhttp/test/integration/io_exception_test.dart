import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:oxhttp/oxhttp.dart' hide HttpHeaders, HttpResponse;
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

  /// Creates an adapter with [timeouts] and [interceptors], which is closed after the test.
  Future<IoCompatibleClient> createAdapter({
    TimeoutSettings? timeouts,
    List<Interceptor>? interceptors,
  }) async {
    final client = await IoCompatibleClient.create(
      settings: ClientSettings(
        proxySettings: const ProxySettings.noProxy(),
        timeoutSettings: timeouts,
      ),
      interceptors: interceptors,
    );
    addTearDown(client.close);
    return client;
  }

  /// Returns a URL whose port refuses connections.
  Future<Uri> refusedUrl() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return Uri.parse('http://127.0.0.1:$port/');
  }

  /// Starts a server that answers every request with [response] and then closes the
  /// connection, or keeps it open if [response] is null. Returns its URL.
  Future<Uri> serve(String? response) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <Socket>[];
    addTearDown(() async {
      await server.close();
      for (final socket in sockets) {
        socket.destroy();
      }
    });
    server.listen((socket) {
      sockets.add(socket);
      socket.done.ignore();
      socket.listen((_) async {
        if (response != null) {
          socket.write(response);
          await socket.flush();
          await socket.close();
        }
      }, onError: (Object _) {});
    });
    return Uri.parse('http://127.0.0.1:${server.port}/');
  }

  /// Starts a server that redirects `/n` to `/n-1` until `/0`, and returns its URL.
  Future<Uri> redirecting() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      final remaining = int.parse(request.uri.pathSegments.single);
      if (remaining > 0) {
        request.response
          ..statusCode = 302 + remaining % 2
          ..headers.set('location', '/${remaining - 1}');
      }
      request.response.close();
    });
    return Uri.parse('http://127.0.0.1:${server.port}/');
  }

  /// Returns what a GET request to [url] with [client] throws, before or while the body is
  /// read.
  Future<Object?> failure(HttpClient client, Uri url) async {
    try {
      final response = await (await client.getUrl(url)).close();
      await response.drain<void>();
      return null;
    } catch (e) {
      return e;
    }
  }

  // The same expectations for the original shows that the adapter matches it.
  for (final (name, createClient) in [
    ('IoCompatibleClient', createAdapter),
    ('HttpClient', () async => HttpClient()..findProxy = null),
  ]) {
    group(name, () {
      late HttpClient client;

      setUp(() async => client = await createClient());
      tearDown(() => client.close(force: true));

      test('Should throw a SocketException without a connection', () async {
        final refused = await failure(client, await refusedUrl());
        expect(refused, isA<SocketException>());
        expect((refused as SocketException).message, isNotEmpty);
        expect(
          await failure(client, Uri.parse('http://oxhttp.invalid/')),
          isA<SocketException>(),
        );
      });

      test('Should throw an HttpException if the connection is lost', () async {
        for (final response in [
          '',
          'HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\npart',
          'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n4\r\npart',
        ]) {
          final url = await serve(response);
          final error = await failure(client, url);
          expect(error, isA<HttpException>(), reason: response);
          expect((error as HttpException).uri, url);
        }
      });

      test('Should throw an HttpException for an invalid response', () async {
        expect(
          await failure(client, await serve('something else\r\n\r\n')),
          isA<HttpException>(),
        );
      });

      test('Should throw a HandshakeException for its certificate', () async {
        const fixtures = 'test/fixtures/websocket';
        final server = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          SecurityContext()
            ..useCertificateChain('$fixtures/server.pem')
            ..usePrivateKey('$fixtures/server.key'),
        );
        addTearDown(() => server.close(force: true));
        server.listen((_) {}, onError: (Object _) {});

        expect(
          await failure(client, Uri.parse('https://127.0.0.1:${server.port}/')),
          isA<HandshakeException>(),
        );
      });

      test('Should return the redirects', () async {
        final url = await redirecting();
        final response = await (await client.getUrl(url.resolve('3'))).close();
        await response.drain<void>();
        expect(
          response.redirects.map(
            (r) => (r.statusCode, r.method, url.resolveUri(r.location)),
          ),
          [
            (303, 'GET', url.resolve('2')),
            (302, 'GET', url.resolve('1')),
            (303, 'GET', url.resolve('0')),
          ],
        );
        final wrapped = await IOClient(client)
            .send(http.Request('GET', url.resolve('3')));
        await wrapped.stream.drain<void>();
        expect(
          url.resolveUri((wrapped as http.BaseResponseWithUrl).url),
          url.resolve('0'),
        );
        final direct = await (await client.getUrl(url.resolve('0'))).close();
        await direct.drain<void>();
        expect(direct.redirects, isEmpty);
      });

      test('Should throw a RedirectException for too many', () async {
        final url = await redirecting();
        final request = await client.getUrl(url.resolve('4'));
        request.maxRedirects = 2;
        try {
          await request.close();
          fail('Should throw');
        } on RedirectException catch (e) {
          expect(e.message, 'Redirect limit exceeded');
          expect(e.redirects, hasLength(2));
          expect(url.resolveUri(e.uri!), url.resolve('2'));
        }
      });

      test('Should throw an HttpException if aborted', () async {
        final request = await client.getUrl(await serve(null));
        final result = expectLater(
          request.close(),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              'Request has been aborted',
            ),
          ),
        );
        request.abort();
        await result;
      });

      test('Should throw the exception it is aborted with', () async {
        final request = await client.getUrl(await serve(null));
        final result = expectLater(
          request.close(),
          throwsA(isA<FormatException>()),
        );
        request.abort(const FormatException('changed my mind'));
        await result;
        await expectLater(request.done, throwsA(isA<FormatException>()));
      });

      test('Should throw a StateError after it is closed', () async {
        client.close();
        await expectLater(
          () => client.getUrl(Uri.parse('http://127.0.0.1/')),
          throwsStateError,
        );
      });

      test('Should throw exceptions that IOClient converts', () async {
        final wrapped = IOClient(client);

        await expectLater(
          wrapped.get(await refusedUrl()),
          throwsA(allOf(isA<http.ClientException>(), isA<SocketException>())),
        );
        await expectLater(
          wrapped.get(await serve('')),
          throwsA(isA<http.ClientException>()),
        );
      });
    });
  }

  group('Original exception', () {
    test('Should be the same object', () async {
      final client = await createAdapter();

      final refused = await failure(client, await refusedUrl());
      expect(refused, isNot(isA<HttpException>()));
      expect(
        refused,
        isA<OxHttpConnectionException>()
            .having((e) => e.wasConnected, 'wasConnected', isFalse)
            .having((e) => e.message, 'message', contains('ConnectionRefused')),
      );
      final lost = await failure(client, await serve(''));
      expect(lost, isNot(isA<SocketException>()));
      expect(
        lost,
        isA<OxHttpConnectionException>().having(
          (e) => e.wasConnected,
          'wasConnected',
          isTrue,
        ),
      );
    });

    test('Should also be a SocketException if it is a timeout', () async {
      final client = await createAdapter(
        timeouts: const TimeoutSettings(timeout: Duration(milliseconds: 200)),
      );

      expect(
        await failure(client, await serve(null)),
        allOf(isA<SocketException>(), isA<OxHttpTimeoutException>()),
      );
    });

    test('Should also be an HttpException if the body is aborted', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response
          ..bufferOutput = false
          ..write('part');
      });
      final client = await createAdapter();
      final request = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/'),
      );
      final response = await request.close();

      await expectLater(
        response.map((chunk) {
          request.abort();
          return utf8.decode(chunk);
        }),
        emitsInOrder([
          'part',
          emitsError(allOf(isA<HttpException>(), isA<OxHttpCancelException>())),
        ]),
      );
    });

    test('Should not change if an interceptor throws its own', () async {
      final client = await createAdapter(
        interceptors: [
          SimpleInterceptor(
            beforeRequest: (request) async => throw _CustomException(request),
          ),
        ],
      );

      expect(
        await failure(client, Uri.parse('http://127.0.0.1/')),
        isA<_CustomException>(),
      );
    });
  });
}

/// An exception of the user.
class _CustomException extends OxHttpException {
  const _CustomException(super.request);
}
