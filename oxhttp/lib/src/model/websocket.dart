import 'dart:typed_data';

import 'package:oxhttp/src/model/exception.dart';

/// A WebSocket data message. Control frames are handled by the connection.
sealed class OxWebSocketMessage {
  /// Base constructor for the message variants.
  const OxWebSocketMessage();

  /// Creates a text message.
  const factory OxWebSocketMessage.text(String text) = OxWebSocketText;

  /// Creates a binary message from a copy of [bytes].
  factory OxWebSocketMessage.binary(Uint8List bytes) = OxWebSocketBinary;
}

/// A text message.
final class OxWebSocketText extends OxWebSocketMessage {
  /// The text of the message.
  final String text;

  /// Creates a text message.
  const OxWebSocketText(this.text);
}

/// A binary message.
final class OxWebSocketBinary extends OxWebSocketMessage {
  /// An immutable snapshot of the binary payload; arbitrary bytes are preserved.
  final Uint8List bytes;

  /// Creates a binary message from a copy of [bytes].
  OxWebSocketBinary(Uint8List bytes)
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();
}

/// The phase or cause of a WebSocket failure.
enum OxWebSocketErrorKind {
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
class OxWebSocketException extends OxException {
  /// The phase or cause of the failure.
  final OxWebSocketErrorKind kind;

  /// A description including the underlying cause.
  final String message;

  /// HTTP status for a failed upgrade, including malformed 101 responses.
  final int? statusCode;

  /// Creates a WebSocket failure.
  const OxWebSocketException({
    required this.kind,
    required this.message,
    this.statusCode,
  });

  @override
  String toString() => 'OxWebSocketException($kind, $statusCode): $message';
}
