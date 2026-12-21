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

  test('Should throw OxHttpStatusCodeException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxHttpError.oxHttpStatusCodeError(404, [
        ('server', 'nginx'),
      ], rust_http.HttpResponseBody.text('Not Found')),
    );

    await expectLater(
      OxHttp.get('https://example.com/missing'),
      throwsA(
        isA<OxHttpStatusCodeException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.headerMap, 'headerMap', {'server': 'nginx'})
            .having((e) => e.body, 'body', 'Not Found'),
      ),
    );
  });

  test('Should throw OxHttpTimeoutException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxHttpError.oxHttpTimeoutError(),
    );

    await expectLater(
      OxHttp.get('https://example.com'),
      throwsA(isA<OxHttpTimeoutException>()),
    );
  });

  test('Should throw OxHttpCancelException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxHttpError.oxHttpCancelError(),
    );

    await expectLater(
      OxHttp.get('https://example.com'),
      throwsA(isA<OxHttpCancelException>()),
    );
  });

  test('Should throw OxHttpInvalidCertificateException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxHttpError.oxHttpInvalidCertificateError(
        'certificate has expired',
      ),
    );

    await expectLater(
      OxHttp.get('https://example.com'),
      throwsA(
        isA<OxHttpInvalidCertificateException>().having(
          (e) => e.message,
          'message',
          'certificate has expired',
        ),
      ),
    );
  });

  test('Should throw OxHttpConnectionException', () async {
    mockApi.mockErrorResponse(
      exception: const rust_error.OxHttpError.oxHttpConnectionError(
        'connection refused',
      ),
    );

    await expectLater(
      OxHttp.get('https://example.com'),
      throwsA(
        isA<OxHttpConnectionException>().having(
          (e) => e.message,
          'message',
          'connection refused',
        ),
      ),
    );
  });

  test('Should throw OxHttpUnknownException', () async {
    mockApi.mockErrorResponse(exception: fakeOxHttpError('something failed'));

    await expectLater(
      OxHttp.get('https://example.com'),
      throwsA(
        isA<OxHttpUnknownException>().having(
          (e) => e.message,
          'message',
          'something failed',
        ),
      ),
    );
  });
}
