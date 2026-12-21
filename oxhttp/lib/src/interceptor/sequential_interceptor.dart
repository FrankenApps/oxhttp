import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';

/// An interceptor that queues other interceptors sequentially.
class SequentialInterceptor extends Interceptor {
  /// The interceptors, run in order.
  final List<Interceptor> interceptors;

  /// Creates an interceptor running [interceptors] in order.
  SequentialInterceptor({required this.interceptors});

  /// Runs [Interceptor.beforeRequest] of each interceptor until one stops or resolves.
  @override
  Future<InterceptorResult<HttpRequest>> beforeRequest(
    HttpRequest request,
  ) async {
    HttpRequest tempRequest = request;
    for (final interceptor in interceptors) {
      final result = await interceptor.beforeRequest(tempRequest);
      switch (result) {
        case InterceptorNextResult<HttpRequest>():
          tempRequest = result.value ?? tempRequest;
        case InterceptorStopResult<HttpRequest>():
          return Interceptor.stop(result.value ?? tempRequest);
        case InterceptorResolveResult<HttpRequest>():
          return result;
      }
    }
    return Interceptor.next(tempRequest);
  }

  /// Runs [Interceptor.afterResponse] of each interceptor until one stops or resolves.
  @override
  Future<InterceptorResult<HttpResponse>> afterResponse(
    HttpResponse response,
  ) async {
    HttpResponse tempResponse = response;
    for (final interceptor in interceptors) {
      final result = await interceptor.afterResponse(tempResponse);
      switch (result) {
        case InterceptorNextResult<HttpResponse>():
          tempResponse = result.value ?? tempResponse;
        case InterceptorStopResult<HttpResponse>():
          return Interceptor.stop(result.value ?? tempResponse);
        case InterceptorResolveResult<HttpResponse>():
          return result;
      }
    }
    return Interceptor.next(tempResponse);
  }

  /// Runs [Interceptor.onError] of each interceptor until one stops or resolves.
  @override
  Future<InterceptorResult<OxhttpException>> onError(
    OxhttpException exception,
  ) async {
    OxhttpException tempException = exception;
    for (final interceptor in interceptors) {
      final result = await interceptor.onError(tempException);
      switch (result) {
        case InterceptorNextResult<OxhttpException>():
          tempException = result.value ?? tempException;
        case InterceptorStopResult<OxhttpException>():
          return Interceptor.stop(result.value ?? tempException);
        case InterceptorResolveResult<OxhttpException>():
          return result;
      }
    }
    return Interceptor.next(tempException);
  }
}
