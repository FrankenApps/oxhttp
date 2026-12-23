import 'dart:async';
import 'dart:io' hide HttpHeaders;
import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart' hide HttpRequest;
import 'package:test/test.dart';

/// Settings that bypass any system proxy for the local test servers.
const localSettings = ClientSettings(proxySettings: ProxySettings.noProxy());

void main() {
  setUpAll(OxHttp.init);

  /// Starts a local server, over TLS if [context] is given, closed after the test.
  Future<HttpServer> serve(
    void Function(HttpRequest) handler, {
    SecurityContext? context,
  }) async {
    final server = context == null
        ? await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        : await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context);
    server.listen(handler, onError: (Object _) {});
    addTearDown(() => server.close(force: true));
    return server;
  }

  /// Connects to [path] on [server].
  Future<OxWebSocketConnection> connect(
    HttpServer server, {
    String path = '/',
    ClientSettings settings = localSettings,
    List<String> protocols = const [],
    HttpHeaders? headers,
    int maxMessageSize = 16 * 1024 * 1024,
    Duration closeTimeout = const Duration(seconds: 5),
  }) async {
    final connection = await OxWebSocketConnection.connect(
      'ws://127.0.0.1:${server.port}$path',
      settings: settings,
      protocols: protocols,
      headers: headers,
      maxMessageSize: maxMessageSize,
      closeTimeout: closeTimeout,
    );
    addTearDown(() async {
      connection.abort();
      await connection.done;
    });
    return connection;
  }

  /// The number of MiB sent by [flood].
  const floodMiB = 200;

  /// Starts a server that sends [floodMiB] in messages of [size] bytes, as fast as the client
  /// reads them.
  ///
  /// The bytes of each message are its index modulo 256. The returned function waits until
  /// the client stops reading and returns the number of MiB sent by then.
  Future<(HttpServer, Future<int> Function())> flood(int size) async {
    final count = floodMiB * 1024 * 1024 ~/ size;
    var sent = 0;
    final server = await serve((request) async {
      final socket = await WebSocketTransformer.upgrade(
        request,
        compression: CompressionOptions.compressionOff,
      );
      socket.listen((_) {}, onError: (Object _) {});
      await socket.addStream(
        Stream.fromIterable(Iterable.generate(count)).map((i) {
          sent++;
          return Uint8List(size)..fillRange(0, size, i);
        }),
      );
      await socket.close();
    });

    /// Waits until [sent] does not change anymore.
    Future<int> stalled() async {
      var previous = -1;
      while (sent == 0 || sent != previous) {
        previous = sent;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      return sent * size ~/ (1024 * 1024);
    }

    return (server, stalled);
  }

  for (final size in [1024 * 1024, 10 * 1024]) {
    test('Should stop reading messages of $size bytes while paused', () async {
      final (server, stalled) = await flood(size);
      final connection = await connect(server);
      var received = 0;
      var intact = true;
      final done = Completer<void>();
      final subscription = connection.stream.listen((message) {
        final bytes = (message as OxWebSocketBinary).bytes;
        intact &= bytes.length == size;
        intact &= bytes.first == received % 256 && bytes.last == bytes.first;
        received++;
      }, onDone: done.complete);
      subscription.pause();

      // The limit of 64 MiB and the socket buffers of both sides.
      expect(await stalled(), inInclusiveRange(60, floodMiB ~/ 2));
      expect(received, 0);

      subscription.resume();
      await done.future.timeout(const Duration(seconds: 20));
      expect(received, floodMiB * 1024 * 1024 ~/ size);
      expect(intact, isTrue);
      expect(connection.closeCode, 1005);
    });
  }

  test('Should stop reading without a stream listener', () async {
    final (server, stalled) = await flood(1024 * 1024);
    final connection = await connect(server);

    expect(await stalled(), inInclusiveRange(60, floodMiB ~/ 2));

    expect(await connection.stream.length, floodMiB);
  });

  test('Should close while too many messages are unread', () async {
    final (server, stalled) = await flood(1024 * 1024);
    final connection = await connect(server);
    expect(await stalled(), lessThan(floodMiB));

    await connection.close().timeout(const Duration(seconds: 20));

    expect(connection.error, isNull);
    expect(connection.closeCode, 1000);
    // The messages received before are still delivered.
    expect(await connection.stream.length, greaterThanOrEqualTo(60));
  });

  test('preserves early, text, empty and arbitrary binary messages', () async {
    final server = await serve((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add('early');
      socket.listen(socket.add);
    });
    final connection = await connect(server);
    // Deliberately send before subscribing to the public stream.
    await connection.sendText('hello 🌍');
    await connection.sendBytes(Uint8List.fromList([0, 255, 128, 1]));
    await connection.sendText('');
    await connection.sendBytes(Uint8List(0));
    final messages = StreamIterator(connection.stream);
    addTearDown(messages.cancel);
    for (final expected in ['early', 'hello 🌍']) {
      expect(await messages.moveNext(), isTrue);
      expect((messages.current as OxWebSocketText).text, expected);
    }
    expect(await messages.moveNext(), isTrue);
    expect((messages.current as OxWebSocketBinary).bytes, [0, 255, 128, 1]);
    expect(await messages.moveNext(), isTrue);
    expect((messages.current as OxWebSocketText).text, '');
    expect(await messages.moveNext(), isTrue);
    expect((messages.current as OxWebSocketBinary).bytes, isEmpty);
    await connection.close(code: 4001, reason: 'finished ✓');
    expect(connection.isClosed, isTrue);
    expect(connection.closeCode, 4001);
    expect(connection.closeReason, 'finished ✓');
    expect(await messages.moveNext(), isFalse);
  });

  test(
    'orders concurrent sends before close, snapshots binary input',
    () async {
      final received = <Object>[];
      final peerDone = Completer<void>();
      final server = await serve((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen(
          (message) => received.add(message as Object),
          onDone: peerDone.complete,
        );
      });
      final connection = await connect(server);
      final bytes = Uint8List.fromList([1, 2, 3]);
      final sends = [
        connection.sendBytes(bytes),
        for (var i = 0; i < 40; i++) connection.sendText('$i'),
      ];
      bytes[0] = 99;
      final close = connection.close();
      expect(identical(close, connection.close()), isTrue);
      await Future.wait(sends);
      await close;
      await peerDone.future;
      expect(received.first, [1, 2, 3]);
      expect(received.skip(1), [for (var i = 0; i < 40; i++) '$i']);
      await expectLater(
        connection.sendText('late'),
        throwsA(wsError(OxWebSocketErrorKind.closed)),
      );
    },
  );

  test('passes headers, base URL, query and negotiates subprotocol', () async {
    final server = await serve((request) async {
      expect(request.uri.path, '/socket');
      expect(request.uri.queryParameters['token'], 'a b');
      expect(request.headers.value('x-test'), 'custom');
      expect(request.headers.value('user-agent'), 'rhttp-ws-test');
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (protocols) =>
            protocols.contains('chat') ? 'chat' : null,
      );
      await socket.close(1000, 'welcome');
    });
    final connection = await OxWebSocketConnection.connect(
      '/socket?token=a%20b',
      settings: localSettings.copyWith(
        baseUrl: 'ws://127.0.0.1:${server.port}',
        httpVersionPref: HttpVersionPref.http2,
        userAgent: 'rhttp-ws-test',
      ),
      headers: const HttpHeaders.rawMap({'x-test': 'custom'}),
      protocols: ['chat'],
    );
    await connection.done;
    expect(connection.protocol, 'chat');
    expect(connection.closeCode, 1000);
    expect(await connection.stream.toList(), isEmpty);
  });

  test('reports upgrade status and never follows redirects', () async {
    var requests = 0;
    final server = await serve((request) async {
      requests++;
      request.response.statusCode = request.uri.path == '/redirect' ? 302 : 403;
      request.response.headers.set('location', '/other');
      await request.response.close();
    });
    for (final (path, status) in [('/', 403), ('/redirect', 302)]) {
      await expectLater(
        connect(server, path: path),
        throwsA(
          wsError(OxWebSocketErrorKind.handshake)
              .having((e) => e.statusCode, 'status', status),
        ),
      );
    }
    expect(requests, 2);
  });

  test('rejects malformed handshake', () async {
    final server = await serve((request) async {
      request.response.statusCode = 101;
      request.response.headers.set('connection', 'upgrade');
      request.response.headers.set('upgrade', 'websocket');
      request.response.headers.set('sec-websocket-accept', 'incorrect');
      await request.response.close();
    });
    await expectLater(
      connect(server),
      throwsA(wsError(OxWebSocketErrorKind.handshake)),
    );
  });

  test('requires the server to select a requested subprotocol', () async {
    final server = await serve((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {}, onError: (Object _) {});
    });
    await expectLater(
      connect(server, protocols: ['chat']),
      throwsA(wsError(OxWebSocketErrorKind.handshake)),
    );
  });

  test('routes the upgrade through a configured HTTP proxy', () async {
    final proxy = await serve((request) async {
      expect(request.uri.host, 'rhttp-websocket.invalid');
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add('proxied');
      await socket.close(1000);
    });
    final connection = await OxWebSocketConnection.connect(
      'ws://rhttp-websocket.invalid/socket',
      settings: ClientSettings(
        proxySettings: StaticProxy.http('http://127.0.0.1:${proxy.port}'),
      ),
    );
    final messages = await connection.stream.toList();
    expect((messages.single as OxWebSocketText).text, 'proxied');
    await connection.done;
  });

  test('enforces the incoming message size limit', () async {
    final server = await serve((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add('x' * 100);
    });
    final connection = await connect(server, maxMessageSize: 32);
    await expectLater(
      connection.stream.toList(),
      throwsA(wsError(OxWebSocketErrorKind.protocol)),
    );
    await connection.done;
    expect(connection.closeCode, 1006);
    expect(connection.error, isNotNull);
  });

  test('cancelling the stream releases the connection', () async {
    final server = await serve((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {}, onError: (Object _) {});
    });
    final connection = await connect(server);
    await connection.stream.listen((_) {}).cancel();
    await connection.done;
    expect(connection.isClosed, isTrue);
    connection.abort();
    await connection.close();
  });

  test(
    'validates close codes and UTF-8 reason length without closing',
    () async {
      final server = await serve((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen(socket.add);
      });
      final connection = await connect(server);
      for (final code in [
        999,
        1004,
        1005,
        1006,
        1014,
        1015,
        2000,
        5000,
        65536,
      ]) {
        expect(() => connection.close(code: code), throwsArgumentError);
      }
      expect(() => connection.close(reason: 'é' * 62), throwsArgumentError);
      expect(
        () => connection.close(code: null, reason: 'x'),
        throwsArgumentError,
      );
      await connection.close(reason: 'é' * 61);
      expect(connection.closeReason, 'é' * 61);
    },
  );

  test('validates URLs, headers, subprotocols and limits', () async {
    for (final url in [
      'http://localhost',
      'ws://user:pass@localhost',
      'ws://localhost/#fragment',
      'invalid',
    ]) {
      await expectLater(
        OxWebSocketConnection.connect(url),
        throwsA(wsError(OxWebSocketErrorKind.configuration)),
      );
    }
    for (final protocols in [
      ['bad\r\nvalue'],
      [''],
      ['chat', 'chat'],
    ]) {
      await expectLater(
        OxWebSocketConnection.connect('ws://localhost', protocols: protocols),
        throwsA(wsError(OxWebSocketErrorKind.configuration)),
      );
    }
    await expectLater(
      OxWebSocketConnection.connect(
        'ws://localhost',
        headers: const HttpHeaders.rawMap({'Sec-WebSocket-Key': 'bad'}),
      ),
      throwsA(wsError(OxWebSocketErrorKind.configuration)),
    );
    await expectLater(
      OxWebSocketConnection.connect('ws://localhost', maxMessageSize: 0),
      throwsArgumentError,
    );
    await expectLater(
      OxWebSocketConnection.connect(
        'ws://localhost',
        closeTimeout: Duration.zero,
      ),
      throwsArgumentError,
    );
    await expectLater(
      OxWebSocketConnection.connect(
        'ws://localhost',
        pingInterval: Duration.zero,
      ),
      throwsArgumentError,
    );
  });

  test('handshake respects request timeout', () async {
    final server = await serve((request) {});
    await expectLater(
      connect(
        server,
        settings: localSettings.copyWith(
          timeoutSettings: const TimeoutSettings(
            timeout: Duration(milliseconds: 100),
          ),
        ),
      ),
      throwsA(wsError(OxWebSocketErrorKind.timeout)),
    );
  });

  group('TLS trust sources', () {
    late SecurityContext context;
    late String ca;
    setUpAll(() {
      const fixtures = 'test/fixtures/websocket';
      ca = File('$fixtures/ca.pem').readAsStringSync();
      context = SecurityContext()
        ..useCertificateChain('$fixtures/server.pem')
        ..usePrivateKey('$fixtures/server.key');
    });

    for (final source in RootCertSource.values) {
      test(
        '$source verifies custom roots and rejects an untrusted server',
        () async {
          final server = await serve((request) async {
            final socket = await WebSocketTransformer.upgrade(request);
            socket.listen(socket.add);
          }, context: context);
          final url = 'wss://127.0.0.1:${server.port}';
          await expectLater(
            OxWebSocketConnection.connect(
              url,
              settings: localSettings.copyWith(
                tlsSettings: TlsSettings(rootCertSource: source),
              ),
            ),
            throwsA(wsError(OxWebSocketErrorKind.connection)),
          );
          final connection = await OxWebSocketConnection.connect(
            url,
            settings: localSettings.copyWith(
              tlsSettings: TlsSettings(
                rootCertSource: source,
                trustedRootCertificates: [ca],
              ),
            ),
          );
          final message = connection.stream.first;
          await connection.sendText('secure');
          expect((await message as OxWebSocketText).text, 'secure');
          await connection.done; // .first cancels the subscription and aborts.
        },
      );
    }

    test('custom DNS preserves hostname verification', () async {
      final server = await serve((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.close(1000);
      }, context: context);
      final settings = localSettings.copyWith(
        tlsSettings: TlsSettings(
          rootCertSource: RootCertSource.none,
          trustedRootCertificates: [ca],
        ),
        dnsSettings: const DnsSettings.static(
          overrides: {
            'wrong.test': ['127.0.0.1'],
            'localhost': ['127.0.0.1'],
          },
        ),
      );
      await expectLater(
        OxWebSocketConnection.connect(
          'wss://wrong.test:${server.port}',
          settings: settings,
        ),
        throwsA(wsError(OxWebSocketErrorKind.connection)),
      );
      final connection = await OxWebSocketConnection.connect(
        'wss://localhost:${server.port}',
        settings: settings,
      );
      await connection.done;
      expect(connection.closeCode, 1000);
    });
  });
}

/// Matches a WebSocket exception of [kind].
TypeMatcher<OxWebSocketException> wsError(OxWebSocketErrorKind kind) =>
    isA<OxWebSocketException>().having((e) => e.kind, 'kind', kind);
