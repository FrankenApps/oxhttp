import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp/src/rust/frb_generated.dart';

import 'package:mocktail/mocktail.dart';
import 'package:oxhttp/src/rust/lib.dart' as rust_lib;

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  setUpAll(() async {
    mockApi = MockRustLibApi.createAndRegister();

    RustLib.initMock(api: mockApi);
  });

  /// Mocks a response after 100 ms that fails if a cancellation arrived before,
  /// and returns the number of cancellations received so far.
  int Function() mockCancellableResponse() {
    var cancelRequests = 0;
    mockApi.mockCancelRequest(onAnswer: (cancelRef) => cancelRequests++);
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      delay: const Duration(milliseconds: 100),
      onAnswer: (_) {
        if (cancelRequests > 0) {
          throw fakeCancelError();
        }
      },
    );
    return () => cancelRequests;
  }

  test('Should cancel request', () async {
    final cancelRequests = mockCancellableResponse();

    final abort = Completer<void>();
    final responseFuture = OxHttp.get(
      'http://localhost:8080',
      abortTrigger: abort.future,
    );

    await Future<void>.delayed(const Duration(milliseconds: 20));
    abort.complete();

    await expectLater(responseFuture, throwsA(isA<OxHttpCancelException>()));
    expect(cancelRequests(), 1);
  });

  test(
    'Should cancel request aborted right after it starts',
    () async {
      final cancelRequests = mockCancellableResponse();

      final abort = Completer<void>();
      final responseFuture = OxHttp.get(
        'http://localhost:8080',
        abortTrigger: abort.future,
      );
      abort.complete();

      await expectLater(responseFuture, throwsA(isA<OxHttpCancelException>()));
      expect(cancelRequests(), 1);
    },
  );

  test('Should cancel request whose trigger has already completed', () async {
    final cancelRequests = mockCancellableResponse();

    final abort = Completer<void>()..complete();

    await expectLater(
      OxHttp.get('http://localhost:8080', abortTrigger: abort.future),
      throwsA(isA<OxHttpCancelException>()),
    );
    expect(cancelRequests(), 1);
  });

  test('Should cancel every request sharing a trigger', () async {
    final cancelRequests = mockCancellableResponse();

    final abort = Completer<void>();
    final first = OxHttp.get(
      'http://localhost:8080/a',
      abortTrigger: abort.future,
    );
    final second = OxHttp.get(
      'http://localhost:8080/b',
      abortTrigger: abort.future,
    );

    await Future<void>.delayed(const Duration(milliseconds: 20));
    abort.complete();

    await expectLater(first, throwsA(isA<OxHttpCancelException>()));
    await expectLater(second, throwsA(isA<OxHttpCancelException>()));
    expect(cancelRequests(), 2);
  });

  test(
    'Should cancel request when the trigger completes with an error',
    () async {
      final cancelRequests = mockCancellableResponse();

      final abort = Completer<void>();
      final responseFuture = OxHttp.get(
        'http://localhost:8080',
        abortTrigger: abort.future,
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      abort.completeError(StateError('aborted'));

      await expectLater(responseFuture, throwsA(isA<OxHttpCancelException>()));
      expect(cancelRequests(), 1);
    },
  );

  test('Should not cancel request without a trigger', () async {
    final cancelRequests = mockCancellableResponse();

    final response = await OxHttp.get('http://localhost:8080');

    expect(response.body, 'Hello, world!');
    expect(cancelRequests(), 0);
  });
  test('Should pass the token it cancels to Rust', () async {
    mockCancellableResponse();
    final token = FakeCancellationToken();
    when(mockApi.crateApiHttpCreateCancelToken).thenAnswer((_) => token);
    addTearDown(
      () => when(
        mockApi.crateApiHttpCreateCancelToken,
      ).thenAnswer((_) => FakeCancellationToken()),
    );
    clearInteractions(mockApi);

    final abort = Completer<void>();
    final responseFuture = OxHttp.get(
      'http://localhost:8080',
      abortTrigger: abort.future,
    );
    abort.complete();
    await expectLater(responseFuture, throwsA(isA<OxHttpCancelException>()));

    final passed = verify(
      () => mockApi.crateApiHttpMakeHttpRequest(
        request: any(named: 'request'),
        expectBody: any(named: 'expectBody'),
        cancelToken: captureAny(named: 'cancelToken'),
      ),
    ).captured.single;
    expect(passed, same(token));
    final cancelled = verify(
      () =>
          mockApi.crateApiHttpCancelRequest(token: captureAny(named: 'token')),
    ).captured.single;
    expect(cancelled, same(token));
  });

  test('Should pass no token without a trigger', () async {
    mockCancellableResponse();
    clearInteractions(mockApi);

    await OxHttp.get('http://localhost:8080');

    final passed =
        verify(
              () => mockApi.crateApiHttpMakeHttpRequest(
                request: any(named: 'request'),
                expectBody: any(named: 'expectBody'),
                cancelToken: captureAny(named: 'cancelToken'),
              ),
            ).captured.single
            as rust_lib.CancellationToken?;
    expect(passed, isNull);
    verifyNever(mockApi.crateApiHttpCreateCancelToken);
  });
}
