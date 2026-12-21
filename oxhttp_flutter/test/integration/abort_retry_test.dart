import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp/src/rust/frb_generated.dart';

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  setUpAll(() async {
    mockApi = MockRustLibApi.createAndRegister();

    RustLib.initMock(api: mockApi);
  });

  test('Should cancel request with same abort trigger during retry', () async {
    bool receivedCancelRequest = false;
    mockApi.mockCancelRequest(
      onAnswer: (cancelRef) {
        receivedCancelRequest = true;
      },
    );

    int called = 0;
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      delay: const Duration(milliseconds: 100),
      onAnswer: (_) {
        called++;
        if (called == 1) {
          throw fakeOxHttpError('Error 123');
        }
        if (receivedCancelRequest) {
          throw fakeCancelError();
        }
      },
    );

    final abort = Completer<void>();
    int retryCount = 0;
    final responseFuture = OxHttp.post(
      'https://example.com',
      abortTrigger: abort.future,
      interceptors: [
        RetryInterceptor(
          beforeRetry: (attempt, request, response, exception) async {
            retryCount++;
            return null;
          },
        ),
      ],
    );

    await Future.delayed(const Duration(milliseconds: 50));

    expect(retryCount, 0);

    await Future.delayed(const Duration(milliseconds: 150));

    expect(called, 1);
    expect(retryCount, 1);

    abort.complete();
    await Future<void>.delayed(Duration.zero);
    expect(receivedCancelRequest, true);

    Object? exception;
    try {
      await responseFuture;
    } catch (e) {
      exception = e;
    }

    expect(exception, isA<OxHttpCancelException>());
  });

  test('Should cancel request with same abort trigger before retry', () async {
    bool receivedCancelRequest = false;
    mockApi.mockCancelRequest(
      onAnswer: (cancelRef) {
        receivedCancelRequest = true;
      },
    );

    int called = 0;
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      delay: const Duration(milliseconds: 100),
      onAnswer: (_) {
        called++;
        if (called == 1) {
          throw fakeOxHttpError('Error 123');
        }
        if (receivedCancelRequest) {
          throw fakeCancelError();
        }
      },
    );

    final abort = Completer<void>();
    int retryCount = 0;
    final responseFuture = OxHttp.post(
      'https://example.com',
      abortTrigger: abort.future,
      interceptors: [
        RetryInterceptor(
          beforeRetry: (attempt, request, response, exception) async {
            retryCount++;
            return null;
          },
        ),
      ],
    );

    await Future.delayed(const Duration(milliseconds: 50));

    expect(retryCount, 0);
    expect(called, 0);

    abort.complete();
    await Future<void>.delayed(Duration.zero);
    expect(receivedCancelRequest, true);

    Object? exception;
    try {
      await responseFuture;
    } catch (e) {
      exception = e;
    }

    expect(exception, isA<OxHttpCancelException>());
  });

  test('Should do nothing with same abort trigger after retry', () async {
    bool receivedCancelRequest = false;
    mockApi.mockCancelRequest(
      onAnswer: (cancelRef) {
        receivedCancelRequest = true;
      },
    );

    int called = 0;
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      delay: const Duration(milliseconds: 100),
      onAnswer: (_) {
        called++;
        if (called == 1) {
          throw fakeOxHttpError('Error 123');
        }
        if (receivedCancelRequest) {
          throw fakeCancelError();
        }
      },
    );

    final abort = Completer<void>();
    int retryCount = 0;
    final responseFuture = OxHttp.post(
      'https://example.com',
      abortTrigger: abort.future,
      interceptors: [
        RetryInterceptor(
          beforeRetry: (attempt, request, response, exception) async {
            retryCount++;
            return null;
          },
        ),
      ],
    );

    await Future.delayed(const Duration(milliseconds: 50));

    expect(retryCount, 0);

    await Future.delayed(const Duration(milliseconds: 150));

    expect(called, 1);
    expect(retryCount, 1);

    await Future.delayed(const Duration(milliseconds: 250));

    expect(called, 2);
    expect(retryCount, 1);

    abort.complete();
    await Future<void>.delayed(Duration.zero);
    expect(receivedCancelRequest, true);

    HttpTextResponse? response;
    Object? exception;
    try {
      response = await responseFuture;
    } catch (e) {
      exception = e;
    }

    expect(
      response,
      isA<HttpTextResponse>().having((r) => r.body, 'body', 'Hello, world!'),
    );
    expect(exception, null);
  });
  test('Should cancel retry during its delay', () async {
    int called = 0;
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      delay: const Duration(milliseconds: 100),
      onAnswer: (_) {
        called++;
        throw fakeOxHttpError('Error 123');
      },
    );

    final abort = Completer<void>();
    int retryCount = 0;
    final responseFuture = OxHttp.post(
      'https://example.com',
      abortTrigger: abort.future,
      interceptors: [
        RetryInterceptor(
          delay: (_) => const Duration(seconds: 30),
          beforeRetry: (attempt, request, response, exception) async {
            retryCount++;
            return null;
          },
        ),
      ],
    );

    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(called, 1);
    abort.complete();

    await expectLater(
      responseFuture.timeout(const Duration(seconds: 1)),
      throwsA(isA<OxHttpCancelException>()),
    );
    expect(called, 1);
    expect(retryCount, 0);
  });
}
