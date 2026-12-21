import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/rust/api/error.dart' as rust;
import 'package:oxhttp/src/rust/api/http.dart' as rust_http;
import 'package:oxhttp/src/util/http_header.dart';

/// The base class for all exceptions thrown by the `oxhttp` library
/// or by interceptors.
///
/// This class is not sealed to allow for custom exceptions.
class OxhttpException {
  /// The associated request when the exception was thrown.
  final HttpRequest request;

  /// Creates an exception for [request].
  const OxhttpException(this.request);
}

/// An exception thrown when a request is canceled.
class OxhttpCancelException extends OxhttpException {
  /// Creates the exception for the cancelled [request].
  const OxhttpCancelException(super.request);

  @override
  String toString() =>
      '[$runtimeType] Request was canceled. URL: ${request.url}';
}

/// An exception thrown when a request times out.
class OxhttpTimeoutException extends OxhttpException {
  /// Creates the exception for the timed out [request].
  const OxhttpTimeoutException(super.request);

  @override
  String toString() => '[$runtimeType] Request timed out. URL: ${request.url}';
}

/// An exception thrown when there are issues related to redirects.
class OxhttpRedirectException extends OxhttpException {
  /// Creates the exception for the redirect failure of [request].
  const OxhttpRedirectException(super.request);

  @override
  String toString() => '[$runtimeType] Redirect error. URL: ${request.url}';
}

/// An exception thrown on a 4xx or 5xx status code.
class OxhttpStatusCodeException extends OxhttpException {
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
  const OxhttpStatusCodeException({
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
class OxhttpInvalidCertificateException extends OxhttpException {
  /// The more detailed error message.
  final String message;

  /// Creates the exception for a rejected server certificate.
  const OxhttpInvalidCertificateException({
    required HttpRequest request,
    required this.message,
  }) : super(request);

  @override
  String toString() =>
      '[$runtimeType] Invalid certificate. $message URL: ${request.url}';
}

/// An exception thrown when a connection error occurs.
/// For example, when the server is unreachable or internet is not available.
class OxhttpConnectionException extends OxhttpException {
  /// The more detailed error message.
  final String message;

  /// Creates the exception for a failed connection.
  const OxhttpConnectionException(super.request, this.message);

  @override
  String toString() =>
      '[$runtimeType] Connection error. URL: ${request.url} ($message)';
}

/// An exception thrown when a request is made with a disposed client.
class OxhttpClientDisposedException extends OxhttpException {
  /// Creates the exception for a request on a disposed client.
  const OxhttpClientDisposedException(super.request);

  @override
  String toString() =>
      '[$runtimeType] Client is already disposed. URL: ${request.url}';
}

/// An exception thrown by an interceptor.
/// Interceptors should only throw exceptions of type [OxhttpException].
class OxhttpInterceptorException extends OxhttpException {
  /// The error thrown by the interceptor.
  final Object error;

  /// Wraps the [error] an interceptor threw.
  OxhttpInterceptorException(super.request, this.error);

  @override
  String toString() => '[$runtimeType] $error. URL: ${request.url}';
}

/// An exception thrown when an unknown error occurs.
class OxhttpUnknownException extends OxhttpException {
  /// The error message
  final String message;

  /// Creates the exception with the error [message].
  const OxhttpUnknownException(super.request, this.message);

  @override
  String toString() => '[$runtimeType] $message';
}

/// Converts a Rust error into the matching [OxhttpException].
@internal
OxhttpException parseError(HttpRequest request, rust.OxhttpError error) {
  return switch (error) {
    rust.OxhttpError_OxhttpCancelError() => OxhttpCancelException(request),
    rust.OxhttpError_OxhttpTimeoutError() => OxhttpTimeoutException(request),
    rust.OxhttpError_OxhttpRedirectError() => OxhttpRedirectException(request),
    rust.OxhttpError_OxhttpStatusCodeError(
      field0: final code,
      field1: final headers,
      field2: final body,
    ) =>
      OxhttpStatusCodeException(
        request: request,
        statusCode: code,
        headers: headers,
        body: switch (body) {
          rust_http.HttpResponseBody_Text() => body.field0,
          rust_http.HttpResponseBody_Bytes() => body.field0,
          rust_http.HttpResponseBody_Stream() => null,
        },
      ),
    rust.OxhttpError_OxhttpInvalidCertificateError(field0: final message) =>
      OxhttpInvalidCertificateException(request: request, message: message),
    rust.OxhttpError_OxhttpConnectionError(field0: final message) =>
      OxhttpConnectionException(request, message),
    rust.OxhttpError_OxhttpUnknownError(field0: final message) =>
      OxhttpUnknownException(request, message),
  };
}
