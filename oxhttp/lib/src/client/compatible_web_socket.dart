import 'dart:async';
import 'dart:typed_data';

import 'package:oxhttp/src/client/ox_http_client.dart';
import 'package:oxhttp/src/client/ox_web_socket_connection.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/model/websocket.dart';
import 'package:web_socket/web_socket.dart';
import 'package:web_socket_channel/adapter_web_socket_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// A [WebSocketChannel] of the `web_socket_channel` package that is backed by
/// an [OxWebSocketConnection].
///
/// Behaves like the default channel of that package, see [AdapterWebSocketChannel]:
/// - Await [ready] and handle its error, otherwise a failed connection is an
///   unhandled error. The error is a [WebSocketChannelException] whose `inner`
///   is an [OxWrappedWebSocketException]. If the handshake timed out, it is also
///   a [TimeoutException].
/// - The channel cannot report that sending failed or apply backpressure. Use
///   [OxWebSocketConnection] if you need either.
/// - Reading stops while 64 MiB of messages are unread, see
///   [OxWebSocketConnection.stream].
/// - Canceling the subscription of [stream] does not close the connection; close
///   the [sink] instead.
class OxCompatibleWebSocketChannel extends AdapterWebSocketChannel {
  /// Tracks which messages the listener of [stream] has received.
  final _UnreadMessages _unread;

  /// Wraps the pending [webSocket].
  OxCompatibleWebSocketChannel._(Future<OxCompatibleWebSocket> webSocket)
    : this._withUnread(webSocket, _UnreadMessages());

  /// Wraps the pending [webSocket], whose messages are tracked by [_unread].
  OxCompatibleWebSocketChannel._withUnread(
    Future<OxCompatibleWebSocket> webSocket,
    this._unread,
  ) : super(webSocket.then(_unread.track));

  /// Creates a channel from an existing [connection], or from one that is still being
  /// established, e.g. by [OxHttpClient.connectWebSocket]: [ready] then completes with it.
  ///
  /// Nothing else may listen to the stream of the [connection].
  OxCompatibleWebSocketChannel.of(FutureOr<OxWebSocketConnection> connection)
    : this._(
        _wrapErrors(Future.value(connection))
            .then((connection) => OxCompatibleWebSocket.of(connection)),
      );

  /// The received messages. Unlike the stream of the base class, which buffers all
  /// messages itself, it only counts those as read that the listener has received.
  @override
  late final Stream<dynamic> stream = _unread.watch(super.stream);

  /// Connects to the ws:// or wss:// [url]. The channel is returned at once;
  /// [ready] completes when the connection is established.
  ///
  /// See [OxWebSocketConnection.connect] for the parameters.
  factory OxCompatibleWebSocketChannel.connect(
    Uri url, {
    Iterable<String>? protocols,
    ClientSettings settings = const ClientSettings(),
    HttpHeaders? headers,
    int maxMessageSize = 16 * 1024 * 1024,
    Duration closeTimeout = const Duration(seconds: 5),
    Duration sendTimeout = const Duration(seconds: 30),
    Duration? pingInterval,
  }) => OxCompatibleWebSocketChannel._(
    OxCompatibleWebSocket.connect(
      url,
      protocols: protocols,
      settings: settings,
      headers: headers,
      maxMessageSize: maxMessageSize,
      closeTimeout: closeTimeout,
      sendTimeout: sendTimeout,
      pingInterval: pingInterval,
    ),
  );
}

/// Counts the messages that a channel has buffered, so that no more are read while there
/// are too many.
class _UnreadMessages {
  /// The connection, once it is established.
  OxWebSocketConnection? _connection;

  /// The number of messages between [track] and [watch].
  int _count = 0;

  /// Whether the listener has gone, so that messages are discarded.
  bool _discarding = false;

  /// Counts the messages of [webSocket] instead of marking them as read.
  OxCompatibleWebSocket track(OxCompatibleWebSocket webSocket) {
    final connection = _connection = webSocket.connection;
    webSocket._onDelivered = (length) {
      if (_discarding) {
        connection.messageConsumed(length);
      } else {
        _count++;
      }
    };
    return webSocket;
  }

  /// Returns [messages], marking each as read when the listener receives it, and all of
  /// them once the listener cancels its subscription: the connection stays open then.
  Stream<Object?> watch(Stream<Object?> messages) {
    final controller = StreamController<Object?>(sync: true);
    controller.onListen = () {
      final subscription = messages.listen(
        (message) {
          _count--;
          _connection?.messageConsumed(switch (message) {
            String() => message.length,
            Uint8List() => message.length,
            _ => 0,
          });
          controller.add(message);
        },
        onError: controller.addError,
        onDone: controller.close,
      );
      controller
        ..onPause = subscription.pause
        ..onResume = subscription.resume
        ..onCancel = () {
          _discarding = true;
          _connection?.messagesDiscarded(_count);
          _count = 0;
          return subscription.cancel();
        };
    };
    return controller.stream;
  }
}

/// A [WebSocket] of the `web_socket` package that is backed by an
/// [OxWebSocketConnection].
///
/// Differs from the `dart:io` implementation of that package as follows:
/// - [close] accepts every code that [OxWebSocketConnection.close] accepts, e.g.
///   1001 (going away).
/// - The server must select one of the requested subprotocols.
/// - Received binary data is unmodifiable.
class OxCompatibleWebSocket implements WebSocket {
  /// The actual connection, e.g. to inspect [OxWebSocketConnection.error].
  final OxWebSocketConnection connection;

