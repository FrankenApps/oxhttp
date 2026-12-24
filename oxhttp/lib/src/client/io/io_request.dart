import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/client/io/io_exceptions.dart';
import 'package:oxhttp/src/client/io/io_headers.dart';
import 'package:oxhttp/src/client/io/io_response.dart';
import 'package:oxhttp/src/client/ox_http_client.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/util/redirects.dart';

/// A `dart:io` request that is sent as a streamed request on the first write
/// or on [close].
@internal
class OxHttpIoRequest implements HttpClientRequest {
  /// The client sending the request.
  final OxHttpClient client;

  @override
  final String method;

  @override
  final Uri uri;

  @override
  final OxHttpIoHeaders headers = OxHttpIoHeaders();

  /// The body chunks written to the request.
  final _controller = StreamController<List<int>>();

  /// The number of body chunks the request has not read yet.
  int _unreadChunks = 0;

  /// Completes once the request has read all chunks, see [flush].
  Completer<void>? _flushed;

  /// Completes with the response once its head arrives.
  final _responseCompleter = Completer<HttpClientResponse>();

  /// The response of [_responseCompleter], once it arrived.
  HttpClientResponse? _response;

  /// Completed by [abort] to cancel the request.
  final _abort = Completer<void>();

  /// Creates a request; nothing is sent before a write or [close].
  OxHttpIoRequest(this.client, this.method, this.uri) {
    // [close] and [done] report a failure, which must not surface as unhandled before.
    _responseCompleter.future.ignore();
  }

  /// Whether the request was sent.
  bool started = false;

  /// Starts the request on the first write, or on [close] if nothing was
  /// written. [hasBody] is false in the latter case.
  void startRequest({required bool hasBody}) async {
    if (started) {
      return;
    }

    started = true;
    _addCookieHeader();
    if (hasBody && contentLength == 0) {
      // Redirects of a request with a streamed body are not followed.
      hasBody = false;
      _discardEmptyBody();
    }

    final response = client.requestStream(
      method: HttpMethod(method.toUpperCase()),
      // Pass the query as is: splitting it into `uri.queryParameters` decodes
      // it, and re-encoding it changes it (e.g. `/` becomes `%2F`, repeated
      // keys collapse), which breaks signed URLs.
      url: uri.toString(),
      headers: HttpHeaders.list(headers.entries.toList()),
      // Without anything written, send no body at all: a stream body has an
      // unknown length even if empty, so e.g. a GET over HTTP/2 would not end
      // its stream with the headers, which some servers reject.
      body: hasBody
          ? HttpBody.stream(_controller.stream.map(_onChunkRead))
          : null,
      abortTrigger: _abort.future,
      redirectSettings: adapterRedirectSettings(
        followRedirects: followRedirects,
        maxRedirects: maxRedirects,
        clientSettings: client.settings.redirectSettings,
      ),
    );

    // Keep the controller open: the caller may still write, and closing it while
    // a stream is added throws.
    response
        .then((value) {
          if (_responseCompleter.isCompleted) return;
          _responseCompleter.complete(_response = OxHttpIoResponse(value));
          _completeFlush();
        })
        .catchError((Object error, StackTrace stackTrace) {
          if (_responseCompleter.isCompleted) return;
          _responseCompleter.completeError(
            error is OxHttpException ? toIoException(error) : error,
            stackTrace,
          );
          _completeFlush();
        });
  }

  /// Reads the body, which is not sent; fails the request if it is not empty.
  void _discardEmptyBody() {
    _controller.stream.map(_onChunkRead).listen((chunk) {
      if (chunk.isEmpty || _responseCompleter.isCompleted) return;
      _responseCompleter.completeError(
        HttpException(
          'Content size exceeds specified contentLength of 0',
          uri: uri,
        ),
      );
      abort();
    }, onError: (Object _) {});
  }

  /// Adds the [cookies] to the `cookie` header.
  void _addCookieHeader() {
    if (cookies.isEmpty) return;
    // RFC 6265 allows only one such header.
    headers.set(
      'cookie',
      [
        ...?headers['cookie'],
        for (final cookie in cookies) '${cookie.name}=${cookie.value}',
      ].join('; '),
    );
  }

