import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/client/io/io_headers.dart';
import 'package:oxhttp/src/client/io/io_response.dart';
import 'package:oxhttp/src/client/oxhttp_client.dart';
import 'package:oxhttp/src/model/cancel_token.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';

/// A `dart:io` request that is sent as a streamed request on the first write
/// or on [close].
@internal
class OxhttpIoRequest implements HttpClientRequest {
  /// The client sending the request.
  final OxhttpClient client;

  @override
  final String method;

  @override
  final Uri uri;

  @override
  final OxhttpIoHeaders headers = OxhttpIoHeaders();

  /// The body chunks written to the request.
  final _controller = StreamController<List<int>>();

  /// Completes with the response once its head arrives.
  final _responseCompleter = Completer<HttpStreamResponse>();

  /// Cancels the request on [abort].
  final _cancelToken = CancelToken();

  /// Creates a request; nothing is sent before a write or [close].
  OxhttpIoRequest(this.client, this.method, this.uri);

  /// Whether the request was sent.
  bool started = false;

  /// Starts the request on the first write, or on [close] if nothing was
  /// written. [hasBody] is false in the latter case.
  void startRequest({required bool hasBody}) async {
    if (started) {
      return;
    }

    started = true;

    final response = client.requestStream(
      method: HttpMethod(method.toUpperCase()),
      // Pass the query as is: splitting it into `uri.queryParameters` decodes
      // it, and re-encoding it changes it (e.g. `/` becomes `%2F`, repeated
      // keys collapse), which breaks signed URLs.
      url: uri.toString(),
      headers: HttpHeaders.list([
        ...headers.entries,
        if (contentLength != -1) ('content-length', contentLength.toString()),
      ]),
      // Without anything written, send no body at all: a stream body has an
      // unknown length even if empty, so e.g. a GET over HTTP/2 would not end
      // its stream with the headers, which some servers reject.
      body: hasBody ? HttpBody.stream(_controller.stream) : null,
      cancelToken: _cancelToken,
    );

    response
        .then((value) async {
          _controller.close();
          _responseCompleter.complete(value);
        })
        .catchError((error, stackTrace) {
          _controller.close();
          _responseCompleter.completeError(error, stackTrace);
        });
  }

  /// Ignored: the body is streamed.
  @override
  bool bufferOutput = true;

  @override
  int contentLength = -1;

  /// Ignored: text is always written as UTF-8.
  @override
  late Encoding encoding;

  /// Ignored: redirects follow `ClientSettings.redirectSettings`.
  @override
  bool followRedirects = true;

  /// Ignored: redirects follow `ClientSettings.redirectSettings`.
  @override
  int maxRedirects = 10;

  /// Ignored: connections are pooled by the Rust client.
  @override
  bool persistentConnection = true;

  /// Cancels the request; [exception] and [stackTrace] are ignored.
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    _cancelToken.cancel();
  }

  @override
  void add(List<int> data) {
    _controller.add(data);
    startRequest(hasBody: true);
  }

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
    final future = _controller.addStream(stream);
    startRequest(hasBody: true);
    return future;
  }

  @override
  void write(Object? object) {
    _controller.add(utf8.encode(object.toString()));
    startRequest(hasBody: true);
  }

  @override
  void writeAll(Iterable objects, [String separator = ""]) {
    _controller.add(utf8.encode(objects.join(separator)));
    startRequest(hasBody: true);
  }

  /// Writes [charCode] as a single byte.
  @override
  void writeCharCode(int charCode) {
    _controller.add([charCode]);
    startRequest(hasBody: true);
  }

  @override
  void writeln([Object? object = ""]) {
    _controller.add(utf8.encode('$object\n'));
    startRequest(hasBody: true);
  }

  /// Sends the request if not yet sent, ends the body and returns the response.
  @override
  Future<HttpClientResponse> close() async {
    startRequest(hasBody: false);
    // End the body. Otherwise a body of unknown length (sent chunked) never
    // ends, and a server waiting for it never responds.
    unawaited(_controller.close());
    final response = await _responseCompleter.future;
    return OxhttpIoResponse(response);
  }

  /// Not supported; throws an [UnimplementedError].
  @override
  HttpConnectionInfo? get connectionInfo => throw UnimplementedError();

  /// Not supported; throws an [UnimplementedError].
  @override
  List<Cookie> get cookies => throw UnimplementedError();

  /// Not supported; throws an [UnimplementedError].
  @override
  Future<HttpClientResponse> get done => throw UnimplementedError();

  /// Completes when the body is fully consumed.
  @override
  Future flush() => _controller.done;
}
