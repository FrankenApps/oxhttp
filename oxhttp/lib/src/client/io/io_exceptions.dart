import 'dart:io';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/model/exception.dart';

/// Returns the exception that the `dart:io` adapter throws in place of [exception]: the
/// same one, which also implements the type that `HttpClient` throws.
///
/// Those that `HttpClient` has no counterpart for, e.g. of interceptors, are unchanged.
@internal
OxHttpException toIoException(OxHttpException exception) => switch (exception) {
  OxHttpConnectionException(wasConnected: false) => OxHttpIoConnectException(
    exception,
  ),
  OxHttpConnectionException() => OxHttpIoConnectionLostException(exception),
  OxHttpTimeoutException() => OxHttpIoTimeoutException(exception),
  OxHttpInvalidCertificateException() => OxHttpIoHandshakeException(exception),
  OxHttpRedirectException() => OxHttpIoRedirectException(exception),
  OxHttpCancelException() => OxHttpIoCancelException(exception),
  OxHttpUnknownException() => OxHttpIoUnknownException(exception),
  _ => exception,
};

/// The members of a [SocketException] that are not known.
mixin _UnknownSocket on OxHttpException implements SocketException {
  /// Always null: the error of the operating system is only part of the [message].
  @override
  OSError? get osError => null;

  /// Always null.
  @override
  InternetAddress? get address => null;

  /// Always null.
  @override
  int? get port => null;
}

/// The URL of an [HttpException].
mixin _RequestUri on OxHttpException implements HttpException {
  @override
  Uri? get uri => Uri.tryParse(request.url);
}

/// The connection could not be established.
@internal
class OxHttpIoConnectException extends OxHttpConnectionException
    with _UnknownSocket {
  /// Copies [e].
  OxHttpIoConnectException(OxHttpConnectionException e)
    : super(e.request, e.message);
}

/// The connection was lost before the response was complete.
@internal
class OxHttpIoConnectionLostException extends OxHttpConnectionException
    with _RequestUri {
  /// Copies [e].
  OxHttpIoConnectionLostException(OxHttpConnectionException e)
    : super(e.request, e.message, wasConnected: true);
}

/// A timeout of the client expired. `HttpClient` throws a [SocketException] if its
/// `connectionTimeout` does.
@internal
class OxHttpIoTimeoutException extends OxHttpTimeoutException
    with _UnknownSocket {
  /// Copies [e].
  OxHttpIoTimeoutException(OxHttpTimeoutException e) : super(e.request);

  @override
  String get message => 'HTTP request timed out';
}

/// The certificate of the server was rejected.
@internal
class OxHttpIoHandshakeException extends OxHttpInvalidCertificateException
    implements HandshakeException {
  /// Copies [e].
  OxHttpIoHandshakeException(OxHttpInvalidCertificateException e)
    : super(request: e.request, message: e.message);

  @override
  String get type => 'HandshakeException';

  /// Always null.
  @override
  OSError? get osError => null;
}

/// There were too many redirects.
@internal
class OxHttpIoRedirectException extends OxHttpRedirectException
    implements RedirectException {
  /// Copies [e].
  OxHttpIoRedirectException(OxHttpRedirectException e)
    : super(e.request, e.redirects);

  @override
  String get message => 'Redirect limit exceeded';

  @override
  Uri? get uri => redirects.lastOrNull?.location;
}

/// The request was aborted.
@internal
class OxHttpIoCancelException extends OxHttpCancelException with _RequestUri {
  /// Copies [e].
  OxHttpIoCancelException(OxHttpCancelException e) : super(e.request);

  @override
  String get message => 'Request has been aborted';
}

/// The request failed for any other reason, e.g. an invalid response.
@internal
class OxHttpIoUnknownException extends OxHttpUnknownException with _RequestUri {
  /// Copies [e].
  OxHttpIoUnknownException(OxHttpUnknownException e)
    : super(e.request, e.message);
}
