import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/client/io/io_exceptions.dart';
import 'package:oxhttp/src/client/io/io_headers.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/util/redirects.dart';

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

  /// The certificate of the server, or null without TLS and over HTTP/3, where it is not
  /// available.
  @override
  X509Certificate? get certificate => _response.certificate;

  /// Whether the body is compressed, which is only possible if
  /// [ClientSettings.decompress] is false or the encoding is not supported.
  @override
  HttpClientResponseCompressionState get compressionState =>
      // reqwest removes the header if it decompresses the body.
      switch (_response.headerMap['content-encoding']?.toLowerCase()) {
        null ||
        '' ||
        'identity' => HttpClientResponseCompressionState.notCompressed,
        _ => HttpClientResponseCompressionState.compressed,
      };

  /// The addresses of the connection, or null over HTTP/3, where they are not available.
  @override
  HttpConnectionInfo? get connectionInfo => switch (_response) {
    HttpStreamResponse(
      :final remoteIp?,
      :final remotePort?,
      :final localPort?,
    ) =>
      _ConnectionInfo(InternetAddress(remoteIp), remotePort, localPort),
    _ => null,
  };

  /// The cookies set by the response, without those that cannot be parsed.
  @override
  late final List<Cookie> cookies = [
    for (final value in headers['set-cookie'] ?? const <String>[])
      ?_parseCookie(value),
  ];

  /// Parses a `Set-Cookie` header, or returns null if it is invalid.
  static Cookie? _parseCookie(String value) {
    try {
      return Cookie.fromSetCookieValue(value);
    } on Exception {
      return null;
    }
  }

  /// Not supported; throws an [UnimplementedError].
  @override
  Future<Socket> detachSocket() => throw UnimplementedError();

  /// Whether the status code is a redirect for the request method.
  @override
  bool get isRedirect =>
      isRedirectResponse(_response.request.method.value, statusCode);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _response.body
        .handleError(
          (Object e, StackTrace st) => Error.throwWithStackTrace(
            toIoException(e as OxHttpException),
            st,
          ),
          test: (e) => e is OxHttpException,
        )
        .listen(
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

  /// The reason phrase sent by the server; empty over HTTP/2 and HTTP/3, which have none.
  @override
  String get reasonPhrase => _response.reasonPhrase ?? '';

  /// Not supported; throws an [UnimplementedError].
  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) {
    throw UnimplementedError();
  }

  /// The redirects that were followed. Unlike those of [HttpClient], their locations are
  /// always absolute.
  @override
  List<RedirectInfo> get redirects => _response.redirects;
}

/// The addresses of the connection that a response was received on.
class _ConnectionInfo implements HttpConnectionInfo {
  @override
  final InternetAddress remoteAddress;

  @override
  final int remotePort;

  @override
  final int localPort;

  const _ConnectionInfo(this.remoteAddress, this.remotePort, this.localPort);
}