  /// Buffers [events]; closed once the socket is closed by either side.
  final _events = StreamController<WebSocketEvent>();

  /// Called with the length of each message that the listener of [events] receives.
  late void Function(int length) _onDelivered = connection.messageConsumed;

  /// Creates a socket from an existing [connection], whose stream must not have
  /// been listened to. Only for advanced use cases.
  OxCompatibleWebSocket.of(this.connection) {
    connection.unacknowledgedStream.listen(
      (message) {
        if (_events.isClosed) return;
        _events.add(switch (message) {
          OxWebSocketText(:final text) => TextDataReceived(text),
          OxWebSocketBinary(:final bytes) => BinaryDataReceived(bytes),
        });
      },
      // [WebSocket.events] must not contain errors. The failure is reported with
      // the CloseReceived event below.
      onError: (Object _) {},
      onDone: () {
        if (_events.isClosed) return;
        _events.add(
          CloseReceived(
            connection.closeCode,
            connection.closeReason ?? connection.error?.message ?? '',
          ),
        );
        unawaited(_events.close());
      },
    );
  }

  /// Connects to the ws:// or wss:// [url].
  ///
  /// See [OxWebSocketConnection.connect] for the parameters. Throws an
  /// [OxWrappedWebSocketException] if the connection cannot be established, which
  /// is an [OxWrappedWebSocketTimeoutException] if the handshake timed out.
  static Future<OxCompatibleWebSocket> connect(
    Uri url, {
    Iterable<String>? protocols,
    ClientSettings settings = const ClientSettings(),
    HttpHeaders? headers,
    int maxMessageSize = 16 * 1024 * 1024,
    Duration closeTimeout = const Duration(seconds: 5),
    Duration sendTimeout = const Duration(seconds: 30),
    Duration? pingInterval,
  }) async => OxCompatibleWebSocket.of(
    await _wrapErrors(
      OxWebSocketConnection.connect(
        url.toString(),
        settings: settings,
        headers: headers,
        protocols: [...?protocols],
        maxMessageSize: maxMessageSize,
        closeTimeout: closeTimeout,
        sendTimeout: sendTimeout,
        pingInterval: pingInterval,
      ),
    ),
  );

  /// Reading stops while too many events are buffered, see
  /// [OxWebSocketConnection.stream].
  @override
  late final Stream<WebSocketEvent> events = _events.stream.map((event) {
    switch (event) {
      case TextDataReceived(:final text):
        _onDelivered(text.length);
      case BinaryDataReceived(:final data):
        _onDelivered(data.length);
      case CloseReceived():
    }
    return event;
  });

  @override
  String get protocol => connection.protocol ?? '';

  @override
  void sendText(String s) => _send(OxWebSocketMessage.text(s));

  @override
  void sendBytes(Uint8List b) => _send(OxWebSocketMessage.binary(b));

  /// Queues [message]. Failures end the connection and are reported by [events].
  void _send(OxWebSocketMessage message) {
    if (_events.isClosed) throw WebSocketConnectionClosed();
    connection.send(message).ignore();
  }

  /// Closes [events] at once and completes when the connection is released, even
  /// if the peer did not answer the close frame in time. A [reason] without a
  /// [code] is sent with the code 1000, because a close frame cannot omit it.
  @override
  Future<void> close([int? code, String? reason]) async {
    if (_events.isClosed) throw WebSocketConnectionClosed();
    // Throws on invalid arguments, which must leave the socket open.
    final closed = connection.close(
      code: code ?? (reason == null || reason.isEmpty ? null : 1000),
      reason: reason ?? '',
    );
    unawaited(_events.close());
    try {
      await closed;
    } on OxWebSocketException {
      // The connection is released nevertheless; see [connection] for the error.
    }
  }
}

/// Returns [connection] with an [OxWebSocketException] converted into the exceptions of
/// this library.
Future<OxWebSocketConnection> _wrapErrors(
  Future<OxWebSocketConnection> connection,
) async {
  try {
    return await connection;
  } on OxWebSocketException catch (e, st) {
    Error.throwWithStackTrace(
      e.kind == OxWebSocketErrorKind.timeout
          ? OxWrappedWebSocketTimeoutException(e)
          : OxWrappedWebSocketException(e),
      st,
    );
  }
}

/// Every exception must be a [WebSocketException]
/// as per convention of the `web_socket` package.
class OxWrappedWebSocketException extends WebSocketException {
  /// The original exception that was thrown by oxhttp.
  final OxWebSocketException oxWebSocketException;

  /// Wraps [oxWebSocketException].
  OxWrappedWebSocketException(this.oxWebSocketException)
    : super(oxWebSocketException.message);

  @override
  String toString() => oxWebSocketException.toString();
}

/// Special case for [TimeoutException].
///
/// [AdapterWebSocketChannel] passes on a [TimeoutException] without wrapping it,
/// so this is a [WebSocketChannelException] as well.
class OxWrappedWebSocketTimeoutException extends OxWrappedWebSocketException
    implements TimeoutException, WebSocketChannelException {
  /// Wraps the timeout [oxWebSocketException].
  OxWrappedWebSocketTimeoutException(super.oxWebSocketException);

  /// Always null: the timeout that expired is not known.
  @override
  Duration? get duration => null;

  @override
  Object get inner => OxWrappedWebSocketException(oxWebSocketException);
}
