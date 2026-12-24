import 'dart:async';
import 'dart:io' show HttpDate;
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/model/settings.dart';

/// Decides from the response or the exception whether to retry.
typedef RetryCondition = bool Function(HttpResponse?, OxHttpException?);

/// Returns the delay before the retry with the given zero-based attempt.
typedef RetryDelay = Duration Function(int);

/// Called before a retry; may return a replacement request.
typedef BeforeRetry = Future<HttpRequest?> Function(
  int attempt,
  HttpRequest request,
  HttpResponse? response,
  OxHttpException? exception,
);

/// An interceptor that retries requests if they fail.
///
/// By default, every failed request is retried, whatever its method and status code:
/// a `POST` may be processed twice by the server, and errors that a retry cannot fix,
/// such as 400, are retried too. Set `shouldRetry` to restrict it. Cancelled requests
/// are never retried.
///
/// If the retries fail as well, the request ends with the exception or response of the
/// last one.
///
/// Retries share the [HttpRequest.abortTrigger] of the original request: once it
/// completes, the running retry is cancelled and a pending delay ends early, both
/// with an [OxHttpCancelException].
class RetryInterceptor extends Interceptor {
  /// The [HttpRequest.additionalData] key marking a retried request.
  static const key = 'oxhttp_retry';

  /// The maximum number of retries after the first attempt.
  final int maxRetries;

  /// The condition used by [shouldRetry].
  final RetryCondition shouldRetryFunc;

  /// The delay used by [getDelay].
  final RetryDelay delayFunc;

  /// The callback used by [beforeRetry].
  final BeforeRetry? beforeRetryFunc;

  /// The longest wait a server may ask for with a `Retry-After` header.
  ///
  /// If set, a retry waits as long as the server asks for, or for [getDelay] if that is
  /// longer. If the server asks for more than this, the request is not retried and ends
  /// with the response or exception at hand. If null, the header is ignored.
  final Duration? maxRetryAfter;

  /// Creates an interceptor that retries once, without delay, unless configured
  /// otherwise.
  ///
  /// The default [shouldRetry] accepts every exception. This includes every 4xx and
  /// 5xx status, unless [ClientSettings.throwOnStatusCode] is false: then only a 5xx
  /// status is retried.
  RetryInterceptor({
    this.maxRetries = 1,
    RetryCondition? shouldRetry,
    RetryDelay? delay,
    BeforeRetry? beforeRetry,
    this.maxRetryAfter,
  }) : shouldRetryFunc = shouldRetry ?? _defaultRetryCondition,
       delayFunc = delay ?? _defaultDelay,
       beforeRetryFunc = beforeRetry;

  /// Returns a delay that starts at [initial] and doubles with every retry up to [max].
  ///
  /// The actual delay is random, between half of this value and the full value, so that
  /// many clients do not retry at the same time after a failure of the server.
  static RetryDelay exponentialDelay({
    Duration initial = const Duration(milliseconds: 500),
    Duration max = const Duration(seconds: 30),
  }) {
    final random = Random();
    return (attempt) {
      var delay = initial;
      for (var i = 0; i < attempt && delay < max; i++) {
        delay *= 2;
      }
      if (delay > max) {
        delay = max;
      }
      return delay * (0.5 + random.nextDouble() / 2);
    };
  }

  /// Passes the request on unchanged.
  @override
  @nonVirtual
  Future<InterceptorResult<HttpRequest>> beforeRequest(HttpRequest request) {
    return super.beforeRequest(request);
  }

  /// Retries if [shouldRetry] accepts the response, unless it is a retry itself.
  @override
  @nonVirtual
  Future<InterceptorResult<HttpResponse>> afterResponse(
    HttpResponse response,
  ) async {
    final isRetry = response.request.additionalData[key] ?? false;
    if (isRetry) {
      // Don't start a retry loop if we're already retrying.
      return Interceptor.next();
    }

    if (!shouldRetry(response, null)) {
      return Interceptor.next();
    }

    return _retry(response, null);
  }

  /// Retries if [shouldRetry] accepts the exception, unless it is a retry itself or
  /// the request was cancelled.
  @override
  @nonVirtual
  Future<InterceptorResult<OxHttpException>> onError(
    OxHttpException exception,
  ) async {
    final isRetry = exception.request.additionalData[key] ?? false;
    if (isRetry) {
      // Don't start a retry loop if we're already retrying.
      return Interceptor.next();
    }

    if (exception is OxHttpCancelException || !shouldRetry(null, exception)) {
      return Interceptor.next();
    }

    return await _retry(null, exception);
  }

  /// Whether to retry the request.
  /// Override this method to customize the retry logic.
  bool shouldRetry(HttpResponse? response, OxHttpException? exception) {
    return shouldRetryFunc(response, exception);
  }

  /// The delay between retries (including the delay before the initial retry).
  /// Override this method to customize the delay.
  Duration getDelay(int attempt) {
    return delayFunc(attempt);
  }

