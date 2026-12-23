import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp/src/client/io/io_request.dart';

import '../mocks.dart';

void main() {
  final mockOxHttpClient = MockOxHttpClient.createAndRegister();

  setUp(() {
    clearInteractions(mockOxHttpClient);
  });

  group('response', () {
    test('Should report an uncompressed body', () async {
      mockOxHttpClient.mockStreamResponse();
      final request = OxHttpIoRequest(
        mockOxHttpClient,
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
      mockOxHttpClient.mockStreamResponse();
      final request = OxHttpIoRequest(
        mockOxHttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      final response = await request.close();

      expect(response.persistentConnection, isTrue);
    });

    test('Should not report a persistent connection on close', () async {
      mockOxHttpClient.mockStreamResponse(headers: [('connection', 'Close')]);
      final request = OxHttpIoRequest(
        mockOxHttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      final response = await request.close();

      expect(response.persistentConnection, isFalse);
    });

    test('Should return the response headers', () async {
      mockOxHttpClient.mockStreamResponse(
        headers: [
          ('content-type', 'text/plain; charset=utf-8'),
          ('content-length', '5'),
          ('set-cookie', 'a=1'),
          ('set-cookie', 'b=2'),
        ],
      );
      final request = OxHttpIoRequest(
        mockOxHttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );
      request.headers.set('x-request-only', '1');

      final response = await request.close();

      expect(response.headers['x-request-only'], isNull);
      expect(response.headers['Set-Cookie'], ['a=1', 'b=2']);
      expect(response.headers.contentLength, 5);
      expect(response.headers.contentType?.mimeType, 'text/plain');
      expect(response.headers.contentType?.charset, 'utf-8');
    });
  });

  group('request', () {
    /// The URL and body passed to oxhttp for the last request.
    (String, HttpBody?) captured() {
      final captured = verify(
        () => mockOxHttpClient.requestStream(
          method: any(named: 'method'),
          url: captureAny(named: 'url'),
          headers: any(named: 'headers'),
          body: captureAny(named: 'body'),
          abortTrigger: any(named: 'abortTrigger'),
          redirectSettings: any(named: 'redirectSettings'),
        ),
      ).captured;
      return (captured[0] as String, captured[1] as HttpBody?);
    }

    /// The headers passed to oxhttp for the last request.
    List<(String, String)> capturedHeaders() {
      final headers = verify(
        () => mockOxHttpClient.requestStream(
          method: any(named: 'method'),
          url: any(named: 'url'),
          headers: captureAny(named: 'headers'),
          body: any(named: 'body'),
          abortTrigger: any(named: 'abortTrigger'),
          redirectSettings: any(named: 'redirectSettings'),
        ),
      ).captured.single;
      return (headers as HttpHeaderList).list;
    }

    test('Should treat header names case-insensitively', () async {
      final request = OxHttpIoRequest(
        mockOxHttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      request.headers.add('X-Token', 'a');
      request.headers.add('x-token', 'b');

      expect(request.headers['X-TOKEN'], ['a', 'b']);
      expect(request.headers.value('x-token'), 'a');
      request.headers.removeAll('X-Token');
      expect(request.headers['x-token'], isNull);
    });

    test(
      'Should send header names in lowercase unless their case is preserved',
      () async {
        mockOxHttpClient.mockStreamResponse();
        final request = OxHttpIoRequest(
          mockOxHttpClient,
          'GET',
          Uri.parse('https://example.com'),
        );

        request.headers.add('X-Lower', '1');
        request.headers.add('X-Preserved', '2', preserveHeaderCase: true);
        request.headers.set('X-Set', '3', preserveHeaderCase: true);
        await request.close();

        expect(capturedHeaders(), [
          ('x-lower', '1'),
          ('X-Preserved', '2'),
          ('X-Set', '3'),
        ]);
      },
    );

    test('Should pass the query string unchanged', () async {
      mockOxHttpClient.mockStreamResponse();
      // Encoded characters, characters that form encoding would escape,
      // and a repeated key must all survive as is (e.g. for signed URLs).
      const url = 'https://example.com/a?sig=x%2By%3D&path=/b&k=1&k=2';
      final request = OxHttpIoRequest(mockOxHttpClient, 'GET', Uri.parse(url));

      await request.close();

      expect(captured().$1, url);
    });

    test('Should send no body if nothing was written', () async {
      mockOxHttpClient.mockStreamResponse();
      final request = OxHttpIoRequest(
        mockOxHttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      await request.close();

      expect(captured().$2, isNull);
    });

    test('Should stream a written body', () async {
      mockOxHttpClient.mockStreamResponse();
      final request = OxHttpIoRequest(
        mockOxHttpClient,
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

    test('Should cancel the request on abort', () async {
      mockOxHttpClient.mockStreamResponse();
      final request = OxHttpIoRequest(
        mockOxHttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );
      await request.close();

      final trigger =
          verify(
                () => mockOxHttpClient.requestStream(
                  method: any(named: 'method'),
                  url: any(named: 'url'),
                  headers: any(named: 'headers'),
                  body: any(named: 'body'),
                  abortTrigger: captureAny(named: 'abortTrigger'),
                  redirectSettings: any(named: 'redirectSettings'),
                ),
              ).captured.single
              as Future<void>;
      var aborted = false;
      trigger.then((_) => aborted = true);
      await Future<void>.delayed(Duration.zero);
      expect(aborted, false);

      request.abort();
      request.abort();

      await expectLater(trigger, completes);
      expect(aborted, true);
    });

    test('Should end the body on close', () async {
      // Without a content length, the body is sent chunked and only ends when
      // the request is closed. A server that waits for it must get a response.
      mockOxHttpClient.mockStreamResponse(readRequestBody: true);
      final request = OxHttpIoRequest(
        mockOxHttpClient,
        'POST',
        Uri.parse('https://example.com'),
      );

      request.write('hello');
      final response = await request.close();

      expect(response.statusCode, 200);
    });
  });
}
