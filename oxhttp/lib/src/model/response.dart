import 'dart:convert';
import 'dart:io' show RedirectInfo, X509Certificate;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/client/ox_web_socket_connection.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/rust/api/http.dart' as rust;
import 'package:oxhttp/src/util/http_header.dart';
import 'package:oxhttp/src/util/redirects.dart';
import 'package:oxhttp/src/util/x509_certificate.dart';

/// A response; the subtype depends on the expected body of the request.
sealed class HttpResponse {
  /// The IP address of the server, or of the proxy if one is used.
  ///
  /// Null over HTTP/3, where it is not available.
  final String? remoteIp;

  /// The port that belongs to [remoteIp].
  final int? remotePort;

  /// The port of the connection on this device.
  ///
  /// Null over HTTP/3, where it is not available.
  final int? localPort;

  /// The HTTP request that this response is associated with.
  final HttpRequest request;

  /// The URL given to the constructor.
  final String? _url;

  /// The URL that sent this response, without the fragment. It differs from the one
  /// of the [request] if redirects were followed, and it includes
  /// [ClientSettings.baseUrl] and the query parameters.
  ///
  /// The URL of the [request] if none was given to the constructor.
  String get url => _url ?? request.url;

  /// The redirects that were followed, in order. Each has the status code of the
  /// redirect, and the absolute URL and method of the request that followed it.
  final List<RedirectInfo> redirects;

  /// The HTTP version of this response.
  final HttpVersion version;

  /// The HTTP status code of this response.
  final int statusCode;

  /// The text the server sent with the [statusCode], e.g. `Not Found`. Empty if there
  /// is none, or if it is not ASCII.
  ///
  /// Null over HTTP/2 and HTTP/3, which have no reason phrases.
  final String? reasonPhrase;

  /// The certificate of the server that sent this response.
  ///
  /// Null without TLS, and over HTTP/3, where it is not available.
  final X509Certificate? certificate;

  /// The HTTP headers of this response. Values are decoded as UTF-8, or as Latin-1 if
  /// they are not valid UTF-8.
  final List<(String, String)> headers;

  /// Response headers converted as a map.
  Map<String, String> get headerMap => headers.asHeaderMap;

  /// Response headers converted as a map respecting multiple values.
  Map<String, List<String>> get headerMapList => headers.asHeaderMapList;

  /// Base constructor for the response variants.
  const HttpResponse({
    required this.remoteIp,
    required this.request,
    required this.version,
    required this.statusCode,
    required this.headers,
    this.remotePort,
    this.localPort,
    this.reasonPhrase,
    this.certificate,
    this.redirects = const [],
    this._url,
  });
}

/// A response with a text body.
class HttpTextResponse extends HttpResponse {
  /// The body decoded as text.
  final String body;

  /// Creates a text response.
  const HttpTextResponse({
    required super.remoteIp,
    required super.request,
    required super.version,
    required super.statusCode,
    required super.headers,
    super.remotePort,
    super.localPort,
    super.reasonPhrase,
    super.certificate,
    super.redirects,
    super.url,
    required this.body,
  });

  /// Convenience method to parse the body as JSON.
  dynamic get bodyToJson => jsonDecode(body);

  @override
  String toString() {
    return 'HttpTextResponse(${version.name}, status: $statusCode)';
  }
}

/// A response with a binary body.
class HttpBytesResponse extends HttpResponse {
  /// The body as bytes.
  final Uint8List body;

  /// Creates a binary response.
  const HttpBytesResponse({
    required super.remoteIp,
    required super.request,
    required super.version,
    required super.statusCode,
    required super.headers,
    super.remotePort,
    super.localPort,
    super.reasonPhrase,
    super.certificate,
    super.redirects,
    super.url,
    required this.body,
  });

  @override
  String toString() {
    return 'HttpBytesResponse(${version.name}, status: $statusCode)';
  }
}

/// A response whose body is streamed.
class HttpStreamResponse extends HttpResponse {
  /// The body chunks; can only be listened to once.
  final Stream<Uint8List> body;

  /// Creates a streamed response.
  const HttpStreamResponse({
    required super.remoteIp,
    required super.request,
    required super.version,
    required super.statusCode,
    required super.headers,
    super.remotePort,
    super.localPort,
    super.reasonPhrase,
    super.certificate,
    super.redirects,
    super.url,
    required this.body,
  });

  @override
  String toString() {
    return 'HttpStreamResponse(${version.name}, status: $statusCode)';
  }
}

/// A response whose body was saved to a file.
class HttpFileResponse extends HttpResponse {
  /// The path of the file, as given in the request.
  final String path;

  /// Creates the response of a completed download.
  const HttpFileResponse({
    required super.remoteIp,
    required super.request,
    required super.version,
    required super.statusCode,
    required super.headers,
    super.remotePort,
    super.localPort,
    super.reasonPhrase,
    super.certificate,
    super.redirects,
    super.url,
    required this.path,
  });

