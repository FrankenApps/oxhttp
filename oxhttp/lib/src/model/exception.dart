import 'dart:io' show RedirectInfo;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/rust/api/error.dart' as rust;
import 'package:oxhttp/src/rust/api/http.dart' as rust_http;
import 'package:oxhttp/src/util/http_header.dart';
import 'package:oxhttp/src/util/redirects.dart';

/// The base class of the exceptions of the `oxhttp` library: request
/// failures ([OxHttpException]), client creation failures
/// ([OxHttpClientCreationException]) and WebSocket failures
/// (`OxWebSocketException`).
///
/// Catch it to handle any of them.
abstract class OxException implements Exception {
  /// Base constructor for the exceptions of the library.
  const OxException();
}

/// The base class for all exceptions thrown by requests of the `oxhttp`
/// library or by interceptors.
///
/// This class is not sealed to allow for custom exceptions.
class OxHttpException extends OxException {
  /// The associated request when the exception was thrown.
  final HttpRequest request;

  /// Creates an exception for [request].
  const OxHttpException(this.request);
}

/// An exception thrown when a client cannot be created from its settings,
/// e.g. because of an invalid proxy URL, certificate or DNS override.
///
/// Not an [OxHttpException]: it is thrown before there is any request.
class OxHttpClientCreationException extends OxException {
  /// A description of the cause, including the underlying error.
  final String message;

  /// Creates the exception with the cause [message].
  const OxHttpClientCreationException(this.message);

  @override
  String toString() => '[$runtimeType] Failed to create the client: $message';
}

/// An exception thrown when a request is canceled.
class OxHttpCancelException extends OxHttpException {
  /// Creates the exception for the cancelled [request].
  const OxHttpCancelException(super.request);

  @override
  String toString() =>
      '[$runtimeType] Request was canceled. URL: ${request.url}';
}

/// An exception thrown when a request times out.
class OxHttpTimeoutException extends OxHttpException {
  /// Creates the exception for the timed out [request].
  const OxHttpTimeoutException(super.request);

  @override
  String toString() => '[$runtimeType] Request timed out. URL: ${request.url}';
}

/// An exception thrown when a request is redirected more often than allowed.
class OxHttpRedirectException extends OxHttpException {
  /// The redirects that were followed before the limit was exceeded.
  final List<RedirectInfo> redirects;

  /// Creates the exception for the redirect failure of [request].
  const OxHttpRedirectException(super.request, [this.redirects = const []]);

  @override
  String toString() => '[$runtimeType] Redirect error. URL: ${request.url}';
}

/// An exception thrown on a 4xx or 5xx status code, by `downloadFile` on every status code
/// but 2xx, and passed to interceptors if a WebSocket handshake is answered with any but 101.
class OxHttpStatusCodeException extends OxHttpException {
  /// The status code of the response.
  final int statusCode;

  /// Response headers.
  final List<(String, String)> headers;

  /// Response headers converted as a map.
  Map<String, String> get headerMap => headers.asHeaderMap;

  /// Response headers converted as a map respecting multiple values.
  Map<String, List<String>> get headerMapList => headers.asHeaderMapList;

  /// The response body. For simplicity, we don't differentiate between
  /// text or bytes. Streams are always null.
  /// Can be [String], [Uint8List], or null.
  final Object? body;

  /// Creates the exception for an error status of [request].
  const OxHttpStatusCodeException({
    required HttpRequest request,
    required this.statusCode,
    required this.headers,
    required this.body,
  }) : super(request);

  @override
  String toString() =>
      '[$runtimeType] Status code: $statusCode. URL: ${request.url}';
}

/// An exception thrown when the server's certificate is invalid.
class OxHttpInvalidCertificateException extends OxHttpException {
  /// The more detailed error message.
  final String message;

  /// Creates the exception for a rejected server certificate.
  const OxHttpInvalidCertificateException({
    required HttpRequest request,
    required this.message,
  }) : super(request);

  @override
  String toString() =>
      '[$runtimeType] Invalid certificate. $message URL: ${request.url}';
}

/// An exception thrown when a connection error occurs.
/// For example, when the server is unreachable or internet is not available, or when the
/// connection is lost before the response is complete, see [wasConnected].
class OxHttpConnectionException extends OxHttpException {
  /// The more detailed error message.
  final String message;

  /// Whether the connection was lost after it was established. The server may then
  /// already have processed the request.
  final bool wasConnected;

