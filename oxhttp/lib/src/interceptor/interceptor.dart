import 'package:meta/meta.dart';
import 'package:oxhttp/src/interceptor/sequential_interceptor.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';

/// An interceptor that can be used
/// to modify requests / responses, handle errors, observe requests, etc.
///
/// Any exceptions thrown in an interceptor that is not a [OxhttpException]
/// will be caught and wrapped in a [OxhttpInterceptorException].
/// To increase type safety, it is recommended to
/// throw a (custom) subclass of [OxhttpException].
class Interceptor {
  /// Called before the request is sent.
  Future<InterceptorResult<HttpRequest>> beforeRequest(
    HttpRequest request,
  ) async {
    return next();
  }

  /// Called before the response is returned.
  Future<InterceptorResult<HttpResponse>> afterResponse(
    HttpResponse response,
  ) async {
    return next();
  }

  /// Called when an exception is thrown.
  Future<InterceptorResult<OxhttpException>> onError(
    OxhttpException exception,
  ) async {
    return next();
  }

  /// Continues to the next interceptor.
  /// If no value is provided, the current value is returned (no changes).
  static InterceptorResult<T> next<T>([T? value]) =>
      InterceptorNextResult(value);

  /// Stops the interceptor chain.
  /// If no value is provided, the current value is returned (no changes).
  static InterceptorResult<T> stop<T>([T? value]) =>
      InterceptorStopResult(value);

  /// Stops the interceptor chain and resolve the request with a response.
  static InterceptorResult<T> resolve<T>(HttpResponse response) =>
      InterceptorResolveResult(response);
}

/// An interceptor where you can specify the behavior
/// in the constructor without creating a new class.
class SimpleInterceptor extends Interceptor {
  /// The callback of [beforeRequest].
  final Future<InterceptorResult<HttpRequest>> Function(HttpRequest request)?
  _beforeRequest;

  /// The callback of [afterResponse].
  final Future<InterceptorResult<HttpResponse>> Function(HttpResponse response)?
  _afterResponse;

  /// The callback of [onError].
  final Future<InterceptorResult<OxhttpException>> Function(
    OxhttpException exception,
  )?
  _onError;

  /// Creates an interceptor from callbacks; omitted ones continue unchanged.
  SimpleInterceptor({
    Future<InterceptorResult<HttpRequest>> Function(HttpRequest request)?
    beforeRequest,
    Future<InterceptorResult<HttpResponse>> Function(HttpResponse response)?
    afterResponse,
    Future<InterceptorResult<OxhttpException>> Function(
      OxhttpException exception,
    )?
    onError,
  }) // `this._onError` parameters need Dart 3.14; Dart 3.13 is still supported.
    // ignore: prefer_initializing_formals
    : _beforeRequest = beforeRequest,
       // ignore: prefer_initializing_formals
       _afterResponse = afterResponse,
       // ignore: prefer_initializing_formals
       _onError = onError;

  @override
  Future<InterceptorResult<HttpRequest>> beforeRequest(
    HttpRequest request,
  ) async {
    return await _beforeRequest?.call(request) ?? Interceptor.next(request);
  }

  @override
  Future<InterceptorResult<HttpResponse>> afterResponse(
    HttpResponse response,
  ) async {
    return await _afterResponse?.call(response) ?? Interceptor.next(response);
  }

  @override
  Future<InterceptorResult<OxhttpException>> onError(
    OxhttpException exception,
  ) async {
    return await _onError?.call(exception) ?? Interceptor.next(exception);
  }
}

/// Creates a new [Interceptor] from a list of interceptors.
/// Returns null if the list is empty.
/// Returns the interceptor if the list has only one element.
@internal
Interceptor? parseInterceptorList(List<Interceptor>? interceptors) {
  return switch (interceptors) {
    null => null,
    [] => null,
    _ when interceptors.length == 1 => interceptors[0],
    _ => SequentialInterceptor(interceptors: interceptors),
  };
}

/// The outcome of an interceptor step.
sealed class InterceptorResult<T> {
  /// The actual return value of an interceptor step.
  /// If null, no changes are made.
  final T? value;

  /// Base constructor for the result variants.
  const InterceptorResult(this.value);
}

/// Continues to the next interceptor.
/// If no value is provided, the current value is returned (no changes).
class InterceptorNextResult<T> extends InterceptorResult<T> {
  /// Continues with [value], or the current value if null.
  InterceptorNextResult(super.value);
}

/// Stops the interceptor chain.
/// If no value is provided, the current value is returned (no changes).
class InterceptorStopResult<T> extends InterceptorResult<T> {
  /// Stops with [value], or the current value if null.
  InterceptorStopResult(super.value);
}

/// Stops the interceptor chain and resolve the request with a response.
class InterceptorResolveResult<T> extends InterceptorResult<T> {
  /// The response returned to the caller.
  final HttpResponse response;

  /// Resolves the request with [response].
  InterceptorResolveResult(this.response) : super(null);
}
