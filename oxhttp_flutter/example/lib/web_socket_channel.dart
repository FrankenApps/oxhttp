// ignore_for_file: avoid_print

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Initializes oxhttp and starts the demo of the `package:web_socket_channel`
/// compatible channel.
Future<void> main() async {
  await OxHttp.init();
  runApp(const MyApp());
}

/// The demo screen of the `package:web_socket_channel` compatible channel.
class MyApp extends StatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends State<MyApp> {
  /// A public server that echoes every message.
  static final _url = Uri.parse('wss://ws.postman-echo.com/raw');

  /// The text to send.
  final _controller = TextEditingController(text: 'Hello from oxhttp!');

  /// The open connection. Only [_connect] knows that oxhttp is behind it.
  WebSocketChannel? _channel;

  /// The sent and received messages and the connection changes, oldest first.
  final _log = <String>[];

  /// Opens the connection and logs what it receives until it ends.
  Future<void> _connect() async {
    // Instead of WebSocketChannel.connect(_url)
    final channel = OxCompatibleWebSocketChannel.connect(
      _url,
      settings: const ClientSettings(
        timeoutSettings: TimeoutSettings(timeout: Duration(seconds: 10)),
      ),
    );
    setState(() => _channel = channel);
    try {
      await channel.ready;
      _add('Connected');
      await for (final message in channel.stream) {
        _add('Received: $message');
      }
      _add('Disconnected (${channel.closeCode ?? 'closed by the app'})');
    } on WebSocketChannelException catch (e) {
      print(e);
      _add('Failed: ${e.message}');
    }
    if (mounted) setState(() => _channel = null);
  }

  /// Sends the entered text.
  void _send() {
    _channel?.sink.add(_controller.text);
    _add('Sent: ${_controller.text}');
  }

  /// Appends [entry] to the log unless the screen is gone.
  void _add(String entry) {
    if (mounted) setState(() => _log.add(entry));
  }

  @override
  void dispose() {
    _channel?.sink.close();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final channel = _channel;
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: const Text('WebSocketChannel'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _controller,
              decoration: const InputDecoration(labelText: 'Message'),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: channel == null ? _connect : null,
                  child: const Text('Connect'),
                ),
                ElevatedButton(
                  onPressed: channel == null ? null : _send,
                  child: const Text('Send'),
                ),
                ElevatedButton(
                  onPressed: channel == null
                      ? null
                      : () => channel.sink.close(1000, 'Finished'),
                  child: const Text('Disconnect'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (final entry in _log) Text(entry),
          ],
        ),
      ),
    );
  }
}
