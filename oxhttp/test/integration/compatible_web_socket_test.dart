import 'dart:async';
import 'dart:io' hide HttpHeaders, WebSocket, WebSocketException;
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart' hide HttpRequest;
import 'package:test/test.dart';
import 'package:web_socket/web_socket.dart';
import 'package:web_socket_channel/status.dart' as status;
import 'package:web_socket_channel/web_socket_channel.dart';

/// Settings that bypass any system proxy for the local test servers.
const localSettings = ClientSettings(proxySettings: ProxySettings.noProxy());

void main() {
  setUpAll(OxHttp.init);

  /// Starts a local server and returns its WebSocket URL, closed after the test.
  Future<Uri> serve(void Function(HttpRequest) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(handler, onError: (Object _) {});
    addTearDown(() => server.close(force: true));
    return Uri.parse('ws://127.0.0.1:${server.port}');
  }

  /// Starts a server that passes each upgraded socket to [handler].
  Future<Uri> serveSockets(void Function(io.WebSocket) handler) => serve(
    (request) async => handler(await WebSocketTransformer.upgrade(request)),
  );

  /// Starts a server that echoes every message.
  Future<Uri> serveEcho() =>
      serveSockets((socket) => socket.listen(socket.add));

  /// Starts a server that completes the handshake and then ends the connection
  /// without a close frame.
  Future<Uri> serveAbruptEnd() => serve((request) async {
    final key = request.headers.value('sec-websocket-key')!;
    request.response
      ..statusCode = HttpStatus.switchingProtocols
      ..headers.set('connection', 'upgrade')
      ..headers.set('upgrade', 'websocket')
      ..headers.set('sec-websocket-accept', WebSocketChannel.signKey(key));
    (await request.response.detachSocket()).destroy();
  });

  group('Unread messages', () {
    /// The number of messages the server sends, each of 1 MiB.
    const count = 200;

    /// The number of messages the server has sent.
    late int sent;

    /// Starts a server that sends [count] messages and closes with the code 4000.
    Future<Uri> serveMany() {
      sent = 0;
      return serveSockets((socket) async {
        socket.listen((_) {}, onError: (Object _) {});
        await socket.addStream(
          Stream.fromIterable(Iterable.generate(count)).map((_) {
            sent++;
            return Uint8List(1024 * 1024);
          }),
        );
        await socket.close(4000, 'bye');
      });
    }

    /// Waits until the server cannot send more and checks how much it sent.
    Future<void> expectStopped() async {
      var previous = -1;
      while (sent == 0 || sent != previous) {
        previous = sent;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      // The limit of 64 MiB and the socket buffers of both sides.
      expect(sent, inInclusiveRange(60, count ~/ 2));
    }

    test('Should stop reading while a WebSocket is paused', () async {
      final socket = await OxCompatibleWebSocket.connect(
        await serveMany(),
        settings: localSettings,
      );
      final events = <WebSocketEvent>[];
      final done = Completer<void>();
      final subscription = socket.events.listen(
        events.add,
        onDone: done.complete,
      )..pause();
      await expectStopped();

      subscription.resume();
      await done.future.timeout(const Duration(seconds: 20));
      expect(events, hasLength(count + 1));
      expect(events.last, CloseReceived(4000, 'bye'));
    });

    test('Should stop reading while a channel is paused', () async {
      final channel = OxCompatibleWebSocketChannel.connect(
        await serveMany(),
        settings: localSettings,
      );
      final messages = <dynamic>[];
      final done = Completer<void>();
      final subscription = channel.stream.listen(
        messages.add,
        onDone: done.complete,
      )..pause();
      await expectStopped();

      subscription.resume();
      await done.future.timeout(const Duration(seconds: 20));
      expect(messages, hasLength(count));
      expect(channel.closeCode, 4000);
    });

    test('Should read on after the listener of a channel has gone', () async {
      final channel = OxCompatibleWebSocketChannel.connect(
        await serveMany(),
        settings: localSettings,
      );
      final subscription = channel.stream.listen(null)..pause();
      await expectStopped();

      await subscription.cancel();
      final stopwatch = Stopwatch()..start();
      while (channel.closeCode == null && stopwatch.elapsed.inSeconds < 20) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(sent, count);
      expect(channel.closeCode, 4000);
      expect(channel.closeReason, 'bye');
    });
  });

  group('OxCompatibleWebSocketChannel', () {
    test('Should exchange text and binary messages in order', () async {
      final WebSocketChannel channel = OxCompatibleWebSocketChannel.connect(
        await serveEcho(),
        settings: localSettings,
      );
      // Messages added before the connection is established are not lost.
      channel.sink.add('early 🌍');
      await channel.ready;
      channel.sink.add(Uint8List.fromList([0, 255, 128]));
      channel.sink.add(<int>[1, 2]);
      channel.sink.add('');

      final messages = await channel.stream.take(4).toList();
      expect(messages, [
        'early 🌍',
        [0, 255, 128],
        [1, 2],
        '',
      ]);
      expect(messages[1], isA<Uint8List>());
      expect(channel.protocol, '');
      await channel.sink.close();
    });

    test('Should send pending messages before the close frame', () async {
      final received = <Object?>[];
      final peer = Completer<io.WebSocket>();
      final channel = OxCompatibleWebSocketChannel.connect(
        await serveSockets(
          (socket) =>
              socket.listen(received.add, onDone: () => peer.complete(socket)),
        ),
        settings: localSettings,
      );
      await channel.ready;
      for (var i = 0; i < 40; i++) {
        channel.sink.add('$i');
      }
      // The code of the example of web_socket_channel.
      await channel.sink.close(status.goingAway, 'bye ✓');

      final socket = await peer.future;
      expect(received, [for (var i = 0; i < 40; i++) '$i']);
      expect(socket.closeCode, status.goingAway);
      expect(socket.closeReason, 'bye ✓');
      expect(await channel.stream.toList(), isEmpty);
    });

    test('Should report a close by the server', () async {
      final channel = OxCompatibleWebSocketChannel.connect(
        await serveSockets((socket) {
          socket.add('last');
          socket.close(4321, 'server says bye');
        }),
        settings: localSettings,
      );
      expect(await channel.stream.toList(), ['last']);
      expect(channel.closeCode, 4321);
      expect(channel.closeReason, 'server says bye');
      // Neither is an error on a closed channel.
      channel.sink.add('late');
      await channel.sink.close();
    });

    test('Should report a close by the server without a code', () async {
      final channel = OxCompatibleWebSocketChannel.connect(
        await serveSockets((socket) => socket.close()),
        settings: localSettings,
      );
      expect(await channel.stream.toList(), isEmpty);
      expect(channel.closeCode, status.noStatusReceived);
      expect(channel.closeReason, '');
    });

    test('Should pass the settings, headers and subprotocols', () async {
      final baseUrl = await serve((request) async {
        final socket = await WebSocketTransformer.upgrade(
          request,
          protocolSelector: (protocols) => protocols.last,
        );
        socket.add('${request.uri} ${request.headers.value('x-test')}');
      });
      final channel = OxCompatibleWebSocketChannel.connect(
        Uri.parse('/socket?token=a%20b'),
        protocols: {'v1', 'v2'},
        headers: const HttpHeaders.rawMap({'x-test': 'custom'}),
        settings: localSettings.copyWith(baseUrl: '$baseUrl'),
      );
      await channel.ready;
      expect(channel.protocol, 'v2');
      expect(await channel.stream.first, '/socket?token=a%20b custom');
      await channel.sink.close();
    });

    test(
      'Should report a failed handshake on ready and on the stream',
      () async {
        final channel = OxCompatibleWebSocketChannel.connect(
          await serve((request) {
            request.response.statusCode = 403;
            request.response.close();
          }),
          settings: localSettings,
        );
        final matcher = isA<WebSocketChannelException>().having(
          (e) => e.inner,
          'inner',
          isA<OxWrappedWebSocketException>().having(
            (e) => e.oxWebSocketException.statusCode,
            'statusCode',
            403,
          ),
        );
        await Future.wait([
          expectLater(channel.ready, throwsA(matcher)),
          expectLater(
            channel.stream,
            emitsInOrder([emitsError(matcher), emitsDone]),
          ),
        ]);
      },
    );

    test('Should report a handshake timeout as TimeoutException', () async {
      final channel = OxCompatibleWebSocketChannel.connect(
        await serve((_) {}),
        settings: localSettings.copyWith(
          timeoutSettings: const TimeoutSettings(
            timeout: Duration(milliseconds: 100),
          ),
        ),
      );
      final matcher = allOf(
        isA<TimeoutException>(),
        isA<WebSocketException>(),
        isA<WebSocketChannelException>().having(
          (e) => e.inner,
          'inner',
          isA<OxWrappedWebSocketException>().having(
            (e) => e.oxWebSocketException.kind,
            'kind',
            OxWebSocketErrorKind.timeout,
          ),
        ),
      );
      await Future.wait([
        expectLater(channel.ready, throwsA(matcher)),
        expectLater(
          channel.stream,
          emitsInOrder([emitsError(matcher), emitsDone]),
        ),
      ]);
    });

    test('Should wrap an existing connection', () async {
      final channel = OxCompatibleWebSocketChannel.of(
        await OxWebSocketConnection.connect(
          '${await serveEcho()}',
          settings: localSettings,
        ),
      );
      channel.sink.add('hello');
      expect(await channel.stream.first, 'hello');
      await channel.sink.close();
    });

    test('Should wrap a connection that a client is establishing', () async {
      final client = await OxHttpClient.create(settings: localSettings);
      addTearDown(client.dispose);
      final channel = OxCompatibleWebSocketChannel.of(
        client.connectWebSocket('${await serveEcho()}'),
      );
      channel.sink.add('sent before the connection is open');
      await channel.ready;
      expect(await channel.stream.first, 'sent before the connection is open');
      await channel.sink.close();
    });

    test('Should report why a client cannot connect', () async {
      final rejecting = await serve((request) {
        request.response.statusCode = 403;
        request.response.close();
      });
      final hanging = await serve((_) {});
      final client = await OxHttpClient.create(
        settings: localSettings.copyWith(
          timeoutSettings: const TimeoutSettings(
            timeout: Duration(milliseconds: 200),
          ),
        ),
      );

      /// Asserts that connecting to [url] fails with [matcher].
      Future<void> expectFailure(Uri url, Matcher matcher) async {
        final channel = OxCompatibleWebSocketChannel.of(
          client.connectWebSocket('$url'),
        );
        await Future.wait([
          expectLater(channel.ready, throwsA(matcher)),
          expectLater(
            channel.stream,
            emitsInOrder([emitsError(matcher), emitsDone]),
          ),
        ]);
      }

      await expectFailure(
        rejecting,
        isA<WebSocketChannelException>().having(
          (e) => e.inner,
          'inner',
          isA<OxWrappedWebSocketException>().having(
            (e) => e.oxWebSocketException.statusCode,
            'statusCode',
            403,
          ),
        ),
      );
      await expectFailure(
        hanging,
        allOf(isA<TimeoutException>(), isA<WebSocketChannelException>()),
      );
      client.dispose();
      await expectFailure(
        rejecting,
        isA<WebSocketChannelException>().having(
          (e) => e.inner,
          'inner',
          isA<OxHttpClientDisposedException>(),
        ),
      );
    });
  });

  group('OxCompatibleWebSocket', () {
    /// Connects to [url], aborted after the test.
    Future<OxCompatibleWebSocket> connect(
      Uri url, {
      Duration closeTimeout = const Duration(seconds: 5),
      Duration? pingInterval,
    }) async {
      final socket = await OxCompatibleWebSocket.connect(
        url,
        settings: localSettings,
        closeTimeout: closeTimeout,
        pingInterval: pingInterval,
      );
      addTearDown(() async {
        socket.connection.abort();
        await socket.connection.done;
      });
      return socket;
    }

    test('Should report a close by the server as the last event', () async {
      final WebSocket socket = await connect(
        await serveSockets((socket) {
          socket.add('text');
          socket.add([1, 2]);
          socket.close(4000, 'done');
        }),
      );
      expect(await socket.events.toList(), [
        TextDataReceived('text'),
        BinaryDataReceived(Uint8List.fromList([1, 2])),
        CloseReceived(4000, 'done'),
      ]);
      expect(
        () => socket.sendText('late'),
        throwsA(isA<WebSocketConnectionClosed>()),
      );
      expect(
        () => socket.sendBytes(Uint8List(1)),
        throwsA(isA<WebSocketConnectionClosed>()),
      );
      await expectLater(
        socket.close(),
        throwsA(isA<WebSocketConnectionClosed>()),
      );
    });

    test('Should report a lost connection as close code 1006', () async {
      final socket = await connect(await serveAbruptEnd());
      final event = await socket.events.single as CloseReceived;
      expect(event.code, 1006);
      expect(event.reason, socket.connection.error!.message);
      expect(event.reason, isNotEmpty);
    });

    test('Should end the events without CloseReceived on close', () async {
      final peer = Completer<io.WebSocket>();
      final socket = await connect(
        await serveSockets(
          (socket) => socket.listen(null, onDone: () => peer.complete(socket)),
        ),
      );
      final events = socket.events.toList();
      await socket.close();
      expect(await events, isEmpty);
      expect(socket.connection.isClosed, isTrue);
      expect((await peer.future).closeCode, status.noStatusReceived);
      await expectLater(
        socket.close(),
        throwsA(isA<WebSocketConnectionClosed>()),
      );
    });

    test('Should send a reason without a code with the code 1000', () async {
      final peer = Completer<io.WebSocket>();
      final socket = await connect(
        await serveSockets(
          (socket) => socket.listen(null, onDone: () => peer.complete(socket)),
        ),
      );
      await socket.close(null, 'bye');
      expect((await peer.future).closeCode, 1000);
      expect((await peer.future).closeReason, 'bye');
    });

    test('Should stay open if the close arguments are invalid', () async {
      final socket = await connect(await serveEcho());
      await expectLater(socket.close(1005), throwsArgumentError);
      await expectLater(socket.close(1000, 'é' * 62), throwsArgumentError);
      socket.sendText('still open');
      expect(await socket.events.first, TextDataReceived('still open'));
    });

    test('Should complete close if the peer does not answer', () async {
      final socket = await connect(
        // Does not listen and therefore never reads the close frame.
        await serveSockets((_) {}),
        closeTimeout: const Duration(milliseconds: 100),
      );
      await socket.close();
      expect(socket.connection.isClosed, isTrue);
      expect(socket.connection.error?.kind, OxWebSocketErrorKind.timeout);
    });

    test('Should close if the peer does not answer a ping', () async {
      final socket = await connect(
        // Does not listen and therefore never answers.
        await serveSockets((_) {}),
        pingInterval: const Duration(milliseconds: 100),
      );
      expect(await socket.events.toList(), [
        isA<CloseReceived>()
            .having((e) => e.code, 'code', 1006)
            .having((e) => e.reason, 'reason', contains('did not answer')),
      ]);
    });

    test('Should throw a WebSocketException if connecting fails', () async {
      await expectLater(
        OxCompatibleWebSocket.connect(Uri.parse('http://localhost')),
        throwsA(
          isA<WebSocketException>().having(
            (e) => (e as OxWrappedWebSocketException).oxWebSocketException.kind,
            'kind',
            OxWebSocketErrorKind.configuration,
          ),
        ),
      );
    });
  });
}
