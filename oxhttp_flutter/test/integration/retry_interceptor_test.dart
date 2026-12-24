import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp/src/rust/api/error.dart' as rust_error;
import 'package:oxhttp/src/rust/api/http.dart' as rust_http;
import 'package:oxhttp/src/rust/frb_generated.dart';

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  setUpAll(() async {
    mockApi = MockRustLibApi.createAndRegister();

    RustLib.initMock(api: mockApi);
  });

  test('Should retry once', () async {
    int requestCount = 0;
    mockApi.mockCustomResponse(
      body: 'Retried!',
      onAnswer: (_) {
        requestCount++;
        if (requestCount == 1) {
          throw const rust_error.OxHttpError_OxHttpUnknownError('Failed 123');
        }
      },
    );

    OxHttpException? exceptionInBeforeRetry;
    final response = await OxHttp.post(
      'https://example.com',
      interceptors: [
        RetryInterceptor(
          beforeRetry: (attempt, request, response, exception) async {
            exceptionInBeforeRetry = exception;
            return null;
          },
        ),
      ],
    );

    expect(response.body, 'Retried!');
    expect(requestCount, 2);
    expect(
      (exceptionInBeforeRetry as OxHttpUnknownException).message,
      'Failed 123',
    );
  });

  test('Should call next interceptor after successful retry', () async {
    int requestCount = 0;
    mockApi.mockCustomResponse(
      body: 'Retried!',
      onAnswer: (_) {
        requestCount++;
        if (requestCount == 1) {
          throw const rust_error.OxHttpError_OxHttpUnknownError('Failed 222');
        }
      },
    );

    OxHttpException? exceptionInBeforeRetry;
    int secondInterceptorCalled = 0;
    final response = await OxHttp.post(
      'https://example.com',
      interceptors: [
        RetryInterceptor(
          beforeRetry: (attempt, request, response, exception) async {
            exceptionInBeforeRetry = exception;
            return null;
          },
        ),
        SimpleInterceptor(
          afterResponse: (response) async {
            secondInterceptorCalled++;
            return Interceptor.next();
          },
        ),
      ],
    );

    expect(response.body, 'Retried!');
    expect(requestCount, 2);
    expect(
      (exceptionInBeforeRetry as OxHttpUnknownException).message,
      'Failed 222',
    );
    expect(secondInterceptorCalled, 1);
  });

  test('Should fail after retrying once and it also fails', () async {
    int requestCount = 0;
    mockApi.mockCustomResponse(
      body: 'Retried!',
      onAnswer: (_) {
        requestCount++;
        if (requestCount <= 2) {
          throw const rust_error.OxHttpError_OxHttpUnknownError('Failed 111');
        }
      },
    );

    OxHttpException? exceptionInBeforeRetry;
    Object? exceptionInCatch;
    HttpTextResponse? response;
    try {
      response = await OxHttp.post(
        'https://example.com',
        interceptors: [
          RetryInterceptor(
            beforeRetry: (attempt, request, response, exception) async {
              exceptionInBeforeRetry = exception;
              return null;
            },
          ),
        ],
      );
    } catch (e) {
      exceptionInCatch = e;
    }

    expect(response, null);
    expect(requestCount, 2);
    expect(
      (exceptionInBeforeRetry as OxHttpUnknownException).message,
      'Failed 111',
    );
    expect(
      (exceptionInCatch as OxHttpUnknownException).message,
      'Failed 111',
    );
  });

  test('Should retry twice', () async {
    int requestCount = 0;
    mockApi.mockCustomResponse(
      body: 'Retried!',
      onAnswer: (_) {
        requestCount++;
        if (requestCount <= 2) {
          throw const rust_error.OxHttpError_OxHttpUnknownError('Failed 456');
        }
      },
    );

    OxHttpException? exceptionInBeforeRetry;
    final response = await OxHttp.post(
      'https://example.com',
      interceptors: [
        RetryInterceptor(
          maxRetries: 2,
          beforeRetry: (attempt, request, response, exception) async {
            exceptionInBeforeRetry = exception;
            return null;
          },
        ),
      ],
    );

    expect(response.body, 'Retried!');
    expect(requestCount, 3);
    expect(
      (exceptionInBeforeRetry as OxHttpUnknownException).message,
      'Failed 456',
    );
  });

  test('Should respect shouldRetry condition', () async {
    int requestCount = 0;
    mockApi.mockCustomResponse(
      body: 'Retried!',
      onAnswer: (_) {
        requestCount++;
        if (requestCount <= 3) {
          final statusCode = switch (requestCount) {
            1 => 400,
            2 => 401,
            3 => 403,
            _ => 999, // not reached
          };
          throw rust_error.OxHttpError_OxHttpStatusCodeError(
            statusCode,
            [],
            const rust_http.HttpResponseBody_Text(''),
          );
        }
      },
    );

    final observedExceptionsInInterceptor = <OxHttpStatusCodeException>[];

    final retry = RetryInterceptor(
      maxRetries: 99,
      shouldRetry: (response, exception) {
        if (exception is OxHttpStatusCodeException) {
          observedExceptionsInInterceptor.add(exception);
          return exception.statusCode == 403;
        }

        return false;
      },
    );

    Object? exceptionInCatch;
    HttpTextResponse? res;

    try {
      res = await OxHttp.post('https://example.com', interceptors: [retry]);
    } catch (e) {
      exceptionInCatch = e;
    }

    expect(res?.body, null);
    expect(requestCount, 1);
    expect(
      (exceptionInCatch as OxHttpStatusCodeException).statusCode,
      400,
    );

    try {
      res = await OxHttp.post('https://example.com', interceptors: [retry]);
    } catch (e) {
      exceptionInCatch = e;
    }

    expect(res?.body, null);
    expect(requestCount, 2);
    expect(
      exceptionInCatch,
      isA<OxHttpStatusCodeException>().having(
        (e) => e.statusCode,
        'statusCode',
        401,
      ),
    );

    exceptionInCatch = null;

    try {
      res = await OxHttp.post('https://example.com', interceptors: [retry]);
    } catch (e) {
      exceptionInCatch = e;
    }

    expect(res?.body, 'Retried!');
    expect(requestCount, 4);
    expect(exceptionInCatch, null);
    expect(
      observedExceptionsInInterceptor.map((e) => e.statusCode),
      [400, 401, 403],
    );
  });

  group('result of failed retries', () {
    /// The status codes of the attempts; a negative one is a connection error.
    late List<int> attempts;

    /// The number of requests sent.
    late int sent;

    setUp(() => sent = 0);

    /// Answers with [attempts] one after the other, throwing status codes from 400 if
    /// [throwing].
    void answer({bool throwing = true}) {
      if (throwing) {
        mockApi.mockCustomResponse(
          body: '',
          onAnswer: (_) {
            final status = attempts[sent++];
            if (status < 0) {
              throw const rust_error.OxHttpError_OxHttpConnectionError('down');
            }
            if (status >= 400) {
              throw rust_error.OxHttpError_OxHttpStatusCodeError(
                status,
                [],
                const rust_http.HttpResponseBody_Text(''),
              );
            }
          },
        );
        return;
      }
      void next() {
        if (sent < attempts.length) {
          mockApi.mockCustomResponse(
            body: '',
            statusCode: attempts[sent],
            onAnswer: (_) {
              sent++;
              next();
            },
          );
        }
      }

      next();
    }

    /// Matches an [OxHttpStatusCodeException] with [statusCode].
    Matcher throwsStatus(int statusCode) => throwsA(
      isA<OxHttpStatusCodeException>().having(
        (e) => e.statusCode,
        'statusCode',
        statusCode,
      ),
    );

    test('Should throw the exception of the last retry', () async {
      attempts = [503, 502, 500];
      answer();

      await expectLater(
        OxHttp.get(
          'https://example.com',
          interceptors: [RetryInterceptor(maxRetries: 2)],
        ),
        throwsStatus(500),
      );
      expect(sent, 3);
    });

    test('Should throw the exception that ends the retries', () async {
      attempts = [503, 404];
      answer();

      await expectLater(
        OxHttp.get(
          'https://example.com',
          interceptors: [
            RetryInterceptor(
              maxRetries: 5,
              shouldRetry: (response, exception) =>
                  exception is OxHttpStatusCodeException &&
                  exception.statusCode >= 500,
            ),
          ],
        ),
        throwsStatus(404),
      );
      expect(sent, 2);
    });

    test('Should return the response of the last retry', () async {
      attempts = [503, 500];
      answer(throwing: false);

      final response = await OxHttp.get(
        'https://example.com',
        interceptors: [RetryInterceptor()],
      );

      expect(response.statusCode, 500);
      expect(sent, 2);
    });

    test('Should retry a POST rejected with 400 by default', () async {
      attempts = [400, 200];
      answer();

      final response = await OxHttp.post(
        'https://example.com',
        interceptors: [RetryInterceptor()],
      );

      expect(response.statusCode, 200);
      expect(sent, 2);
    });

    test('Should not retry a cancelled request', () async {
      sent = 0;
      mockApi.mockCustomResponse(
        onAnswer: (_) {
          sent++;
          throw fakeCancelError();
        },
      );

      await expectLater(
        OxHttp.get(
          'https://example.com',
          interceptors: [RetryInterceptor()],
        ),
        throwsA(isA<OxHttpCancelException>()),
      );
      expect(sent, 1);
    });

    test(
      'Should pass only the last failure to a following interceptor',
      () async {
        attempts = [503, -1];
        answer();
        final observed = <OxHttpException>[];

        await expectLater(
          OxHttp.get(
            'https://example.com',
            interceptors: [
              RetryInterceptor(),
              SimpleInterceptor(
                onError: (exception) async {
                  observed.add(exception);
                  return Interceptor.next();
                },
              ),
            ],
          ),
          throwsA(isA<OxHttpConnectionException>()),
        );
        expect(observed, [isA<OxHttpConnectionException>()]);
      },
    );
  });

  group('exponentialDelay', () {
    test('Should double up to the maximum', () {
      final delay = RetryInterceptor.exponentialDelay(
        initial: const Duration(seconds: 1),
        max: const Duration(seconds: 5),
      );

      for (final (attempt, seconds) in [
        (0, 1),
        (1, 2),
        (2, 4),
        (3, 5),
        (1000, 5),
      ]) {
        final full = Duration(seconds: seconds);
        for (var i = 0; i < 100; i++) {
          expect(
            delay(attempt),
            allOf(greaterThanOrEqualTo(full ~/ 2), lessThanOrEqualTo(full)),
          );
        }
      }
    });

    test('Should vary', () {
      final delay = RetryInterceptor.exponentialDelay();
      expect({
        for (var i = 0; i < 20; i++) delay(0),
      }, hasLength(greaterThan(1)));
    });
  });

  group('maxRetryAfter', () {
    const url = 'https://example.com';
    const date = 'Wed, 21 Oct 2026 07:28:00 GMT';
    const minuteLater = 'Wed, 21 Oct 2026 07:29:00 GMT';

    /// Sends a request that fails with 503 and [headers] until it has been retried
    /// [failures] - 1 times. Returns the waits before the retries, which are skipped, and
    /// the final status code.
    Future<(List<Duration>, int)> run(
      List<(String, String)> headers,
      RetryInterceptor interceptor, {
      int failures = 1,
      bool throwing = true,
    }) async {
      var sent = 0;
      void answer() {
        final failing = sent < failures;
        mockApi.mockCustomResponse(
          body: '',
          statusCode: failing ? 503 : 200,
          headers: failing ? headers : null,
          onAnswer: (_) {
            sent++;
            answer();
            if (failing && throwing) {
              throw rust_error.OxHttpError_OxHttpStatusCodeError(
                503,
                headers,
                const rust_http.HttpResponseBody_Text(''),
              );
            }
          },
        );
      }

      answer();
      final waits = <Duration>[];
      final statusCode = await runZoned(
        () async {
          try {
            final response = await OxHttp.get(url, interceptors: [interceptor]);
            return response.statusCode;
          } on OxHttpStatusCodeException catch (e) {
            return e.statusCode;
          }
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, f) {
            if (duration > Duration.zero) {
              waits.add(duration);
            }
            return parent.createTimer(zone, Duration.zero, f);
          },
        ),
      );
      return (waits, statusCode);
    }

    for (final (name, headers, expected) in [
      ('seconds', [('Retry-After', '20')], 20),
      ('a date', [('retry-after', minuteLater), ('date', date)], 60),
    ]) {
      for (final throwing in [true, false]) {
        test(
          'Should wait for $name with throwOnStatusCode: $throwing',
          () async {
            final (waits, status) = await run(
              headers,
              RetryInterceptor(maxRetryAfter: const Duration(minutes: 1)),
              throwing: throwing,
            );
            expect(waits, [Duration(seconds: expected)]);
            expect(status, 200);
          },
        );
      }
    }

    test(
      'Should compare a date with the clock without a Date header',
      () async {
        final (waits, status) = await run(
          [
            (
              'retry-after',
              HttpDate.format(DateTime.now().add(const Duration(seconds: 30))),
            ),
          ],
          RetryInterceptor(maxRetryAfter: const Duration(minutes: 1)),
        );
        expect(waits.single.inSeconds, inInclusiveRange(15, 30));
        expect(status, 200);
      },
    );

    test('Should wait for the delay if it is longer', () async {
      final (waits, status) = await run(
        [('retry-after', '2')],
        RetryInterceptor(
          delay: (_) => const Duration(seconds: 3),
          maxRetryAfter: const Duration(minutes: 1),
        ),
      );
      expect(waits, [const Duration(seconds: 3)]);
      expect(status, 200);
    });

    for (final value in ['61', '99999999999999999999999', minuteLater]) {
      test('Should not retry if the server asks for $value', () async {
        final (waits, status) = await run(
          [
            ('retry-after', value),
            ('date', 'Wed, 21 Oct 2026 07:27:59 GMT'),
          ],
          RetryInterceptor(maxRetryAfter: const Duration(minutes: 1)),
        );
        expect(waits, isEmpty);
        expect(status, 503);
      });
    }

    test(
      'Should end with the last failure if the wait becomes too long',
      () async {
        var retries = 0;
        final (waits, status) = await run(
          [('retry-after', '20')],
          _ShrinkingRetryInterceptor(() => retries++),
          failures: 3,
        );
        expect(waits, [const Duration(seconds: 20)]);
        expect(retries, 1);
        expect(status, 503);
      },
    );

    for (final value in ['soon', '-5', '', date]) {
      test('Should retry at once if the header is "$value"', () async {
        final (waits, status) = await run(
          [('retry-after', value), ('date', minuteLater)],
          RetryInterceptor(maxRetryAfter: const Duration(minutes: 1)),
        );
        expect(waits, isEmpty);
        expect(status, 200);
      });
    }

    test('Should ignore the header by default', () async {
      final (waits, status) = await run(
        [('retry-after', '20')],
        RetryInterceptor(),
      );
      expect(waits, isEmpty);
      expect(status, 200);
    });

    test('Should cancel during the wait', () async {
      mockApi.mockCustomResponse(
        onAnswer: (_) =>
            throw const rust_error.OxHttpError_OxHttpStatusCodeError(
              503,
              [('retry-after', '20')],
              rust_http.HttpResponseBody_Text(''),
            ),
      );
      final watch = Stopwatch()..start();

      await expectLater(
        OxHttp.get(
          url,
          abortTrigger: Future.delayed(const Duration(milliseconds: 100)),
          interceptors: [
            RetryInterceptor(maxRetryAfter: const Duration(minutes: 1)),
          ],
        ),
        throwsA(isA<OxHttpCancelException>()),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });
  });
}

/// Accepts a wait of 30 seconds before the first retry and of 10 seconds afterwards.
class _ShrinkingRetryInterceptor extends RetryInterceptor {
  /// Called before each retry.
  final void Function() onRetry;

  var _retried = false;

  _ShrinkingRetryInterceptor(this.onRetry) : super(maxRetries: 5);

  @override
  Duration? get maxRetryAfter => Duration(seconds: _retried ? 10 : 30);

  @override
  Future<HttpRequest?> beforeRetry(
    int attempt,
    HttpRequest request,
    HttpResponse? response,
    OxHttpException? exception,
  ) async {
    _retried = true;
    onRetry();
    return null;
  }
}
