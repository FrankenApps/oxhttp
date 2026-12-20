import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rhttp/rhttp.dart';
import 'package:rhttp/src/client/io/io_request.dart';

import '../mocks.dart';

void main() {
  final mockRhttpClient = MockRhttpClient.createAndRegister();

  setUp(() {
    clearInteractions(mockRhttpClient);
  });

  group('response', () {
    test('Should report an uncompressed body', () async {
      mockRhttpClient.mockStreamResponse();
      final request = RhttpIoRequest(
        mockRhttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      final response = await request.close();

      expect(
        response.compressionState,
        io.HttpClientResponseCompressionState.notCompressed,
      );
    });

    test('Should report a persistent connection by default', () async {
      mockRhttpClient.mockStreamResponse();
      final request = RhttpIoRequest(
        mockRhttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      final response = await request.close();

      expect(response.persistentConnection, isTrue);
    });

    test('Should not report a persistent connection on close', () async {
      mockRhttpClient.mockStreamResponse(headers: [('connection', 'Close')]);
      final request = RhttpIoRequest(
        mockRhttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      final response = await request.close();

      expect(response.persistentConnection, isFalse);
    });
  });

  group('request', () {
    /// The URL and body passed to rhttp for the last request.
    (String, HttpBody?) captured() {
      final captured = verify(
        () => mockRhttpClient.requestStream(
          method: any(named: 'method'),
          url: captureAny(named: 'url'),
          headers: any(named: 'headers'),
          body: captureAny(named: 'body'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).captured;
      return (captured[0] as String, captured[1] as HttpBody?);
    }

    test('Should pass the query string unchanged', () async {
      mockRhttpClient.mockStreamResponse();
      // Encoded characters, characters that form encoding would escape,
      // and a repeated key must all survive as is (e.g. for signed URLs).
      const url = 'https://example.com/a?sig=x%2By%3D&path=/b&k=1&k=2';
      final request = RhttpIoRequest(mockRhttpClient, 'GET', Uri.parse(url));

      await request.close();

      expect(captured().$1, url);
    });
    test('Should send no body if nothing was written', () async {
      mockRhttpClient.mockStreamResponse();
      final request = RhttpIoRequest(
        mockRhttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      await request.close();

      expect(captured().$2, isNull);
    });

    test('Should stream a written body', () async {
      mockRhttpClient.mockStreamResponse();
      final request = RhttpIoRequest(
        mockRhttpClient,
        'POST',
        Uri.parse('https://example.com'),
      );

      request.write('hello');
      await request.close();

      final body = captured().$2;
      expect(body, isA<HttpBodyBytesStream>());
      final bytes = await (body as HttpBodyBytesStream).stream
          .expand((e) => e)
          .toList();
      expect(utf8.decode(bytes), 'hello');
    });
  });
}
