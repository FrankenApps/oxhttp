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

  /// Mocks a response that arrives at once without a token, but fails as soon as
  /// its token is cancelled with one; [onRequest] runs for each request. Returns
  /// the number of cancellations received so far.
  int Function() mockCancellableResponse({void Function()? onRequest}) {
    var cancelRequests = 0;
    final cancelled = <FakeCancellationToken, Completer<void>>{};
    Completer<void> cancellation(FakeCancellationToken token) =>
        cancelled.putIfAbsent(token, Completer<void>.new);
    mockApi.mockCancelRequest(
      onAnswer: (token) {
        cancelRequests++;
        cancellation(token).complete();
      },
    );
    mockApi.mockCustomResponse(
      statusCode: 200,
      body: 'Hello, world!',
      waitFor: (token) {
        onRequest?.call();
        return token == null ? null : cancellation(token).future;
      },
      onAnswer: (_) {
        if (cancelRequests > 0) {
          throw fakeCancelError();
        }
      },
    );
    return () => cancelRequests;
  }

  test('Should cancel request', () async {
    final started = Completer<void>();
    final cancelRequests = mockCancellableResponse(onRequest: started.complete);

    final abort = Completer<void>();
    final responseFuture = OxHttp.get(
      'http://localhost:8080',
      abortTrigger: abort.future,
    );

    await started.future;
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
    final started = Completer<void>();
    var requests = 0;
    final cancelRequests = mockCancellableResponse(
      onRequest: () {
        if (++requests == 2) started.complete();
      },
    );

    final abort = Completer<void>();
    final first = OxHttp.get(
      'http://localhost:8080/a',
      abortTrigger: abort.future,
    );
    final second = OxHttp.get(
      'http://localhost:8080/b',
      abortTrigger: abort.future,
    );

    await started.future;
    abort.complete();

    // Expect both at once, else the second failure may be unhandled.
    await Future.wait([
      expectLater(first, throwsA(isA<OxHttpCancelException>())),
      expectLater(second, throwsA(isA<OxHttpCancelException>())),
    ]);
    expect(cancelRequests(), 2);
  });

  test(
    'Should cancel request when the trigger completes with an error',
    () async {
      final started = Completer<void>();
      final cancelRequests = mockCancellableResponse(
        onRequest: started.complete,
      );

      final abort = Completer<void>();
      final responseFuture = OxHttp.get(
        'http://localhost:8080',
        abortTrigger: abort.future,
      );

      await started.future;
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
