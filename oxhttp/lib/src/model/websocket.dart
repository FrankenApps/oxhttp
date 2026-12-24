import 'dart:typed_data';

import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/request.dart';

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

/// How a WebSocket connection is opened and used, see [HttpExpectBody.webSocket].
class OxWebSocketOptions {
  /// The subprotocols the server can select from. If not empty, it must select one.
  final List<String> protocols;

  /// Limits incoming frames and assembled messages in bytes.
  final int maxMessageSize;

  /// Limits the close handshake.
  final Duration closeTimeout;

  /// Limits each write.
  final Duration sendTimeout;

  /// How often a ping is sent; no pings are sent if null. The connection fails with
  /// [OxWebSocketErrorKind.timeout] if the server neither answers a ping nor sends
  /// anything else until the next one is due.
  final Duration? pingInterval;

  /// Creates the options; throws an [ArgumentError] unless the limit, the timeouts and the
  /// interval are positive.
  OxWebSocketOptions({
    this.protocols = const [],
    this.maxMessageSize = 16 * 1024 * 1024,
    this.closeTimeout = const Duration(seconds: 5),
    this.sendTimeout = const Duration(seconds: 30),
    this.pingInterval,
  }) {
    _checkLimit(maxMessageSize, 'maxMessageSize');
    _checkLimit(closeTimeout.inMilliseconds, 'closeTimeout');
    _checkLimit(sendTimeout.inMilliseconds, 'sendTimeout');
    if (pingInterval case final pingInterval?) {
      _checkLimit(pingInterval.inMilliseconds, 'pingInterval');
    }
  }
}

/// Throws an [ArgumentError] unless [value] fits an unsigned 32-bit integer and is positive.
void _checkLimit(int value, String name) {
  if (value <= 0 || value > 0xffffffff) {
    throw ArgumentError.value(value, name, 'Must be between 1 and 4294967295');
  }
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
