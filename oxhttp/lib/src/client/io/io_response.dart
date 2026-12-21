import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:oxhttp/oxhttp.dart' as oxhttp;
import 'package:oxhttp/src/client/io/io_headers.dart';
import 'package:oxhttp/src/model/response.dart';

/// A `dart:io` response backed by a streamed response.
@internal
class OxHttpIoResponse with Stream<List<int>> implements HttpClientResponse {
  /// The underlying streamed response.
  final HttpStreamResponse _response;

  @override
  final HttpHeaders headers;

  /// Wraps [_response].
  OxHttpIoResponse(this._response)
    : headers = OxHttpIoHeaders.fromList(_response.headers);

  @override
  int get statusCode => _response.statusCode;

  @override
  int get contentLength =>
      int.tryParse(_response.headerMap['content-length'] ?? '-1') ?? -1;

  /// Not supported; throws an [UnimplementedError].
  @override
  X509Certificate? get certificate => throw UnimplementedError();

  @override
  HttpClientResponseCompressionState get compressionState =>
      // reqwest decompresses gzip, brotli, deflate and zstd bodies itself and
      // removes the content-encoding header, so the body is never compressed.
      HttpClientResponseCompressionState.notCompressed;

  /// Not supported; throws an [UnimplementedError].
  @override
  HttpConnectionInfo? get connectionInfo => throw UnimplementedError();

  /// Not supported; throws an [UnimplementedError].
  @override
  List<Cookie> get cookies => throw UnimplementedError();

  /// Not supported; throws an [UnimplementedError].
  @override
  Future<Socket> detachSocket() => throw UnimplementedError();

  /// Whether the status code is a redirect for the request method.
  @override
  bool get isRedirect {
    if (_response.request.method == oxhttp.HttpMethod.get ||
        _response.request.method == oxhttp.HttpMethod.head) {
      return statusCode == HttpStatus.movedPermanently ||
          statusCode == HttpStatus.permanentRedirect ||
          statusCode == HttpStatus.found ||
          statusCode == HttpStatus.seeOther ||
          statusCode == HttpStatus.temporaryRedirect;
    } else if (_response.request.method == oxhttp.HttpMethod.post) {
      return statusCode == HttpStatus.seeOther;
    }
    return false;
  }

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _response.body.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  /// Whether the response does not ask to close the connection.
  @override
  bool get persistentConnection =>
      // The connection pool is not exposed, so rely on the response header.
      !(_response.headerMap['connection'] ?? '')
          .toLowerCase()
          .split(',')
          .any((token) => token.trim() == 'close');

  /// Always empty: the reason phrase is not passed from Rust.
  @override
  String get reasonPhrase => "";

  /// Not supported; throws an [UnimplementedError].
  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) {
    throw UnimplementedError();
  }

  /// Always empty: the redirects are not passed from Rust.
  @override
  List<RedirectInfo> get redirects => [];
}
