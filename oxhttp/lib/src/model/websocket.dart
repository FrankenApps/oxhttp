import 'dart:typed_data';

/// A WebSocket data message. Control frames are handled by the connection.
sealed class WebsocketMessage {
  const WebsocketMessage();

  const factory WebsocketMessage.text(String text) = WebsocketText;
  factory WebsocketMessage.binary(Uint8List bytes) = WebsocketBinary;
}

final class WebsocketText extends WebsocketMessage {
  final String text;

  const WebsocketText(this.text);
}

final class WebsocketBinary extends WebsocketMessage {
  /// An immutable snapshot of the binary payload; arbitrary bytes are preserved.
  final Uint8List bytes;

  WebsocketBinary(Uint8List bytes)
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();
}

/// The phase or cause of a WebSocket failure.
enum WebsocketErrorKind {
  configuration,
  handshake,
  connection,
  protocol,
  timeout,
  closed,
}

/// A WebSocket failure, independent of HTTP request exceptions.
class OxhttpWebsocketException implements Exception {
  final WebsocketErrorKind kind;
  final String message;

  /// HTTP status for a failed upgrade, including malformed 101 responses.
  final int? statusCode;

  const OxhttpWebsocketException({
    required this.kind,
    required this.message,
    this.statusCode,
  });

  @override
  String toString() => 'OxhttpWebsocketException($kind, $statusCode): $message';
}
