import 'package:oxhttp/oxhttp.dart';
import 'package:oxhttp/src/rust/api/error.dart' as rust_error;
import 'package:oxhttp/src/rust/api/http.dart' as rust_http;
import 'package:oxhttp/src/rust/frb_generated.dart';
import 'package:test/test.dart';

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  setUpAll(() async {
    mockApi = MockRustLibApi.createAndRegister();

    RustLib.initMock(api: mockApi);
  });

  test('Should throw OxhttpStatusCodeException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxhttpError.oxhttpStatusCodeError(404, [
        ('server', 'nginx'),
      ], rust_http.HttpResponseBody.text('Not Found')),
    );

    await expectLater(
      Oxhttp.get('https://example.com/missing'),
      throwsA(
        isA<OxhttpStatusCodeException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.headerMap, 'headerMap', {'server': 'nginx'})
            .having((e) => e.body, 'body', 'Not Found'),
      ),
    );
  });

  test('Should throw OxhttpTimeoutException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxhttpError.oxhttpTimeoutError(),
    );

    await expectLater(
      Oxhttp.get('https://example.com'),
      throwsA(isA<OxhttpTimeoutException>()),
    );
  });

  test('Should throw OxhttpCancelException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxhttpError.oxhttpCancelError(),
    );

    await expectLater(
      Oxhttp.get('https://example.com'),
      throwsA(isA<OxhttpCancelException>()),
    );
  });

  test('Should throw OxhttpInvalidCertificateException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxhttpError.oxhttpInvalidCertificateError(
        'certificate has expired',
      ),
    );

    await expectLater(
      Oxhttp.get('https://example.com'),
      throwsA(
        isA<OxhttpInvalidCertificateException>().having(
          (e) => e.message,
          'message',
          'certificate has expired',
        ),
      ),
    );
  });

  test('Should throw OxhttpConnectionException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxhttpError.oxhttpConnectionError(
        'connection refused',
      ),
    );

    await expectLater(
      Oxhttp.get('https://example.com'),
      throwsA(
        isA<OxhttpConnectionException>().having(
          (e) => e.message,
          'message',
          'connection refused',
        ),
      ),
    );
  });

  test('Should throw OxhttpUnknownException', () async {
    mockApi.mockErrorResponse(exception: fakeOxhttpError('something failed'));

    await expectLater(
      Oxhttp.get('https://example.com'),
      throwsA(
        isA<OxhttpUnknownException>().having(
          (e) => e.message,
          'message',
          'something failed',
        ),
      ),
    );
  });
}
