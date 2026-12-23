import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:mocktail/mocktail.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

import '../mocks.dart';

void main() {
  final mockOxHttpClient = MockOxHttpClient.createAndRegister();

  test('Should join multiple header values with the same key', () async {
    mockOxHttpClient.mockStreamResponse(
      headers: [
        ('set-cookie', 'cookie1=value1; Path=/'),
        ('set-cookie', 'cookie2=value2; Path=/'),
      ],
    );

    final client = OxHttpCompatibleClient.of(mockOxHttpClient);

    final Response response = await client.post(
      Uri.parse('https://example.com'),
    );

    expect(response.headers, {
      'set-cookie': 'cookie1=value1; Path=/, cookie2=value2; Path=/',
    });
    expect(response.headersSplitValues, {
      'set-cookie': [
        'cookie1=value1; Path=/',
        'cookie2=value2; Path=/',
      ],
    });

    // Also test client.send()
    final StreamedResponse streamedResponse = await client.send(
      Request('POST', Uri.parse('https://example.com')),
    );

    expect(streamedResponse.headers, {
      'set-cookie': 'cookie1=value1; Path=/, cookie2=value2; Path=/',
    });
    expect(streamedResponse.headersSplitValues, {
      'set-cookie': [
        'cookie1=value1; Path=/',
        'cookie2=value2; Path=/',
      ],
    });
  });

  group('request body', () {
    /// Sends [request] and returns the body and headers passed to oxhttp.
    Future<(HttpBody?, Map<String, String>)> capture(
      BaseRequest request,
    ) async {
      clearInteractions(mockOxHttpClient);
      mockOxHttpClient.mockStreamResponse();
      await OxHttpCompatibleClient.of(mockOxHttpClient).send(request);
      final captured = verify(
        () => mockOxHttpClient.requestStream(
          method: any(named: 'method'),
          url: any(named: 'url'),
          headers: captureAny(named: 'headers'),
          body: captureAny(named: 'body'),
          abortTrigger: any(named: 'abortTrigger'),
          redirectSettings: any(named: 'redirectSettings'),
        ),
      ).captured;
      final headers = captured[0] as HttpHeaders;
      return (
        captured[1] as HttpBody?,
        headers.toMapList().map(
          (key, value) => MapEntry(key.toLowerCase(), value.join(', ')),
        ),
      );
    }

    test('Should send an in-memory body as bytes', () async {
      final (body, _) = await capture(
        Request('POST', Uri.parse('https://example.com'))..body = 'hello',
      );

      expect(body, isA<HttpBodyBytes>());
      expect((body as HttpBodyBytes).bytes, utf8.encode('hello'));
    });

    test('Should stream the body of a StreamedRequest', () async {
      final request = StreamedRequest('POST', Uri.parse('https://example.com'))
        ..contentLength = 5;
      request.sink
        ..add(utf8.encode('hello'))
        ..close();

      final (body, _) = await capture(request);

      expect(body, isA<HttpBodyBytesStream>());
      body as HttpBodyBytesStream;
      expect(body.length, 5);
      expect(utf8.decode(await body.stream.expand((e) => e).toList()), 'hello');
    });

    test('Should not attach a stream to an empty StreamedRequest', () async {
      final request = StreamedRequest('GET', Uri.parse('https://example.com'))
        ..contentLength = 0;
      request.sink.close();

      final (body, _) = await capture(request);

      expect(body, isA<HttpBodyBytes>());
      expect((body as HttpBodyBytes).bytes, isEmpty);
    });

    test('Should stream a MultipartRequest with its boundary header', () async {
      final request = MultipartRequest('POST', Uri.parse('https://example.com'))
        ..fields['a'] = 'b';

      final (body, headers) = await capture(request);

      expect(body, isA<HttpBodyBytesStream>());
      body as HttpBodyBytesStream;
      expect(body.length, request.contentLength);
      final boundary = headers['content-type']!.split('boundary=').last;
      final sent = utf8.decode(await body.stream.expand((e) => e).toList());
      expect(sent, contains('--$boundary'));
      expect(sent.length, request.contentLength);
    });
  });

  group('abort', () {
    /// Sends [request] and returns the abort trigger passed to oxhttp, wrapped in
    /// a record because an async function would await a returned future.
    Future<(Object?,)> captureTrigger(BaseRequest request) async {
      clearInteractions(mockOxHttpClient);
      mockOxHttpClient.mockStreamResponse();
      await OxHttpCompatibleClient.of(mockOxHttpClient).send(request);
      final captured = verify(
        () => mockOxHttpClient.requestStream(
          method: any(named: 'method'),
          url: any(named: 'url'),
          headers: any(named: 'headers'),
          body: any(named: 'body'),
          abortTrigger: captureAny(named: 'abortTrigger'),
          redirectSettings: any(named: 'redirectSettings'),
        ),
      ).captured.single;
      return (captured,);
    }

    test('Should pass the abort trigger of an AbortableRequest', () async {
      final abort = Completer<void>();
      final (trigger,) = await captureTrigger(
        AbortableRequest(
          'GET',
          Uri.parse('https://example.com'),
          abortTrigger: abort.future,
        ),
      );

      expect(trigger, same(abort.future));
    });

    test('Should pass no abort trigger for a plain Request', () async {
      final (trigger,) = await captureTrigger(
        Request('GET', Uri.parse('https://example.com')),
      );

      expect(trigger, isNull);
    });
  });
}
