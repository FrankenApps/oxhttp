import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

/// Blocks the isolate for [duration], more precisely than a timer.
void _spin(Duration duration) {
  final stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < duration) {}
}

/// Initializes oxhttp, sends a port, and exits [delay] after a message on it.
Future<void> _leave((SendPort, Duration) args) async {
  final (ready, delay) = args;
  await OxHttp.init();
  final start = RawReceivePort();
  start.handler = (_) {
    _spin(delay);
    Isolate.exit();
  };
  ready.send(start.sendPort);
}

/// Sends a port, and initializes oxhttp on a message on it; then sends null.
void _join(SendPort ready) {
  final start = RawReceivePort();
  start.handler = (_) async {
    start.close();
    await OxHttp.init();
    ready.send(null);
  };
  ready.send(start.sendPort);
}

/// Sends requests that never complete to the server at port [port].
Future<void> _sendUnansweredRequests(int port) async {
  await OxHttp.init();
  final url = 'http://127.0.0.1:$port';
  final client = await OxHttpClient.create();
  client.get('$url/client').ignore();
  OxHttp.get('$url/one-off').ignore();
  client.getStream('$url/stream').then((r) => r.body.listen((_) {})).ignore();
  // Dart passes on the body in batches of 1 MiB.
  final body = StreamController<Uint8List>()..add(Uint8List(2 * 1024 * 1024));
  client.post('$url/upload', body: HttpBody.stream(body.stream)).ignore();
  OxWebSocketConnection.connect('ws://127.0.0.1:$port/websocket').ignore();
}

/// Reads one request from [socket] and returns everything received until the client
/// disconnects. Answers `/stream` with an unfinished body and nothing else.
Future<String> _receiveUntilClosed(
  Socket socket,
  void Function() onRequest,
) async {
  final received = StringBuffer();
  var reported = false;
  try {
    await for (final data in socket) {
      received.write(latin1.decode(data));
      if (reported) continue;
      final text = received.toString();
      // The upload counts once a part of its body has arrived.
      if (text.startsWith('POST')
          ? text.length > 1024 * 1024
          : text.contains('\r\n\r\n')) {
        reported = true;
        if (text.startsWith('GET /stream')) {
          socket.write(
            'HTTP/1.1 200 OK\r\ntransfer-encoding: chunked\r\n\r\n3\r\nabc\r\n',
          );
        }
        onRequest();
      }
    }
  } on SocketException {
    // A reset also ends the connection.
  }
  socket.destroy();
  return received.toString();
}

void main() {
  test('Should allow repeated initialization', () async {
    await Future.wait([OxHttp.init(), OxHttp.init()]);
    await OxHttp.init();
  });

  // A Flutter hot restart kills the isolate in the same way.
  test('Should cancel the requests of a killed isolate', () async {
    // Keeps the library in use, like the isolate started by a hot restart.
    await OxHttp.init();
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    const requestCount = 5;
    final connections = <Future<String>>[];
    final allReceived = Completer<void>();
    var received = 0;
    server.listen((socket) {
      connections.add(
        _receiveUntilClosed(socket, () {
          if (++received == requestCount) allReceived.complete();
        }),
      );
    });

    final isolate = await Isolate.spawn(_sendUnansweredRequests, server.port);
    await allReceived.future.timeout(const Duration(seconds: 20));
    isolate.kill(priority: Isolate.immediate);

    final requests = await Future.wait(connections)
        .timeout(const Duration(seconds: 10));
    expect(requests, hasLength(requestCount));
    final upload = requests.singleWhere((r) => r.startsWith('POST'));
    expect(
      upload,
      isNot(endsWith('0\r\n\r\n')),
      reason: 'A truncated body must not look complete',
    );
  });

  // `init` never completed if the last isolate using the library exited at the
  // wrong moment. Suites running at the same time in this process can hide it.
  test('Should initialize while the last other isolate exits', () async {
    for (var i = 0; i < 1000; i++) {
      final leaver = ReceivePort();
      final joiner = ReceivePort();
      final leaverExit = ReceivePort();
      await Isolate.spawn(_leave, (
        leaver.sendPort,
        Duration(microseconds: i % 200 * 5),
      ), onExit: leaverExit.sendPort);
      await Isolate.spawn(_join, joiner.sendPort);
      final joinerEvents = StreamIterator(joiner);

      final leave = await leaver.first as SendPort;
      await joinerEvents.moveNext();
      final join = joinerEvents.current as SendPort;
      leave.send(null);
      join.send(null);

      expect(await joinerEvents.moveNext(), isTrue);
      await joinerEvents.cancel();
      await leaverExit.first;
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
