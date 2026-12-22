import 'dart:async';
import 'dart:isolate';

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

void main() {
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
