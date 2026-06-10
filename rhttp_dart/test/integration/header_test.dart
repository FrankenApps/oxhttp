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

  test('Should convert typed header map to lowercase names', () async {
    rust_http.HttpHeaders? observedHeaders;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedHeaders = invocation.headers,
    );

    await Rhttp.get(
      'https://example.com',
      headers: const HttpHeaders.map({
        HttpHeaderName.userAgent: 'rhttp-test',
        HttpHeaderName.authorization: 'Bearer 123',
      }),
    );

    expect(
      observedHeaders,
      isA<rust_http.HttpHeaders_Map>().having((h) => h.field0, 'map', {
        'user-agent': 'rhttp-test',
        'authorization': 'Bearer 123',
      }),
    );
  });

  test('Should pass raw header map as-is', () async {
    rust_http.HttpHeaders? observedHeaders;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedHeaders = invocation.headers,
    );

    await Rhttp.get(
      'https://example.com',
      headers: const HttpHeaders.rawMap({'X-Custom': 'value'}),
    );

    expect(
      observedHeaders,
      isA<rust_http.HttpHeaders_Map>().having((h) => h.field0, 'map', {
        'X-Custom': 'value',
      }),
    );
  });

  test('Should pass header list with duplicate keys', () async {
    rust_http.HttpHeaders? observedHeaders;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedHeaders = invocation.headers,
    );

    await Rhttp.get(
      'https://example.com',
      headers: const HttpHeaders.list([('cookie', 'a=1'), ('cookie', 'b=2')]),
    );

    expect(
      observedHeaders,
      isA<rust_http.HttpHeaders_List>().having((h) => h.field0, 'list', [
        ('cookie', 'a=1'),
        ('cookie', 'b=2'),
      ]),
    );
  });

  test('Should set content type for JSON body', () async {
    rust_http.HttpHeaders? observedHeaders;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedHeaders = invocation.headers,
    );

    await Rhttp.post(
      'https://example.com',
      body: const HttpBody.json({'hello': 'world'}),
    );

    expect(
      observedHeaders,
      isA<rust_http.HttpHeaders_Map>().having((h) => h.field0, 'map', {
        'content-type': 'application/json',
      }),
    );
  });

  test('Should not override existing content type of JSON body', () async {
    rust_http.HttpHeaders? observedHeaders;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedHeaders = invocation.headers,
    );

    await Rhttp.post(
      'https://example.com',
      headers: const HttpHeaders.map({
        HttpHeaderName.contentType: 'application/vnd.custom+json',
      }),
      body: const HttpBody.json({'hello': 'world'}),
    );

    expect(
      observedHeaders,
      isA<rust_http.HttpHeaders_Map>().having((h) => h.field0, 'map', {
        'content-type': 'application/vnd.custom+json',
      }),
    );
  });
}