  @override
  String toString() {
    return 'HttpFileResponse(${version.name}, status: $statusCode, path: $path)';
  }
}

/// The response to a successful WebSocket handshake, with the status code 101.
class HttpWebSocketResponse extends HttpResponse {
  /// The open connection.
  final OxWebSocketConnection connection;

  /// Creates the response that opened [connection].
  const HttpWebSocketResponse({
    required super.remoteIp,
    required super.request,
    required super.version,
    required super.statusCode,
    required super.headers,
    super.remotePort,
    super.localPort,
    super.reasonPhrase,
    super.certificate,
    super.redirects,
    super.url,
    required this.connection,
  });

  @override
  String toString() {
    return 'HttpWebSocketResponse(${version.name}, status: $statusCode)';
  }
}

/// The HTTP version of a response.
enum HttpVersion { http09, http1_0, http1_1, http2, http3, other }

/// Converts a Rust response, with [body] in place of its own if given. [bodyStream] is
/// required exactly for streamed bodies.
@internal
HttpResponse parseHttpResponse(
  HttpRequest request,
  rust.HttpResponse response, {
  rust.HttpResponseBody? body,
  Stream<Uint8List>? bodyStream,
}) {
  body ??= response.body;
  assert((body is rust.HttpResponseBody_Stream) == (bodyStream != null));

  return switch (body) {
    rust.HttpResponseBody_Text text => HttpTextResponse(
      url: response.url,
      redirects: parseRedirects(response.redirects),
      remoteIp: response.remoteIp,
      remotePort: response.remotePort,
      localPort: response.localPort,
      request: request,
      version: parseHttpVersion(response.version),
      statusCode: response.statusCode,
      headers: response.headers,
      reasonPhrase: response.reasonPhrase,
      certificate: _parseCertificate(response),
      body: text.field0,
    ),
    rust.HttpResponseBody_Bytes bytes => HttpBytesResponse(
      url: response.url,
      redirects: parseRedirects(response.redirects),
      remoteIp: response.remoteIp,
      remotePort: response.remotePort,
      localPort: response.localPort,
      request: request,
      version: parseHttpVersion(response.version),
      statusCode: response.statusCode,
      headers: response.headers,
      reasonPhrase: response.reasonPhrase,
      certificate: _parseCertificate(response),
      body: bytes.field0,
    ),
    rust.HttpResponseBody_Stream _ => HttpStreamResponse(
      url: response.url,
      redirects: parseRedirects(response.redirects),
      remoteIp: response.remoteIp,
      remotePort: response.remotePort,
      localPort: response.localPort,
      request: request,
      version: parseHttpVersion(response.version),
      statusCode: response.statusCode,
      headers: response.headers,
      reasonPhrase: response.reasonPhrase,
      certificate: _parseCertificate(response),
      body: bodyStream!,
    ),
  };
}

/// Converts the Rust response of a download saved to [path].
@internal
HttpFileResponse parseFileResponse(
  HttpRequest request,
  rust.HttpResponse response,
  String path,
) => HttpFileResponse(
  url: response.url,
  redirects: parseRedirects(response.redirects),
  remoteIp: response.remoteIp,
  remotePort: response.remotePort,
  localPort: response.localPort,
  request: request,
  version: parseHttpVersion(response.version),
  statusCode: response.statusCode,
  headers: response.headers,
  reasonPhrase: response.reasonPhrase,
  certificate: _parseCertificate(response),
  path: path,
);

/// Converts the Rust response of the handshake that opened [connection].
@internal
HttpWebSocketResponse parseWebSocketResponse(
  HttpRequest request,
  rust.HttpResponse response,
  OxWebSocketConnection connection,
) => HttpWebSocketResponse(
  url: response.url,
  redirects: parseRedirects(response.redirects),
  remoteIp: response.remoteIp,
  remotePort: response.remotePort,
  localPort: response.localPort,
  request: request,
  version: parseHttpVersion(response.version),
  statusCode: response.statusCode,
  headers: response.headers,
  reasonPhrase: response.reasonPhrase,
  certificate: _parseCertificate(response),
  connection: connection,
);

/// Returns the certificate of the server that sent [response], if known.
X509Certificate? _parseCertificate(rust.HttpResponse response) =>
    switch (response.certificate) {
      final der? => DerCertificate(der),
      null => null,
    };

/// Converts a Rust HTTP version.
@internal
HttpVersion parseHttpVersion(rust.HttpVersion version) {
  return switch (version) {
    rust.HttpVersion.http09 => HttpVersion.http09,
    rust.HttpVersion.http10 => HttpVersion.http1_0,
    rust.HttpVersion.http11 => HttpVersion.http1_1,
    rust.HttpVersion.http2 => HttpVersion.http2,
    rust.HttpVersion.http3 => HttpVersion.http3,
    rust.HttpVersion.other => HttpVersion.other,
  };
}