  /// Called before each retry.
  /// May return a new request to be used for the current retry and
  /// all subsequent retries.
  Future<HttpRequest?> beforeRetry(
    int attempt,
    HttpRequest request,
    HttpResponse? response,
    OxHttpException? exception,
  ) async {
    if (beforeRetryFunc != null) {
      return await beforeRetryFunc!.call(attempt, request, response, exception);
    }
    return null;
  }

  /// Retries up to [maxRetries] times with the original abort trigger, as long as
  /// [shouldRetry] accepts the result and the server does not ask for a longer wait than
  /// [maxRetryAfter]. Then resolves with the last response or throws the last exception;
  /// continues unchanged if there was no retry.
  Future<InterceptorResult<T>> _retry<T>(
    HttpResponse? response,
    OxHttpException? exception,
  ) async {
    assert(response != null || exception != null);
    if (maxRetries <= 0) {
      return Interceptor.next();
    }

    HttpRequest request = response?.request ?? exception!.request;
    StackTrace? stackTrace;
    final abortTrigger = request.abortTrigger;
    final aborted = abortTrigger?.then((_) => true, onError: (_) => true);

    for (var i = 0; i < maxRetries; i++) {
      var delay = getDelay(i);
      if (maxRetryAfter case final maxRetryAfter?) {
        final retryAfter = _retryAfter(response, exception);
        if (retryAfter > maxRetryAfter) {
          request.settings?.logger?.info(
            'Not retrying ${request.method.value} ${request.url}: '
            'the server asks to wait for $retryAfter',
          );
          if (i == 0) {
            return Interceptor.next();
          }
          break;
        }
        if (retryAfter > delay) {
          delay = retryAfter;
        }
      }
      if (delay != Duration.zero && await _waitUnlessAborted(delay, aborted)) {
        throw OxHttpCancelException(request);
      }

      request.settings?.logger?.info(
        'Retrying ${request.method.value} ${request.url} '
        '(${i + 1} of $maxRetries) after ${response?.statusCode ?? exception}',
      );

      final beforeRetryResult = await beforeRetry(
        i,
        request,
        response,
        exception,
      );

      request = (beforeRetryResult ?? request).copyWith(
        abortTrigger: abortTrigger,
      );
      request.additionalData[key] = true;

      try {
        response = null;
        exception = null;
        response = await request.send();
      } on OxHttpException catch (e, st) {
        if (e is OxHttpCancelException) {
          rethrow;
        }
        exception = e;
        stackTrace = st;
      }

      if (!shouldRetry(response, exception)) {
        break;
      }
    }

    // The other interceptors have already processed the result of the retry.
    if (response != null) {
      return Interceptor.resolve(response);
    }
    Error.throwWithStackTrace(exception!, stackTrace!);
  }
}

/// Returns how long the server asks to wait with a `Retry-After` header, or zero without
/// a valid one.
Duration _retryAfter(HttpResponse? response, OxHttpException? exception) {
  final headers = switch (exception) {
    OxHttpStatusCodeException e => e.headers,
    _ => response?.headers ?? const [],
  };
  final value = _headerValue(headers, 'retry-after');
  if (value == null) {
    return Duration.zero;
  }

  if (RegExp(r'^\d+$').hasMatch(value)) {
    // Larger values would overflow a [Duration].
    const maxSeconds = 1 << 32;
    return Duration(
      seconds: min(int.tryParse(value) ?? maxSeconds, maxSeconds),
    );
  }

  final date = _tryParseDate(value);
  if (date == null) {
    return Duration.zero;
  }
  // The clocks of the server and of this device may differ.
  final now =
      _tryParseDate(_headerValue(headers, 'date') ?? '') ?? DateTime.now();
  final wait = date.difference(now);
  return wait.isNegative ? Duration.zero : wait;
}

/// Returns the first value of the header with the lowercase [name].
String? _headerValue(List<(String, String)> headers, String name) {
  for (final (key, value) in headers) {
    if (key.toLowerCase() == name) {
      return value.trim();
    }
  }
  return null;
}

/// Parses an HTTP date; returns null if it is invalid.
DateTime? _tryParseDate(String value) {
  try {
    return HttpDate.parse(value);
  } on Exception {
    return null;
  }
}

/// Waits for [delay] and returns false, or returns true as soon as [aborted]
/// completes first.
Future<bool> _waitUnlessAborted(Duration delay, Future<bool>? aborted) {
  if (aborted == null) {
    return Future.delayed(delay, () => false);
  }
  final completer = Completer<bool>();
  final timer = Timer(delay, () {
    if (!completer.isCompleted) {
      completer.complete(false);
    }
  });
  aborted.then((_) {
    timer.cancel();
    if (!completer.isCompleted) {
      completer.complete(true);
    }
  });
  return completer.future;
}

/// Retries on a 5xx status or any exception, which includes a 4xx status if
/// [ClientSettings.throwOnStatusCode] is set.
final RetryCondition _defaultRetryCondition = ((response, exception) {
  if (response != null) {
    return response.statusCode >= 500;
  }

  return exception != null;
});

/// Retries without delay.
final RetryDelay _defaultDelay = ((attempt) => Duration.zero);
