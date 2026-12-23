import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

/// A connection to the test server that has sent its request.
class _Connection {
  /// The connection; the test sends the response through it.
  final Socket socket;

  /// Completes once the client has disconnected.
  final Future<void> closed;

  /// Creates the record of a connection.
  _Connection(this.socket, this.closed);

  /// Sends the head of a chunked response and its first chunk, `abc`.
  void startBody() => socket.write(
    'HTTP/1.1 200 OK\r\ntransfer-encoding: chunked\r\n\r\n3\r\nabc\r\n',
  );
}

void main() {
  late OxHttpClient client;
  late String url;

  /// The connections in the order of their requests.
  late StreamIterator<_Connection> connections;

  setUpAll(OxHttp.init);

  setUp(() async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final accepted = StreamController<_Connection>();
    server.listen((socket) {
      final closed = Completer<void>();
      var requested = false;
      // A reset by the client also fails the pending writes.
      socket.done.ignore();
      socket.listen(
        (_) {
          if (requested) return;
          requested = true;
          accepted.add(_Connection(socket, closed.future));
        },
        // A reset also ends the connection.
        onError: (_) {},
        onDone: () {
          socket.destroy();
          closed.complete();
        },
      );
    });
    connections = StreamIterator(accepted.stream);
    url = 'http://127.0.0.1:${server.port}/';
    client = await OxHttpClient.create(
      settings: const ClientSettings(proxySettings: ProxySettings.noProxy()),
    );
    addTearDown(() async {
      client.dispose(cancelRunningRequests: true);
      await server.close();
    });
  });

  /// Requests a stream and returns the response with its connection, after
  /// [respond] sent the head.
  Future<(HttpStreamResponse, _Connection)> getStream(
    void Function(_Connection connection) respond,
  ) async {
    final response = client.getStream(url);
    await connections.moveNext();
    final connection = connections.current;
    respond(connection);
    return (await response, connection);
  }

  test('Should disconnect if an idle subscription is cancelled', () async {
    final (response, connection) = await getStream((c) => c.startBody());
    final received = Completer<Uint8List>();
    final subscription = response.body.listen(received.complete);
    expect(await received.future, 'abc'.codeUnits);

    // The server never sends another chunk.
    await subscription.cancel().timeout(const Duration(seconds: 5));

    await connection.closed.timeout(const Duration(seconds: 5));
  });

  test('Should disconnect if the response is garbage collected', () async {
    final (_, connection) = await getStream((c) => c.startBody());
    var closed = false;
    unawaited(connection.closed.then((_) => closed = true));

    final stopwatch = Stopwatch()..start();
    while (!closed && stopwatch.elapsed < const Duration(seconds: 20)) {
      // Makes the garbage collector run.
      List.generate(64, (_) => List.filled(1 << 16, 0));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    expect(closed, isTrue);
  });

  test('Should stop reading while the subscription is paused', () async {
    const size = 64 * 1024 * 1024;
    const chunkSize = 256 * 1024;
    var sent = 0;

    /// Sends a body of [size] bytes as fast as the client reads it.
    Future<void> sendBody(Socket socket) async {
      socket.write('HTTP/1.1 200 OK\r\ncontent-length: $size\r\n\r\n');
      for (var i = 0; i < size ~/ chunkSize; i++) {
        socket.add(Uint8List(chunkSize)..fillRange(0, chunkSize, i));
        await socket.flush();
        sent += chunkSize;
      }
    }

    final (response, _) = await getStream((c) => sendBody(c.socket).ignore());
    var received = 0;
    var intact = true;
    final done = Completer<void>();
    final subscription = response.body.listen((chunk) {
      for (final byte in chunk) {
        intact &= byte == received++ ~/ chunkSize;
      }
    }, onDone: done.complete);
    subscription.pause();

    var previous = -1;
    while (sent != previous) {
      previous = sent;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    // The window of 4 MiB and the socket buffers of both sides.
    expect(sent, lessThan(size ~/ 2));

    subscription.resume();
    await done.future.timeout(const Duration(seconds: 20));
    expect(received, size);
    expect(intact, isTrue);
  });

  test('Should reuse the connection after the whole body was read', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final ports = <int>{};
    server.listen((request) {
      ports.add(request.connectionInfo!.remotePort);
      request.response
        ..write('abc')
        ..close();
    });

    for (var i = 0; i < 5; i++) {
      final response = await client.getStream(
        'http://127.0.0.1:${server.port}/',
      );
      expect(await response.body.single, 'abc'.codeUnits);
    }

    expect(ports, hasLength(1));
  });
}
