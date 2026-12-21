import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/model/websocket.dart';
import 'package:oxhttp/src/rust/api/websocket.dart' as rust;

/// One WebSocket connection. Initialize Oxhttp before calling [connect].
///
/// Uses HTTP/1.1 with the HTTP client's TLS, proxy and DNS configuration.
/// Redirects are rejected. HTTP interceptors, retries and connection pools are
/// not shared. Ping frames are answered automatically.
class OxhttpWebsocketConnection {
  /// The Rust connection.
  final rust.WebsocketHandle _handle;

  /// Delivers the received messages, see [stream].
  final _controller = StreamController<WebsocketMessage>();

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
  /// A peer close frame without a status code is reported as 1000.
  int? get closeCode => _closeCode;

  /// Backing field of [closeCode].
  int? _closeCode;

  /// The peer's close reason, or null before the connection is closed.
  String? get closeReason => _closeReason;

  /// Backing field of [closeReason].
  String? _closeReason;

  /// The terminal failure, also delivered as an error on [stream].
  OxhttpWebsocketException? get error => _error;

  /// Backing field of [error].
  OxhttpWebsocketException? _error;

  /// Whether the transport is released.
  bool get isClosed => _closed;

  /// A single-subscription stream of text and binary messages, in wire order.
  /// Messages arriving before listening or while paused are buffered. Consume
  /// promptly; canceling the subscription aborts the connection.
  Stream<WebsocketMessage> get stream => _controller.stream;

  /// Completes when the transport is released, even without a stream listener.
  /// Failures are reported through [stream] and [error], not this future.
  Future<void> get done => _done.future;

  /// Wraps [_handle] and starts listening, so no message is lost.
  OxhttpWebsocketConnection._(this._handle)
    : protocol = rust.websocketProtocol(handle: _handle) {
    _controller.onCancel = () {
      abort();
      return done;
    };
    rust
        .websocketListen(handle: _handle)
        .listen(
          (event) {
            switch (event) {
              case rust.WebsocketEvent_Message(:final field0):
                _controller.add(switch (field0) {
                  rust.WebsocketMessage_Text(:final field0) =>
                    WebsocketMessage.text(field0),
                  rust.WebsocketMessage_Binary(:final field0) =>
                    WebsocketMessage.binary(field0),
                });
              case rust.WebsocketEvent_Closed(:final code, :final reason):
                _closing = true;
                _closeCode = code;
                _closeReason = reason;
              case rust.WebsocketEvent_Error(:final field0):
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
  static Future<OxhttpWebsocketConnection> connect(
    String url, {
    ClientSettings settings = const ClientSettings(),
    HttpHeaders? headers,
    List<String> protocols = const [],
    int maxMessageSize = 16 * 1024 * 1024,
    Duration closeTimeout = const Duration(seconds: 5),
    Duration sendTimeout = const Duration(seconds: 30),
  }) async {
    _checkLimit(maxMessageSize, 'maxMessageSize');
    _checkLimit(closeTimeout.inMilliseconds, 'closeTimeout');
    _checkLimit(sendTimeout.inMilliseconds, 'sendTimeout');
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
      final handle = await rust.websocketConnect(
        settings: settings.toRustType(),
        url: '${settings.baseUrl ?? ''}$url',
        headers: headerList,
        protocols: protocols,
        maxMessageSize: maxMessageSize,
        closeTimeoutMs: closeTimeout.inMilliseconds,
        sendTimeoutMs: sendTimeout.inMilliseconds,
      );
      return OxhttpWebsocketConnection._(handle);
    } catch (e) {
      throw _convertError(e);
    }
  }

  /// Completes when the message is flushed to the transport. Calls are ordered.
  /// Await sends to apply backpressure; completion is not a peer acknowledgement.
  Future<void> send(WebsocketMessage message) {
    if (_closing) return Future.error(_closedError());
    return _enqueue(() async {
      if (_closed) throw _closedError();
      try {
        await rust.websocketSend(
          handle: _handle,
          message: switch (message) {
            WebsocketText(:final text) => rust.WebsocketMessage.text(text),
            WebsocketBinary(:final bytes) => rust.WebsocketMessage.binary(
              bytes,
            ),
          },
        );
      } catch (e) {
        throw _convertError(e);
      }
    });
  }

  /// Sends a text message, see [send].
  Future<void> sendText(String text) => send(WebsocketMessage.text(text));

  /// Sends a binary message, see [send].
  Future<void> sendBytes(Uint8List bytes) =>
      send(WebsocketMessage.binary(bytes));

  /// Sends a close frame after pending sends and waits for the peer's reply.
  /// Repeated calls return the same future. Throws on a failed close handshake.
  /// The reason must fit in 123 UTF-8 bytes. Reserved wire codes are rejected.
  Future<void> close({int code = 1000, String reason = ''}) {
    if (_closeFuture != null) return _closeFuture!;
    if (_closed) return done;
    if (!_validCloseCode(code) || utf8.encode(reason).length > 123) {
      throw ArgumentError(
        'Invalid close code or reason exceeds 123 UTF-8 bytes',
      );
    }
    _closing = true;
    return _closeFuture = _enqueue(() async {
      if (!_closed) {
        try {
          await rust.websocketClose(
            handle: _handle,
            code: code,
            reason: reason,
          );
        } catch (e) {
          // The peer may have closed while this close was queued.
          final converted = _convertError(e);
          if (converted.kind != WebsocketErrorKind.closed) throw converted;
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
    rust.websocketAbort(handle: _handle);
  }

  /// Runs [operation] after all queued operations; a failure does not block the queue.
  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _sendQueue.then((_) => operation());
    _sendQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Keeps the first error, rejects later sends and reports [error] on [stream].
  void _recordError(OxhttpWebsocketException error, [StackTrace? stack]) {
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
OxhttpWebsocketException _closedError() => const OxhttpWebsocketException(
  kind: WebsocketErrorKind.closed,
  message: 'WebSocket is closing or closed',
);

/// Converts a Rust or unexpected error into an [OxhttpWebsocketException].
OxhttpWebsocketException _convertError(Object error) {
  if (error is OxhttpWebsocketException) return error;
  if (error is rust.WebsocketError) {
    return OxhttpWebsocketException(
      kind: switch (error.kind) {
        rust.WebsocketErrorKind.configuration =>
          WebsocketErrorKind.configuration,
        rust.WebsocketErrorKind.handshake => WebsocketErrorKind.handshake,
        rust.WebsocketErrorKind.connection => WebsocketErrorKind.connection,
        rust.WebsocketErrorKind.protocol => WebsocketErrorKind.protocol,
        rust.WebsocketErrorKind.timeout => WebsocketErrorKind.timeout,
        rust.WebsocketErrorKind.closed => WebsocketErrorKind.closed,
      },
      message: error.message,
      statusCode: error.statusCode,
    );
  }
  return OxhttpWebsocketException(
    kind: WebsocketErrorKind.connection,
    message: error.toString(),
  );
}
