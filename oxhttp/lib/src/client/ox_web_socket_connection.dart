import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/isolate.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/model/websocket.dart';
import 'package:oxhttp/src/rust/api/web_socket.dart' as rust;
import 'package:oxhttp/src/util/native_buffer.dart';

/// The number of consumed messages that are reported to Rust at once: reporting
/// each message is slower.
const _consumedMessagesBatch = 64;

/// The total length of consumed messages that is reported to Rust at once. Even
/// with 3 bytes per code unit, this must stay below `MAX_UNREAD` in `web_socket.rs`.
const _consumedLengthBatch = 1024 * 1024;

/// One WebSocket connection. Initialize OxHttp before calling [connect].
///
/// Uses HTTP/1.1 with the HTTP client's TLS, proxy and DNS configuration.
/// Redirects are rejected. HTTP interceptors, retries and connection pools are
/// not shared. Ping frames are answered automatically, and sent if [connect] is
/// called with a `pingInterval`.
class OxWebSocketConnection {
  /// The Rust connection.
  final rust.OxWebSocketHandle _handle;

  /// Delivers the received messages, see [stream].
  final _controller = StreamController<OxWebSocketMessage>();

  /// Completes when the transport is released, see [done].
  final _done = Completer<void>();

  /// The tail of the queue that serializes sends and the close.
  Future<void> _sendQueue = Future.value();

  /// The result of the first [close] call.
  Future<void>? _closeFuture;

  /// Whether a close was started or the connection failed; sends are rejected.
  bool _closing = false;

  /// Whether the transport is released.
  bool _closed = false;

  /// The negotiated subprotocol, or null if none was requested.
  final String? protocol;

  /// The peer's close code, or 1006 for an abnormal termination.
  ///
  /// A peer close frame without a status code is reported as 1005.
  int? get closeCode => _closeCode;

  /// Backing field of [closeCode].
  int? _closeCode;

  /// The peer's close reason, or null before the connection is closed.
  String? get closeReason => _closeReason;

  /// Backing field of [closeReason].
  String? _closeReason;

  /// The terminal failure, also delivered as an error on [stream].
  OxWebSocketException? get error => _error;

  /// Backing field of [error].
  OxWebSocketException? _error;

  /// Whether the transport is released.
  bool get isClosed => _closed;

  /// A single-subscription stream of text and binary messages, in wire order.
  /// Canceling the subscription aborts the connection.
  ///
  /// Up to 64 MiB of messages arriving before listening or while paused are
  /// buffered. Then nothing more is read, which slows down the server, until
  /// messages are consumed or [close] is called. Meanwhile, pings are neither
  /// sent nor answered and it is not noticed if the server closes the connection.
  late final Stream<OxWebSocketMessage> stream = _controller.stream.map((
    message,
  ) {
    messageConsumed(switch (message) {
      OxWebSocketText(:final text) => text.length,
      OxWebSocketBinary(:final bytes) => bytes.length,
    });
    return message;
  });

  /// Like [stream], but [messageConsumed] must be called for each message.
  @internal
  Stream<OxWebSocketMessage> get unacknowledgedStream => _controller.stream;

  /// The number of consumed messages that are not reported to Rust yet.
  int _consumedMessages = 0;

  /// The total length of the messages in [_consumedMessages].
  int _consumedLength = 0;

  /// Allows Rust to read more messages in place of a consumed one, whose bytes
  /// or UTF-16 code units number [length].
  @internal
  void messageConsumed(int length) {
    // Buffered messages are also delivered after the handle is disposed.
    if (_closed) return;
    _consumedMessages++;
    _consumedLength += length;
    if (_consumedMessages < _consumedMessagesBatch &&
        _consumedLength < _consumedLengthBatch) {
      return;
    }
    _reportConsumed();
  }

  /// Like [messageConsumed] for [messages] messages that nobody will receive.
  @internal
  void messagesDiscarded(int messages) {
    if (_closed || messages == 0) return;
    _consumedMessages += messages;
    _reportConsumed();
  }

  /// Reports [_consumedMessages] to Rust.
  void _reportConsumed() {
    rust.webSocketConsumed(handle: _handle, messages: _consumedMessages);
    _consumedMessages = 0;
    _consumedLength = 0;
  }

  /// Completes when the transport is released, even without a stream listener
  /// unless the buffer of [stream] is full.
  /// Failures are reported through [stream] and [error], not this future.
  Future<void> get done => _done.future;

