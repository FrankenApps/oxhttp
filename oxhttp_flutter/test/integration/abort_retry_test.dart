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
    final requests = PendingRequests();
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      waitFor: requests.add,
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

    final first = await requests.next();
    expect(retryCount, 0);
    first.complete();

    final retry = await requests.next();
    expect(called, 1);
    expect(retryCount, 1);

    abort.complete();
    await Future<void>.delayed(Duration.zero);
    expect(receivedCancelRequest, true);
    retry.complete();

    await expectLater(responseFuture, throwsA(isA<OxHttpCancelException>()));
  });

  test('Should cancel request with same abort trigger before retry', () async {
    bool receivedCancelRequest = false;
    mockApi.mockCancelRequest(
      onAnswer: (cancelRef) {
        receivedCancelRequest = true;
      },
    );

    int called = 0;
    final requests = PendingRequests();
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      waitFor: requests.add,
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

    final first = await requests.next();
    expect(retryCount, 0);
    expect(called, 0);

    abort.complete();
    await Future<void>.delayed(Duration.zero);
    expect(receivedCancelRequest, true);
    first.complete();
    // The mock fails with another error first, so only the retry is cancelled.
    (await requests.next()).complete();

    await expectLater(responseFuture, throwsA(isA<OxHttpCancelException>()));
  });

  test('Should do nothing with same abort trigger after retry', () async {
    bool receivedCancelRequest = false;
    mockApi.mockCancelRequest(
      onAnswer: (cancelRef) {
        receivedCancelRequest = true;
      },
    );

    int called = 0;
    final requests = PendingRequests();
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      waitFor: requests.add,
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

    final first = await requests.next();
    expect(retryCount, 0);
    first.complete();

    final retry = await requests.next();
    expect(called, 1);
    expect(retryCount, 1);
    retry.complete();

    final response = await responseFuture;
    expect(called, 2);
    expect(retryCount, 1);

    abort.complete();
    await Future<void>.delayed(Duration.zero);
    expect(receivedCancelRequest, true);
    expect(response.body, 'Hello, world!');
  });
  test('Should cancel retry during its delay', () async {
    int called = 0;
    final requests = PendingRequests();
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      waitFor: requests.add,
      onAnswer: (_) {
        called++;
        throw fakeOxHttpError('Error 123');
      },
    );

    final abort = Completer<void>();
    final delayStarted = Completer<void>();
    int retryCount = 0;
    final responseFuture = OxHttp.post(
      'https://example.com',
      abortTrigger: abort.future,
      interceptors: [
        RetryInterceptor(
          delay: (_) {
            delayStarted.complete();
            // Longer than the test timeout: only the abort can end it.
            return const Duration(hours: 1);
          },
          beforeRetry: (attempt, request, response, exception) async {
            retryCount++;
            return null;
          },
        ),
      ],
    );

    (await requests.next()).complete();
    await delayStarted.future;
    expect(called, 1);
    abort.complete();

    await expectLater(responseFuture, throwsA(isA<OxHttpCancelException>()));
    expect(called, 1);
    expect(retryCount, 0);
  });
}