  /// Adds [data] to the body, sending the request on the first write.
  void _write(List<int> data) {
    _controller.add(data);
    _unreadChunks++;
    startRequest(hasBody: true);
  }

  /// Completes [flush] if [chunk] is the last one written; returns [chunk].
  List<int> _onChunkRead(List<int> chunk) {
    _unreadChunks--;
    if (_unreadChunks == 0) {
      _completeFlush();
    }
    return chunk;
  }

  /// Completes the pending [flush], if any.
  void _completeFlush() {
    _flushed?.complete();
    _flushed = null;
  }

  /// Ignored: the body is streamed.
  @override
  bool bufferOutput = true;

  @override
  int get contentLength => headers.contentLength;

  @override
  set contentLength(int length) => headers.contentLength = length;

  /// Ignored: text is always written as UTF-8.
  @override
  late Encoding encoding;

  /// Whether to follow redirects, unless disabled by `ClientSettings.redirectSettings`.
  /// Must be set before the first write.
  @override
  bool followRedirects = true;

  /// The maximum number of redirects to follow. If `ClientSettings.redirectSettings` is
  /// set, it replaces the default. Must be set before the first write.
  @override
  int maxRedirects = defaultMaxRedirects;

  /// Ignored: connections are pooled by the Rust client.
  @override
  bool persistentConnection = true;

  /// Cancels the request. If there is no response yet, [close] and [done] fail with
  /// [exception], or an [HttpException] without one.
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    if (!_abort.isCompleted) {
      if (exception != null && !_responseCompleter.isCompleted) {
        _responseCompleter.completeError(exception, stackTrace);
        _completeFlush();
      }
      _abort.complete();
      // Not sent anymore, but fails, which completes [done].
      startRequest(hasBody: true);
    }
  }

  @override
  void add(List<int> data) => _write(data);

  /// Throws [error] instead of adding it to the body.
  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    if (stackTrace != null) {
      Error.throwWithStackTrace(error, stackTrace);
    } else {
      throw error;
    }
  }

  @override
  Future addStream(Stream<List<int>> stream) {
    final future = _controller.addStream(
      stream.map((chunk) {
        _unreadChunks++;
        return chunk;
      }),
    );
    startRequest(hasBody: true);
    return future;
  }

  @override
  void write(Object? object) {
    _write(utf8.encode(object.toString()));
  }

  @override
  void writeAll(Iterable objects, [String separator = ""]) {
    _write(utf8.encode(objects.join(separator)));
  }

  /// Writes [charCode] as a single byte.
  @override
  void writeCharCode(int charCode) {
    _write([charCode]);
  }

  @override
  void writeln([Object? object = ""]) {
    _write(utf8.encode('$object\n'));
  }

  /// Sends the request if not yet sent, ends the body and returns the response.
  @override
  Future<HttpClientResponse> close() {
    startRequest(hasBody: false);
    // End the body. Otherwise a body of unknown length (sent chunked) never
    // ends, and a server waiting for it never responds.
    unawaited(_controller.close());
    return done;
  }

  /// The addresses of the connection. Null before the response arrives, and over HTTP/3,
  /// where they are not available.
  @override
  HttpConnectionInfo? get connectionInfo => _response?.connectionInfo;

  /// The cookies to send. If there are any, those stored by the client are not sent.
  /// Must be changed before the first write.
  @override
  final List<Cookie> cookies = [];

  /// Completes with the response, or fails, like the future of [close].
  @override
  Future<HttpClientResponse> get done => _responseCompleter.future;

  /// Completes when the request has read everything written so far, although it
  /// may still buffer it, or when the request ends. Failures are only reported
  /// by [close] and [done].
  @override
  Future<void> flush() async {
    if (_unreadChunks > 0 && !_responseCompleter.isCompleted) {
      await (_flushed ??= Completer<void>()).future;
    }
  }
}
