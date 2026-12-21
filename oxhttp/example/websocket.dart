import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart';

/// Run with a WebSocket echo server URL as the first argument.
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    print('Usage: dart run example/websocket.dart ws://localhost:8080');
    return;
  }
  await OxHttp.init();
  final connection = await OxWebSocketConnection.connect(
    args.first,
    settings: const ClientSettings(
      tlsSettings: TlsSettings(
        rootCertSource: RootCertSource.webpki,
        // Use RootCertSource.platform for the operating system trust store.
      ),
    ),
  );
  final replies = connection.stream.take(2).toList();
  try {
    await connection.sendText('Hello from oxhttp');
    await connection.sendBytes(Uint8List.fromList([0, 128, 255]));
    for (final message in await replies.timeout(const Duration(seconds: 10))) {
      switch (message) {
        case OxWebSocketText(:final text):
          print(text);
        case OxWebSocketBinary(:final bytes):
          print(bytes);
      }
    }
  } finally {
    connection.abort();
    await connection.done;
  }
}