  /// Wraps [_handle] and starts listening, so no message is lost.
  OxWebSocketConnection._(this._handle)
    : protocol = rust.webSocketProtocol(handle: _handle) {
    _controller.onCancel = () {
      abort();
      return done;
    };
    rust
        .webSocketListen(handle: _handle)
        .listen(
          (event) {
            switch (event) {
              case rust.OxWebSocketEvent_Message(:final field0):
                _controller.add(switch (field0) {
                  rust.OxWebSocketMessage_Text(:final field0) =>
                    OxWebSocketMessage.text(field0),
                  rust.OxWebSocketMessage_Binary(:final field0) =>
                    OxWebSocketMessage.binary(field0),
                });
              case rust.OxWebSocketEvent_Closed(:final code, :final reason):
                _closing = true;
                _closeCode = code;
                _closeReason = reason;
              case rust.OxWebSocketEvent_Error(:final field0):
                _recordError(_convertError(field0));
            }
          },
          onError: (Object e, StackTrace stack) =>
              _recordError(_convertError(e), stack),
          onDone: () {
            _closed = true;
            _closing = true;
            _closeCode ??= 1006;
            _handle.dispose();
            _done.complete();
            unawaited(_controller.close());
          },
        );
  }

  /// Connects to a ws:// or wss:// URL. [ClientSettings.baseUrl] is prepended
  /// using the same convention as HTTP requests.
  ///
  /// [TlsSettings.rootCertSource] supports both bundled Mozilla roots (default)
  /// and the platform trust store, as well as custom roots and mutual TLS.
  /// [ClientSettings.timeoutSettings] controls the opening handshake.
  /// [closeTimeout] bounds the close handshake; [sendTimeout] bounds each write.
  /// [maxMessageSize] limits incoming frames and assembled messages in bytes.
  /// If [protocols] is nonempty, the server must select one of them.
  ///
  /// If [pingInterval] is set, a ping is sent that often. If the server neither
  /// answers it nor sends anything else until the next one is due, the connection
  /// fails with [OxWebSocketErrorKind.timeout]. Without it, a connection that
  /// breaks silently is only noticed when sending fails, if at all.
  static Future<OxWebSocketConnection> connect(
    String url, {
    ClientSettings settings = const ClientSettings(),
    HttpHeaders? headers,
    List<String> protocols = const [],
    int maxMessageSize = 16 * 1024 * 1024,
    Duration closeTimeout = const Duration(seconds: 5),
    Duration sendTimeout = const Duration(seconds: 30),
    Duration? pingInterval,
  }) async {
    _checkLimit(maxMessageSize, 'maxMessageSize');
    _checkLimit(closeTimeout.inMilliseconds, 'closeTimeout');
    _checkLimit(sendTimeout.inMilliseconds, 'sendTimeout');
    if (pingInterval != null) {
      _checkLimit(pingInterval.inMilliseconds, 'pingInterval');
    }
    final headerList = switch (headers) {
      null => <(String, String)>[],
      HttpHeaderMap(:final map) => [
        for (final entry in map.entries) (entry.key.httpName, entry.value),
      ],
      HttpHeaderRawMap(:final map) => [
        for (final entry in map.entries) (entry.key, entry.value),
      ],
      HttpHeaderList(:final list) => list,
    };
    try {
      final handle = await rust.webSocketConnect(
        settings: settings.toRustType(),
        url: '${settings.baseUrl ?? ''}$url',
        headers: headerList,
        protocols: protocols,
        maxMessageSize: maxMessageSize,
        closeTimeoutMs: closeTimeout.inMilliseconds,
        sendTimeoutMs: sendTimeout.inMilliseconds,
        pingIntervalMs: pingInterval?.inMilliseconds,
        isolate: isolateHandle,
      );
      return OxWebSocketConnection._(handle);
    } catch (e) {
      throw _convertError(e);
    }
  }

  /// Completes when the message is flushed to the transport. Calls are ordered.
  /// Await sends to apply backpressure; completion is not a peer acknowledgement.
  Future<void> send(OxWebSocketMessage message) {
    if (_closing) return Future.error(_closedError());
    return _enqueue(() async {
      if (_closed) throw _closedError();
      try {
        await switch (message) {
          OxWebSocketText(:final text) when text.length > largeSize =>
            rust.webSocketSendBuffer(
              handle: _handle,
              buffer: textToNativeBuffer(text),
              isText: true,
            ),
          OxWebSocketBinary(:final bytes) when bytes.length > largeSize =>
            rust.webSocketSendBuffer(
              handle: _handle,
              buffer: toNativeBuffer(bytes),
              isText: false,
            ),
          OxWebSocketText(:final text) => rust.webSocketSend(
            handle: _handle,
            message: rust.OxWebSocketMessage.text(text),
          ),
          OxWebSocketBinary(:final bytes) => rust.webSocketSend(
            handle: _handle,
            message: rust.OxWebSocketMessage.binary(bytes),
          ),
        };
      } catch (e) {
        throw _convertError(e);
      }
    });
  }

