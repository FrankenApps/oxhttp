import 'dart:typed_data';

import 'package:rhttp_dart/rhttp_dart.dart';
import 'package:rhttp_dart/src/rust/frb_generated.dart';
import 'package:test/test.dart';

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  setUpAll(() async {
    mockApi = MockRustLibApi.createAndRegister();

    RustLib.initMock(api: mockApi);
  });

  test('Should parse text response', () async {
    mockApi.mockCustomResponse(
      statusCode: 201,
      version: HttpVersion.http2,
      headers: [
        ('content-type', 'text/plain'),
        ('set-cookie', 'a=1'),
        ('set-cookie', 'b=2'),
      ],
      body: 'Hello',
    );

    final response = await Rhttp.get('https://example.com');

    expect(response.statusCode, 201);
    expect(response.version, HttpVersion.http2);
    expect(response.body, 'Hello');
    expect(response.headerMap['content-type'], 'text/plain');
    expect(response.headerMapList['set-cookie'], ['a=1', 'b=2']);
  });

  test('Should parse bytes response', () async {
    mockApi.mockCustomResponse(body: Uint8List.fromList([1, 2, 3]));

    final response = await Rhttp.getBytes('https://example.com');

    expect(response.statusCode, 200);
    expect(response.version, HttpVersion.http1_1);
    expect(response.body, [1, 2, 3]);
  });
}
