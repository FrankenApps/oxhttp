import 'dart:async';
import 'dart:io' hide HttpHeaders;
import 'dart:io' as io show HttpRequest;

import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

/// Matches an [OxWebSocketException] of [kind].
TypeMatcher<OxWebSocketException> wsError(OxWebSocketErrorKind kind) =>
    isA<OxWebSocketException>().having((e) => e.kind, 'kind', kind);

/// An exception of the app, thrown by an interceptor.
class LoginRequiredException extends OxHttpException {
  /// Creates the exception for [request].
  const LoginRequiredException(super.request);
}

void main() {
  setUpAll(OxHttp.init);

  /// Starts a local server and returns its address without a scheme, closed after the
  /// test.
  Future<String> serve(void Function(io.HttpRequest) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(handler, onError: (Object _) {});
    addTearDown(() => server.close(force: true));
    return '127.0.0.1:${server.port}';
  }

  /// Accepts the handshake [request] and echoes every message.
  Future<WebSocket> echo(io.HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    socket.listen(socket.add, onError: (Object _) {});
    return socket;
  }

  /// Answers [request] with [status] instead of opening a WebSocket.
  Future<void> reject(io.HttpRequest request, int status) {
    request.response.statusCode = status;
    return request.response.close();
  }

  /// Creates a client with [interceptors] that bypasses any system proxy, disposed after
  /// the test together with its WebSockets.
  Future<OxHttpClient> createClient({
    ClientSettings settings = const ClientSettings(),
    List<Interceptor>? interceptors,
  }) async {
    final client = await OxHttpClient.create(
      settings: settings.copyWith(proxySettings: const ProxySettings.noProxy()),
      interceptors: interceptors,
    );
    addTearDown(() => client.dispose(cancelRunningRequests: true));
    return client;
  }

  /// Asserts that [connection] is open to an [echo] server.
  Future<void> expectOpen(OxWebSocketConnection connection) async {
    final message = connection.stream.first;
    await connection.sendText('hello');
    expect((await message as OxWebSocketText).text, 'hello');
  }

  group('Settings', () {
    test('Should send the stored cookies and store received ones', () async {
      final cookies = <String?>[];
      final address = await serve((request) {
        cookies.add(request.headers.value('cookie'));
        request.response.headers.add('set-cookie', 'socket=2');
        echo(request);
      });
      final client = await createClient(
        settings: const ClientSettings(cookieSettings: CookieSettings()),
      );
      client.addCookie(
        const OxHttpCookie(name: 'login', value: '1', domain: '127.0.0.1'),
      );

      await client.connectWebSocket('ws://$address');
      expect(client.getCookies().map((c) => '${c.name}=${c.value}').toSet(), {
        'login=1',
        'socket=2',
      });
      client.removeCookie(
        const OxHttpCookie(name: 'login', value: '', domain: '127.0.0.1'),
      );
      await client.connectWebSocket('ws://$address');
      expect(cookies, ['login=1', 'socket=2']);
    });

    test('Should store the cookies of a rejected handshake', () async {
      final address = await serve((request) {
        request.response.headers.add('set-cookie', 'attempt=1');
        reject(request, 401);
      });
      final client = await createClient(
        settings: const ClientSettings(cookieSettings: CookieSettings()),
      );
      await expectLater(
        client.connectWebSocket('ws://$address'),
        throwsA(wsError(OxWebSocketErrorKind.handshake)),
      );
      expect(client.getCookies().single.name, 'attempt');
    });

    test('Should use the base URL with an http or ws scheme', () async {
      final paths = <String>[];
      final address = await serve((request) {
        paths.add('${request.uri}');
        echo(request);
      });
      for (final scheme in ['http', 'HTTP', 'ws']) {
        final client = await createClient(
          settings: ClientSettings(baseUrl: '$scheme://$address/api'),
        );
        await expectOpen(await client.connectWebSocket('/$scheme?a=1'));
      }
      expect(paths, ['/api/http?a=1', '/api/HTTP?a=1', '/api/ws?a=1']);
    });

    test('Should require a ws URL without a base URL', () async {
      final client = await createClient();
      for (final url in ['http://127.0.0.1:1', '/path', 'ws://a:b@host']) {
        await expectLater(
          client.connectWebSocket(url),
          throwsA(wsError(OxWebSocketErrorKind.configuration)),
        );
      }
      await expectLater(
        client.connectWebSocket('ws://127.0.0.1:1', maxMessageSize: 0),
        throwsArgumentError,
      );
    });

    test('Should apply the timeouts to the handshake', () async {
      final address = await serve((_) {});
      const timeout = Duration(milliseconds: 100);
      for (final settings in const [
        TimeoutSettings(timeout: timeout),
        TimeoutSettings(readTimeout: timeout),
      ]) {
        final client = await createClient(
          settings: ClientSettings(timeoutSettings: settings),
        );
        await expectLater(
          client.connectWebSocket('ws://$address'),
          throwsA(wsError(OxWebSocketErrorKind.timeout)),
        );
      }
    });

    test('Should not apply the read timeout to the open WebSocket', () async {
      final client = await createClient(
        settings: const ClientSettings(
          timeoutSettings: TimeoutSettings(
            readTimeout: Duration(milliseconds: 200),
          ),
        ),
      );
      final connection = await client.connectWebSocket(
        'ws://${await serve(echo)}',
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await expectOpen(connection);
    });
  });

  group('Dispose', () {
    test('Should leave WebSockets open', () async {
      final client = await createClient();
      final connection = await client.connectWebSocket(
        'ws://${await serve(echo)}',
      );
      addTearDown(connection.abort);
      client.dispose();
      await expectOpen(connection);
    });

    test('Should end WebSockets when cancelling requests', () async {
      final closed = Completer<void>();
      final address = await serve((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((_) {}, onError: (Object _) {}, onDone: closed.complete);
      });
      final client = await createClient();
      final connection = await client.connectWebSocket('ws://$address');
      client.dispose(cancelRunningRequests: true);
      await connection.done;
      await closed.future;
      expect(connection.closeCode, 1006);
      expect(connection.error, isNull);
      await expectLater(
        connection.sendText('late'),
        throwsA(wsError(OxWebSocketErrorKind.closed)),
      );
    });

    test('Should cancel a running handshake', () async {
      final received = Completer<void>();
      final address = await serve((_) => received.complete());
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
      final failure = expectLater(
        client.connectWebSocket('ws://$address'),
        throwsA(wsError(OxWebSocketErrorKind.closed)),
      );
      await received.future;
      client.dispose(cancelRunningRequests: true);
      await failure;
      expect(errors.single, isA<OxHttpCancelException>());
    });

    test('Should reject new WebSockets', () async {
      final client = await createClient();
      client.dispose();
      await expectLater(
        client.connectWebSocket('ws://127.0.0.1:1'),
        throwsA(isA<OxHttpClientDisposedException>()),
      );
    });
  });

  group('Interceptors', () {
    test('Should see and change the handshake', () async {
      final headers = <String?>[];
      final address = await serve((request) {
        headers
          ..add('${request.uri}')
          ..add(request.headers.value('authorization'));
        request.response.headers.add('x-server', 'yes');
        echo(request);
      });
      late HttpRequest request;
      late HttpResponse response;
      final client = await createClient(
        interceptors: [
          SimpleInterceptor(
            beforeRequest: (r) async {
              request = r;
              return Interceptor.next(
                r
                    .copyWith(url: '${r.url}/v2', query: {'a': 'b c'})
                    .addHeader(name: HttpHeaderName.authorization, value: 'me'),
              );
            },
            afterResponse: (r) async {
              response = r;
              return Interceptor.next();
            },
            onError: (e) => fail('$e'),
          ),
        ],
      );
      final connection = await client.connectWebSocket('ws://$address');
      expect(headers, ['/v2?a=b+c', 'me']);
      expect(request.method.value, 'GET');
      expect(request.expectBody, HttpExpectBody.webSocket);
      expect(response, isA<HttpWebSocketResponse>());
      expect(response.statusCode, 101);
      expect(response.reasonPhrase, 'Switching Protocols');
      expect(response.headerMap['x-server'], 'yes');
      expect(response.url, 'ws://$address/v2?a=b+c');
      expect(response.remotePort, int.parse(address.split(':').last));
      expect((response as HttpWebSocketResponse).connection, same(connection));
      await expectOpen(connection);
    });

    test('Should be skipped if requested', () async {
      final client = await createClient(
        interceptors: [
          SimpleInterceptor(
            beforeRequest: (_) => fail('beforeRequest'),
            afterResponse: (_) => fail('afterResponse'),
            onError: (_) => fail('onError'),
          ),
        ],
      );
      final address = await serve(
        (request) =>
            request.uri.path == '/' ? echo(request) : reject(request, 403),
      );
      await expectOpen(
        await client.connectWebSocket('ws://$address/', skipInterceptors: true),
      );
      await expectLater(
        client.connectWebSocket('ws://$address/no', skipInterceptors: true),
        throwsA(wsError(OxWebSocketErrorKind.handshake)),
      );
    });

    test('Should receive failures as exceptions of requests', () async {
      final address = await serve((request) {
        final status = int.parse(request.uri.path.substring(1));
        request.response.headers.add('x-status', status);
        reject(request, status);
      });
      final errors = <OxHttpException>[];
      final client = await createClient(
        settings: const ClientSettings(throwOnStatusCode: false),
        interceptors: [
          SimpleInterceptor(
            onError: (exception) async {
              errors.add(exception);
              return Interceptor.next();
            },
          ),
        ],
      );
      for (final status in [200, 302, 401]) {
        await expectLater(
          client.connectWebSocket('ws://$address/$status'),
          throwsA(
            wsError(OxWebSocketErrorKind.handshake)
                .having((e) => e.statusCode, 'statusCode', status),
          ),
        );
        expect(
          errors.removeLast(),
          isA<OxHttpStatusCodeException>()
              .having((e) => e.statusCode, 'statusCode', status)
              .having((e) => e.headerMap['x-status'], 'header', '$status')
              .having((e) => e.body, 'body', isNull),
        );
      }
      // Nothing listens on the port of a closed server.
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      await expectLater(
        client.connectWebSocket('ws://127.0.0.1:$port'),
        throwsA(wsError(OxWebSocketErrorKind.connection)),
      );
      expect(errors.single, isA<OxHttpConnectionException>());
    });

    test('Should repeat the handshake with a refreshed token', () async {
      var token = 'expired';
      final received = <String?>[];
      final address = await serve((request) {
        final header = request.headers.value('authorization');
        received.add(header);
        header == 'fresh' ? echo(request) : reject(request, 401);
      });
      final client = await createClient(
        interceptors: [
          SimpleInterceptor(
            beforeRequest: (request) async => Interceptor.next(
              request.addHeader(
                name: HttpHeaderName.authorization,
                value: token,
              ),
            ),
          ),
          RetryInterceptor(
            shouldRetry: (_, exception) =>
                exception is OxHttpStatusCodeException &&
                exception.statusCode == 401,
            beforeRetry: (_, _, _, _) async {
              token = 'fresh';
              return null;
            },
          ),
        ],
      );
      final connection = await client.connectWebSocket('ws://$address');
      expect(received, ['expired', 'fresh']);
      await expectOpen(connection);
    });

    test('Should report the last failure if the retries fail', () async {
      var requests = 0;
      final address = await serve(
        (request) => reject(request, 500 + requests++),
      );
      final client = await createClient(
        interceptors: [RetryInterceptor(maxRetries: 2)],
      );
      await expectLater(
        client.connectWebSocket('ws://$address'),
        throwsA(
          wsError(OxWebSocketErrorKind.handshake)
              .having((e) => e.statusCode, 'statusCode', 502),
        ),
      );
      expect(requests, 3);
    });

    test('Should wait before a retry as long as the server asks for', () async {
      final requests = <Duration>[];
      final watch = Stopwatch()..start();
      final address = await serve((request) {
        requests.add(watch.elapsed);
        if (requests.length > 1) {
          echo(request);
        } else {
          request.response.headers.set('Retry-After', '1');
          reject(request, 503);
        }
      });
      final client = await createClient(
        interceptors: [
          RetryInterceptor(maxRetryAfter: const Duration(seconds: 5)),
        ],
      );
      await expectOpen(await client.connectWebSocket('ws://$address'));
      expect(requests, hasLength(2));
      expect(
        requests[1] - requests[0],
        greaterThan(const Duration(milliseconds: 900)),
      );
    });

    test('Should pass on the exception of an interceptor', () async {
      final client = await createClient(
        interceptors: [
          SimpleInterceptor(
            onError: (exception) async =>
                throw LoginRequiredException(exception.request),
          ),
        ],
      );
      final address = await serve((request) => reject(request, 401));
      await expectLater(
        client.connectWebSocket('ws://$address'),
        throwsA(isA<LoginRequiredException>()),
      );
    });

    test('Should close the WebSocket if the response is rejected', () async {
      final closed = Completer<void>();
      final address = await serve((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((_) {}, onError: (Object _) {}, onDone: closed.complete);
      });
      final client = await createClient(
        interceptors: [
          SimpleInterceptor(
            afterResponse: (response) async =>
                throw LoginRequiredException(response.request),
          ),
        ],
      );
      await expectLater(
        client.connectWebSocket('ws://$address'),
        throwsA(isA<LoginRequiredException>()),
      );
      await closed.future;
    });

    test('Should close a WebSocket that a retry replaces', () async {
      final closed = Completer<void>();
      final sockets = <WebSocket>[];
      final address = await serve((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        final isFirst = sockets.length == 1;
        socket.listen(
          socket.add,
          onError: (Object _) {},
          onDone: isFirst ? closed.complete : null,
        );
      });
      final client = await createClient(
        interceptors: [
          RetryInterceptor(
            shouldRetry: (response, _) =>
                response != null && sockets.length == 1,
          ),
        ],
      );
      final connection = await client.connectWebSocket('ws://$address');
      await closed.future;
      expect(sockets, hasLength(2));
      await expectOpen(connection);
    });

    test('Should fail if resolved with another response', () async {
      final client = await createClient(
        interceptors: [
          SimpleInterceptor(
            beforeRequest: (request) async => Interceptor.resolve(
              HttpTextResponse(
                remoteIp: null,
                request: request,
                version: HttpVersion.http1_1,
                statusCode: 200,
                headers: const [],
                body: 'cached',
              ),
            ),
          ),
        ],
      );
      await expectLater(
        client.connectWebSocket('ws://127.0.0.1:1'),
        throwsA(
          wsError(OxWebSocketErrorKind.handshake)
              .having((e) => e.message, 'message', contains('interceptor')),
        ),
      );
    });
  });

  group('Requests', () {
    test('Should open a WebSocket and respect the abort trigger', () async {
      final address = await serve(
        (request) => request.uri.path == '/' ? echo(request) : null,
      );
      final client = await createClient();
      final abort = Completer<void>();

      /// Returns a handshake request for [path], cancelled by [abort].
      BaseHttpRequest request(String path) => BaseHttpRequest(
        url: 'ws://$address$path',
        expectBody: HttpExpectBody.webSocket,
        webSocketOptions: OxWebSocketOptions(),
        abortTrigger: abort.future,
      );

      final response = await client.send(request('/'));
      final cancelled = expectLater(
        client.send(request('/hang')),
        throwsA(isA<OxHttpCancelException>()),
      );
      abort.complete();
      await cancelled;
      // The trigger only cancels the handshake.
      await expectOpen((response as HttpWebSocketResponse).connection);
    });

    test('Should reject requests that cannot be a handshake', () {
      const expectBody = HttpExpectBody.webSocket;
      final options = OxWebSocketOptions();
      expect(
        () => BaseHttpRequest(url: 'ws://host', expectBody: expectBody),
        throwsArgumentError,
      );
      expect(
        () => BaseHttpRequest(
          method: HttpMethod.post,
          url: 'ws://host',
          expectBody: expectBody,
          webSocketOptions: options,
        ),
        throwsArgumentError,
      );
      expect(
        () => BaseHttpRequest(
          url: 'ws://host',
          body: const HttpBody.text(''),
          expectBody: expectBody,
          webSocketOptions: options,
        ),
        throwsArgumentError,
      );
    });
  });
}
