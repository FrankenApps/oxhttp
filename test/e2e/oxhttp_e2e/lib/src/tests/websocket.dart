import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Matches an [OxWebSocketException] of [kind].
TypeMatcher<OxWebSocketException> _wsError(OxWebSocketErrorKind kind) =>
    isA<OxWebSocketException>().having((e) => e.kind, 'kind', kind);

/// WebSockets over `ws://` and `wss://` against the server's echo endpoint.
///
/// The server first sends the handshake request as JSON, then echoes every
/// message; `close:<code>:<reason>` makes it close the connection.
void defineWebSocketTests(E2eContext e2e) {
  for (final transport in [Transport.http1, Transport.http2]) {
    final scheme = transport.secure ? 'wss' : 'ws';
    e2e.group('WebSocket over $scheme://', () {
      /// Returns the WebSocket URL of [path].
      String url(String path, {String? host}) =>
          e2e.url(transport, path, host: host).replaceFirst('http', 'ws');

      /// Connects to [path], aborted after the test.
      Future<OxWebSocketConnection> connect(
        String path, {
        ClientSettings? settings,
        HttpHeaders? headers,
        List<String> protocols = const [],
        Duration? pingInterval,
      }) async {
        final connection = await OxWebSocketConnection.connect(
          url(path),
          settings: settings ?? e2e.settings(transport),
          headers: headers,
          protocols: protocols,
          pingInterval: pingInterval,
        );
        e2e.harness.addTearDown(() async {
          connection.abort();
          await connection.done;
        });
        return connection;
      }

      e2e.test(
        'Should send the handshake with headers, query and subprotocols',
        () async {
          final connection = await connect(
            '/ws?token=a%20b',
            headers: const HttpHeaders.rawMap({'X-E2E': 'yes'}),
            protocols: ['e2e.v1', 'e2e.v2'],
          );
          expect(connection.protocol, 'e2e.v1');
          final hello = await connection.stream.first as OxWebSocketText;
          final handshake = jsonDecode(hello.text) as Map<String, Object?>;
          expect(handshake['path'], '/ws');
          expect(handshake['rawQuery'], 'token=a%20b');
          expect(handshake['tls'], transport.secure);
          expect(handshake['headers'], contains(equals(['x-e2e', 'yes'])));
        },
      );

      e2e.test('Should keep an idle connection open with pings', () async {
        final connection = await connect(
          '/ws',
          pingInterval: const Duration(milliseconds: 500),
        );
        final messages = StreamIterator(connection.stream);
        e2e.harness.addTearDown(messages.cancel);
        expect(await messages.moveNext(), isTrue, reason: 'handshake info');
        await Future<void>.delayed(const Duration(seconds: 2));
        await connection.sendText('still open');
        expect(await messages.moveNext(), isTrue);
        expect((messages.current as OxWebSocketText).text, 'still open');
      });

      e2e.test('Should fail if the server does not answer a ping', () async {
        final connection = await connect(
          '/ws',
          pingInterval: const Duration(seconds: 1),
        );
        final failure = expectLater(
          connection.stream.skip(1),
          emitsInOrder([
            emitsError(_wsError(OxWebSocketErrorKind.timeout)),
            emitsDone,
          ]),
        );
        await connection.sendText('hang');
        await failure;
        expect(connection.closeCode, 1006);
        expect(connection.error?.message, contains('did not answer'));
      });

      e2e.test(
        'Should echo text, binary, empty and large messages in order',
        () async {
          final connection = await connect('/ws');
          final messages = StreamIterator(connection.stream);
          e2e.harness.addTearDown(messages.cancel);
          expect(await messages.moveNext(), isTrue, reason: 'handshake info');

          final large = Uint8List.fromList([
            for (var i = 0; i < 1 << 20; i++) i % 251,
          ]);
          await connection.sendText('hello 🌍');
          await connection.sendBytes(Uint8List.fromList([0, 255, 128, 1]));
          await connection.sendText('');
          await connection.sendBytes(large);

          expect(await messages.moveNext(), isTrue);
          expect((messages.current as OxWebSocketText).text, 'hello 🌍');
          expect(await messages.moveNext(), isTrue);
          expect((messages.current as OxWebSocketBinary).bytes, [
            0,
            255,
            128,
            1,
          ]);
          expect(await messages.moveNext(), isTrue);
          expect((messages.current as OxWebSocketText).text, '');
          expect(await messages.moveNext(), isTrue);
          expect((messages.current as OxWebSocketBinary).bytes, large);
        },
      );

      e2e.test(
        'Should close with a code and reason chosen by the client',
        () async {
          final connection = await connect('/ws');
          await connection.close(code: 4000, reason: 'bye ✓');
          expect(connection.isClosed, isTrue);
          expect(connection.closeCode, 4000);
          expect(connection.closeReason, 'bye ✓');
        },
      );

      e2e.test('Should report a close initiated by the server', () async {
        final connection = await connect('/ws');
        final messages = connection.stream.toList();
        await connection.sendText('close:4321:server says bye');
        await connection.done;
        expect(await messages, hasLength(1), reason: 'only the handshake info');
        expect(connection.closeCode, 4321);
        expect(connection.closeReason, 'server says bye');
      });

      e2e.test(
        'Should fail the handshake on an endpoint that is no WebSocket',
        () async {
          await expectLater(
            connect('/echo'),
            throwsA(
              _wsError(OxWebSocketErrorKind.handshake)
                  .having((e) => e.statusCode, 'statusCode', 200),
            ),
          );
        },
      );

      e2e.test(
        'Should connect even if the client prefers HTTP/2 or HTTP/3',
        () async {
          for (final preference in [
            HttpVersionPref.http2,
            HttpVersionPref.http3,
          ]) {
            final connection = await connect(
              '/ws',
              settings: e2e
                  .settings(transport)
                  .copyWith(httpVersionPref: preference),
            );
            final hello = await connection.stream.first as OxWebSocketText;
            expect(jsonDecode(hello.text), containsPair('path', '/ws'));
          }
        },
      );

      e2e.test(
        'Should share the cookies, base URL and interceptors of a client',
        () async {
          final responses = <HttpResponse>[];
          final client = await OxHttpClient.create(
            settings: e2e.settings(
              transport,
              baseUrl: e2e.url(transport, '', host: 'example.test'),
              cookieSettings: const CookieSettings(),
            ),
            interceptors: [
              SimpleInterceptor(
                beforeRequest: (request) async => Interceptor.next(
                  request.addHeader(
                    name: HttpHeaderName.authorization,
                    value: 'Bearer e2e',
                  ),
                ),
                afterResponse: (response) async {
                  responses.add(response);
                  return Interceptor.next();
                },
              ),
            ],
          );
          e2e.harness.addTearDown(
            () => client.dispose(cancelRunningRequests: true),
          );
          await client.get(
            '/cookies',
            queryRaw: [
              (
                'set',
                'session=abc; Path=/${transport.secure ? '; Secure' : ''}',
              ),
            ],
          );

          final connection = await client.connectWebSocket('/ws');
          final hello = await connection.stream.first as OxWebSocketText;
          final handshake = jsonDecode(hello.text) as Map<String, Object?>;
          expect(
            handshake['headers'],
            allOf(
              contains(equals(['cookie', 'session=abc'])),
              contains(equals(['authorization', 'Bearer e2e'])),
            ),
          );
          final response = responses.last;
          expect(response, isA<HttpWebSocketResponse>());
          expect(response.url, url('/ws', host: 'example.test'));
          expect(response.certificate, transport.secure ? isNotNull : isNull);
        },
      );

      e2e.test('Should end with the running requests of a client', () async {
        final client = await e2e.client(transport);
        final connection = await client.connectWebSocket(url('/ws'));
        client.dispose(cancelRunningRequests: true);
        await connection.done;
        expect(connection.closeCode, 1006);
      });

      if (transport.secure) {
        e2e.test('Should reject the server unless its CA is trusted', () async {
          await expectLater(
            connect(
              '/ws',
              settings: e2e.settings(
                transport,
                tlsSettings: const TlsSettings(),
              ),
            ),
            throwsA(_wsError(OxWebSocketErrorKind.connection)),
          );
          await expectLater(
            connect(
              '/ws',
              settings: e2e.settings(
                transport,
                tlsSettings: TlsSettings(
                  rootCertSource: RootCertSource.none,
                  trustedRootCertificates: [e2e.server.unrelatedCaPem],
                ),
              ),
            ),
            throwsA(_wsError(OxWebSocketErrorKind.connection)),
          );
        });
      }
    });
  }
}
