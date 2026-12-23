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
}
