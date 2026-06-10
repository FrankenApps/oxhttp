import 'package:rhttp_dart/rhttp_dart.dart';
import 'package:rhttp_dart/src/rust/api/error.dart' as rust_error;
import 'package:rhttp_dart/src/rust/api/http.dart' as rust_http;
import 'package:rhttp_dart/src/rust/frb_generated.dart';
import 'package:test/test.dart';

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  setUpAll(() async {
    mockApi = MockRustLibApi.createAndRegister();

    RustLib.initMock(api: mockApi);
  });

  test('Should throw RhttpStatusCodeException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.RhttpError.rhttpStatusCodeError(404, [
        ('server', 'nginx'),
      ], rust_http.HttpResponseBody.text('Not Found')),
    );

    await expectLater(
      Rhttp.get('https://example.com/missing'),
      throwsA(
        isA<RhttpStatusCodeException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.headerMap, 'headerMap', {'server': 'nginx'})
            .having((e) => e.body, 'body', 'Not Found'),
      ),
    );
  });

  test('Should throw RhttpTimeoutException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.RhttpError.rhttpTimeoutError(),
    );

    await expectLater(
      Rhttp.get('https://example.com'),
      throwsA(isA<RhttpTimeoutException>()),
    );
  });

  test('Should throw RhttpCancelException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.RhttpError.rhttpCancelError(),
    );

    await expectLater(
      Rhttp.get('https://example.com'),
      throwsA(isA<RhttpCancelException>()),
    );
  });

  test('Should throw RhttpInvalidCertificateException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.RhttpError.rhttpInvalidCertificateError(
        'certificate has expired',
      ),
    );

    await expectLater(
      Rhttp.get('https://example.com'),
      throwsA(
        isA<RhttpInvalidCertificateException>().having(
          (e) => e.message,
          'message',
          'certificate has expired',
        ),
      ),
    );
  });

  test('Should throw RhttpConnectionException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.RhttpError.rhttpConnectionError(
        'connection refused',
      ),
    );

    await expectLater(
      Rhttp.get('https://example.com'),
      throwsA(
        isA<RhttpConnectionException>().having(
          (e) => e.message,
          'message',
          'connection refused',
        ),
      ),
    );
  });

  test('Should throw RhttpUnknownException', () async {
    mockApi.mockErrorResponse(exception: fakeRhttpError('something failed'));

    await expectLater(
      Rhttp.get('https://example.com'),
      throwsA(
        isA<RhttpUnknownException>().having(
          (e) => e.message,
          'message',
          'something failed',
        ),
      ),
    );
  });
}
