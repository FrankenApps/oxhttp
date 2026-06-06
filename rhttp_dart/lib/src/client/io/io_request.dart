import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:rhttp_dart/src/client/io/io_headers.dart';
import 'package:rhttp_dart/src/client/io/io_response.dart';
import 'package:rhttp_dart/src/client/rhttp_client.dart';
import 'package:rhttp_dart/src/model/cancel_token.dart';
import 'package:rhttp_dart/src/model/request.dart';
import 'package:rhttp_dart/src/model/response.dart';

@internal
class RhttpIoRequest implements HttpClientRequest {
  final RhttpClient client;

  @override
  final String method;

  @override
  final Uri uri;

  @override
  final RhttpIoHeaders headers = RhttpIoHeaders();

  final _controller = StreamController<List<int>>();
  final _responseCompleter = Completer<HttpStreamResponse>();
  final _cancelToken = CancelToken();

  RhttpIoRequest(this.client, this.method, this.uri);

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
        for (final entry in headers.headers.entries)
          for (final value in entry.value) (entry.key, value),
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

  @override
  bool bufferOutput = true;

  @override
  int contentLength = -1;

  @override
  late Encoding encoding;

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 10;

  @override
  bool persistentConnection = true;

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    _cancelToken.cancel();
  }

  @override
  void add(List<int> data) {
    _controller.add(data);
    startRequest(hasBody: true);
  }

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

  @override
  Future<HttpClientResponse> close() async {
    startRequest(hasBody: false);
    final response = await _responseCompleter.future;
    return RhttpIoResponse(response, headers);
  }

  @override
  HttpConnectionInfo? get connectionInfo => throw UnimplementedError();

  @override
  List<Cookie> get cookies => throw UnimplementedError();

  @override
  Future<HttpClientResponse> get done => throw UnimplementedError();

  @override
  Future flush() => _controller.done;
}