  /// Creates the exception for a failed connection.
  const OxHttpConnectionException(
    super.request,
    this.message, {
    this.wasConnected = false,
  });

  @override
  String toString() =>
      '[$runtimeType] Connection error. URL: ${request.url} ($message)';
}

/// An exception thrown when a file cannot be read or written, e.g. by `uploadFile` or
/// `downloadFile`: it does not exist, permissions are missing or the disk is full.
class OxHttpFileException extends OxHttpException {
  /// A description of the cause, including the path and the underlying error.
  final String message;

  /// Creates the exception with the cause [message].
  const OxHttpFileException(super.request, this.message);

  @override
  String toString() => '[$runtimeType] $message. URL: ${request.url}';
}

/// An exception thrown by `downloadFile` with `overwrite: false` when the file already
/// exists. The file is unchanged.
class OxHttpFileExistsException extends OxHttpFileException {
  /// The path of the existing file.
  final String path;

  /// Creates the exception for the existing file at [path].
  const OxHttpFileExistsException(HttpRequest request, this.path)
    : super(request, 'The file "$path" already exists');
}

/// An exception thrown when a request is made with a disposed client.
class OxHttpClientDisposedException extends OxHttpException {
  /// Creates the exception for a request on a disposed client.
  const OxHttpClientDisposedException(super.request);

  @override
  String toString() =>
      '[$runtimeType] Client is already disposed. URL: ${request.url}';
}

/// An exception thrown by an interceptor.
/// Interceptors should only throw exceptions of type [OxHttpException].
class OxHttpInterceptorException extends OxHttpException {
  /// The error thrown by the interceptor.
  final Object error;

  /// Wraps the [error] an interceptor threw.
  OxHttpInterceptorException(super.request, this.error);

  @override
  String toString() => '[$runtimeType] $error. URL: ${request.url}';
}

/// An exception thrown when an unknown error occurs.
class OxHttpUnknownException extends OxHttpException {
  /// The error message
  final String message;

  /// Creates the exception with the error [message].
  const OxHttpUnknownException(super.request, this.message);

  @override
  String toString() => '[$runtimeType] $message';
}

/// Converts a Rust error into the matching [OxHttpException].
@internal
OxHttpException parseError(HttpRequest request, rust.OxHttpError error) {
  return switch (error) {
    rust.OxHttpError_OxHttpCancelError() => OxHttpCancelException(request),
    rust.OxHttpError_OxHttpTimeoutError() => OxHttpTimeoutException(request),
    rust.OxHttpError_OxHttpRedirectError(field0: final redirects) =>
      OxHttpRedirectException(request, parseRedirects(redirects)),
    rust.OxHttpError_OxHttpStatusCodeError(
      field0: final code,
      field1: final headers,
      field2: final body,
    ) =>
      OxHttpStatusCodeException(
        request: request,
        statusCode: code,
        headers: headers,
        body: switch (body) {
          rust_http.HttpResponseBody_Text() => body.field0,
          rust_http.HttpResponseBody_Bytes() => body.field0,
          rust_http.HttpResponseBody_Stream() => null,
        },
      ),
    rust.OxHttpError_OxHttpInvalidCertificateError(field0: final message) =>
      OxHttpInvalidCertificateException(request: request, message: message),
    rust.OxHttpError_OxHttpConnectionError(field0: final message) =>
      OxHttpConnectionException(request, message),
    rust.OxHttpError_OxHttpConnectionLostError(field0: final message) =>
      OxHttpConnectionException(request, message, wasConnected: true),
    rust.OxHttpError_OxHttpFileError(field0: final message) =>
      OxHttpFileException(request, message),
    rust.OxHttpError_OxHttpFileExistsError(field0: final path) =>
      OxHttpFileExistsException(request, path),
    rust.OxHttpError_OxHttpUnknownError(field0: final message) =>
      OxHttpUnknownException(request, message),
  };
}

/// Converts an [error] of the Rust side while creating a client.
@internal
OxHttpClientCreationException parseClientCreationError(
  rust.OxHttpError error,
) => OxHttpClientCreationException(switch (error) {
  rust.OxHttpError_OxHttpUnknownError(field0: final message) ||
  rust.OxHttpError_OxHttpConnectionError(field0: final message) ||
  rust.OxHttpError_OxHttpInvalidCertificateError(
    field0: final message,
  ) => message,
  _ => '$error',
});
