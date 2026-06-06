import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:rhttp_dart/rhttp_dart.dart' as rhttp_dart;
import 'package:rhttp_dart/src/model/response.dart';

@internal
class RhttpIoResponse with Stream<List<int>> implements HttpClientResponse {
  final HttpStreamResponse _response;
  final HttpHeaders _headers;
  RhttpIoResponse(this._response, this._headers);

  @override
  int get statusCode => _response.statusCode;

  @override
  int get contentLength =>
      int.tryParse(_response.headerMap['content-length'] ?? '-1') ?? -1;

  @override
  HttpHeaders get headers => _headers;

  @override
  X509Certificate? get certificate => throw UnimplementedError();

  @override
  HttpClientResponseCompressionState get compressionState =>
      // reqwest decompresses gzip, brotli, deflate and zstd bodies itself and
      // removes the content-encoding header, so the body is never compressed.
      HttpClientResponseCompressionState.notCompressed;

  @override
  HttpConnectionInfo? get connectionInfo => throw UnimplementedError();

  @override
  List<Cookie> get cookies => throw UnimplementedError();

  @override
  Future<Socket> detachSocket() => throw UnimplementedError();

  @override
  bool get isRedirect {
    if (_response.request.method == rhttp_dart.HttpMethod.get ||
        _response.request.method == rhttp_dart.HttpMethod.head) {
      return statusCode == HttpStatus.movedPermanently ||
          statusCode == HttpStatus.permanentRedirect ||
          statusCode == HttpStatus.found ||
          statusCode == HttpStatus.seeOther ||
          statusCode == HttpStatus.temporaryRedirect;
    } else if (_response.request.method == rhttp_dart.HttpMethod.post) {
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

  @override
  bool get persistentConnection =>
      // The connection pool is not exposed, so rely on the response header.
      !(_response.headerMap['connection'] ?? '')
          .toLowerCase()
          .split(',')
          .any((token) => token.trim() == 'close');

  @override
  String get reasonPhrase => "";

  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) {
    throw UnimplementedError();
  }

  @override
  List<RedirectInfo> get redirects => []; // leaving this empty since we cant extract the redirect from rust side
}