  /// Sends a text message, see [send].
  Future<void> sendText(String text) => send(OxWebSocketMessage.text(text));

  /// Sends a binary message, see [send].
  Future<void> sendBytes(Uint8List bytes) =>
      send(OxWebSocketMessage.binary(bytes));

  /// Sends a close frame after pending sends and waits for the peer's reply.
  /// Repeated calls return the same future. Throws on a failed close handshake.
  /// The reason must fit in 123 UTF-8 bytes. Reserved wire codes are rejected.
  /// If [code] is null, the close frame has no code and [reason] must be empty.
  Future<void> close({int? code = 1000, String reason = ''}) {
    if (_closeFuture != null) return _closeFuture!;
    if (_closed) return done;
    final valid = code == null ? reason.isEmpty : _validCloseCode(code);
    if (!valid || utf8.encode(reason).length > 123) {
      throw ArgumentError(
        'Invalid close code, reason without a code or reason exceeds 123 UTF-8 bytes',
      );
    }
    _closing = true;
    return _closeFuture = _enqueue(() async {
      if (!_closed) {
        try {
          await rust.webSocketClose(
            handle: _handle,
            code: code,
            reason: reason,
          );
        } catch (e) {
          // The peer may have closed while this close was queued.
          final converted = _convertError(e);
          if (converted.kind != OxWebSocketErrorKind.closed) throw converted;
        }
      }
      await done;
      if (_error case final error?) throw error;
    });
  }

  /// Immediately releases the transport. [done] completes after cleanup.
  /// Use [close] for a graceful close handshake.
  void abort() {
    if (_closed) return;
    _closing = true;
    rust.webSocketAbort(handle: _handle);
  }

  /// Runs [operation] after all queued operations; a failure does not block the queue.
  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _sendQueue.then((_) => operation());
    _sendQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Keeps the first error, rejects later sends and reports [error] on [stream].
  void _recordError(OxWebSocketException error, [StackTrace? stack]) {
    _closing = true;
    _error ??= error;
    _controller.addError(error, stack);
  }
}

/// Throws an [ArgumentError] unless [value] fits an unsigned 32-bit integer and is positive.
void _checkLimit(int value, String name) {
  if (value <= 0 || value > 0xffffffff) {
    throw ArgumentError.value(value, name, 'Must be between 1 and 4294967295');
  }
}

/// Whether an application may send [code] (RFC 6455, section 7.4).
bool _validCloseCode(int code) =>
    (code >= 1000 && code <= 1003) ||
    (code >= 1007 && code <= 1013) ||
    (code >= 3000 && code <= 4999);

/// Returns the error for operations on a closing or closed connection.
OxWebSocketException _closedError() => const OxWebSocketException(
  kind: OxWebSocketErrorKind.closed,
  message: 'WebSocket is closing or closed',
);

/// Converts a Rust or unexpected error into an [OxWebSocketException].
OxWebSocketException _convertError(Object error) {
  if (error is OxWebSocketException) return error;
  if (error is rust.OxWebSocketError) {
    return OxWebSocketException(
      kind: switch (error.kind) {
        rust.OxWebSocketErrorKind.configuration =>
          OxWebSocketErrorKind.configuration,
        rust.OxWebSocketErrorKind.handshake => OxWebSocketErrorKind.handshake,
        rust.OxWebSocketErrorKind.connection => OxWebSocketErrorKind.connection,
        rust.OxWebSocketErrorKind.protocol => OxWebSocketErrorKind.protocol,
        rust.OxWebSocketErrorKind.timeout => OxWebSocketErrorKind.timeout,
        rust.OxWebSocketErrorKind.closed => OxWebSocketErrorKind.closed,
      },
      message: error.message,
      statusCode: error.statusCode,
    );
  }
  return OxWebSocketException(
    kind: OxWebSocketErrorKind.connection,
    message: error.toString(),
  );
}
