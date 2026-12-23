import 'dart:io';

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';
import 'package:oxhttp_e2e/src/tests/protocol.dart';

/// HTTP/3 over QUIC with prior knowledge.
void defineHttp3Tests(E2eContext e2e) {
  e2e.group('HTTP/3', () {
    e2e.test(
      'Should send requests and receive responses over HTTP/3',
      () async {
        final client = await e2e.client(Transport.http3);
        final response = await client.post(
          e2e.url(Transport.http3, '/echo'),
          query: {'q': '1'},
          body: const HttpBody.text('over QUIC'),
        );
        expect(response.version, HttpVersion.http3);
        expect(response.statusCode, 200);
        final echo = Echo.of(response);
        expect(echo.version, 'HTTP/3.0');
        expect(echo.tls, isTrue);
        expect(echo.method, 'POST');
        expect(echo.body, 'over QUIC');
        expect(echo.query, [('q', '1')]);
      },
    );

    e2e.test('Should create HTTP/3 clients synchronously', () async {
      final client = OxHttpClient.createSync(
        settings: e2e.settings(Transport.http3),
      );
      e2e.harness.addTearDown(client.dispose);
      final response = await client.get(e2e.url(Transport.http3, '/echo'));
      expect(response.version, HttpVersion.http3);
    });

    e2e.test('Should report a status code error over HTTP/3', () async {
      final client = await e2e.client(Transport.http3);
      await expectLater(
        client.get(e2e.url(Transport.http3, '/status'), query: {'code': '503'}),
        throwsA(
          isA<OxHttpStatusCodeException>().having(
            (e) => e.statusCode,
            'statusCode',
            503,
          ),
        ),
      );
    });

    // The libraries of the other versions check this themselves.
    e2e.test('Should reject a body shorter than its length', () async {
      final directory = Directory.systemTemp.createTempSync('oxhttp_e2e');
      e2e.harness.addTearDown(() => directory.deleteSync(recursive: true));
      final client = await e2e.client(Transport.http3);
      final url = e2e.url(Transport.http3, '/response-headers');
      const query = {'content-length': '1000'};

      for (final request in <Future<Object?> Function()>[
        () => client.getText(url, query: query),
        () => client.getBytes(url, query: query),
        () => client.getBytes(url, query: query, onReceiveProgress: (_, _) {}),
        () async =>
            (await client.getStream(url, query: query)).body.drain<void>(),
        () => client.downloadFile(url, '${directory.path}/file', query: query),
      ]) {
        await expectLater(
          request(),
          throwsA(
            isA<OxHttpConnectionException>().having(
              (e) => e.message,
              'message',
              contains('received: 2, announced: 1000'),
            ),
          ),
        );
      }
      expect(directory.listSync(), isEmpty);

      // The length is the one of the body that GET would return.
      final head = await client.head(url, query: query);
      expect(head.headerMap['content-length'], '1000');
    });

    defineMultiplexingTests(e2e, Transport.http3);
  });
}
