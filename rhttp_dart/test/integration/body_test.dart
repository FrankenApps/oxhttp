import 'dart:typed_data';

import 'package:rhttp_dart/rhttp_dart.dart';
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

  test('Should pass text body', () async {
    rust_http.HttpBody? observedBody;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedBody = invocation.body,
    );

    await Rhttp.post('https://example.com', body: const HttpBody.text('hi'));

    expect(
      observedBody,
      isA<rust_http.HttpBody_Text>().having((b) => b.field0, 'text', 'hi'),
    );
  });

  test('Should encode JSON body as text', () async {
    rust_http.HttpBody? observedBody;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedBody = invocation.body,
    );

    await Rhttp.post(
      'https://example.com',
      body: const HttpBody.json({'hello': 'world', 'count': 42}),
    );

    expect(
      observedBody,
      isA<rust_http.HttpBody_Text>().having(
        (b) => b.field0,
        'text',
        '{"hello":"world","count":42}',
      ),
    );
  });

  test('Should pass bytes body', () async {
    rust_http.HttpBody? observedBody;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedBody = invocation.body,
    );

    await Rhttp.post(
      'https://example.com',
      body: HttpBody.bytes(Uint8List.fromList([1, 2, 3])),
    );

    expect(
      observedBody,
      isA<rust_http.HttpBody_Bytes>().having((b) => b.field0, 'bytes', [
        1,
        2,
        3,
      ]),
    );
  });

  test('Should pass form body', () async {
    rust_http.HttpBody? observedBody;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedBody = invocation.body,
    );

    await Rhttp.post(
      'https://example.com',
      body: const HttpBody.form({'a': '1', 'b': '2'}),
    );

    expect(
      observedBody,
      isA<rust_http.HttpBody_Form>().having((b) => b.field0, 'form', {
        'a': '1',
        'b': '2',
      }),
    );
  });
}
