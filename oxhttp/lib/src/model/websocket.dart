import 'dart:typed_data';

/// A WebSocket data message. Control frames are handled by the connection.
sealed class WebsocketMessage {
  /// Base constructor for the message variants.
  const WebsocketMessage();

  /// Creates a text message.
  const factory WebsocketMessage.text(String text) = WebsocketText;

  /// Creates a binary message from a copy of [bytes].
  factory WebsocketMessage.binary(Uint8List bytes) = WebsocketBinary;
}

/// A text message.
final class WebsocketText extends WebsocketMessage {
  /// The text of the message.
  final String text;

  /// Creates a text message.
  const WebsocketText(this.text);
}

/// A binary message.
final class WebsocketBinary extends WebsocketMessage {
  /// An immutable snapshot of the binary payload; arbitrary bytes are preserved.
  final Uint8List bytes;

  /// Creates a binary message from a copy of [bytes].
  WebsocketBinary(Uint8List bytes)
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();
}

/// The phase or cause of a WebSocket failure.
enum WebsocketErrorKind {
  /// Invalid arguments or settings.
  configuration,

  /// The server rejected or botched the opening handshake.
  handshake,

  /// The connection failed or ended without a close frame.
  connection,

  /// The peer violated the WebSocket protocol.
  protocol,

  /// An operation did not finish in time.
  timeout,

  /// The connection is closed or closing.
  closed,
}

/// A WebSocket failure, independent of HTTP request exceptions.
class OxhttpWebsocketException implements Exception {
  /// The phase or cause of the failure.
  final WebsocketErrorKind kind;

  /// A description including the underlying cause.
  final String message;

  /// HTTP status for a failed upgrade, including malformed 101 responses.
  final int? statusCode;

  /// Creates a WebSocket failure.
  const OxhttpWebsocketException({
    required this.kind,
    required this.message,
    this.statusCode,
  });

  @override
  String toString() => 'OxhttpWebsocketException($kind, $statusCode): $message';
}
