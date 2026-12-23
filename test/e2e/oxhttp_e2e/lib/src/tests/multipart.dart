import 'dart:io';

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Multipart uploads of files over every transport.
void defineMultipartTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.group('Multipart over ${transport.label}', () {
      e2e.test('Should send a file with a content length', () async {
        final directory = Directory.systemTemp.createTempSync('oxhttp_e2e');
        e2e.harness.addTearDown(() => directory.deleteSync(recursive: true));
        // Longer than one chunk read by Rust.
        final content = '0123456789abcdef-' * 20000;
        final file = File('${directory.path}/file.txt')
          ..writeAsStringSync(content);

        final client = await e2e.client(transport);
        final response = await client.requestText(
          method: HttpMethod.post,
          url: e2e.url(transport, '/echo'),
          body: HttpBody.multipart({
            'name': const MultipartItem.text(text: 'Tom'),
            'file': MultipartItem.file(
              file: file.path,
              fileName: 'file.txt',
              contentType: 'text/plain',
            ),
          }),
        );

        final echo = Echo.of(response);
        expect(echo.header('content-length'), ['${echo.bodyLength}']);
        expect(echo.header('transfer-encoding'), isEmpty);
        expect(echo.body, contains('name="file"; filename="file.txt"'));
        expect(echo.body, contains('\r\n\r\n$content\r\n--'));
        expect(echo.body, endsWith('--\r\n'));
      });

      e2e.test(
        'Should replace a content type and length set by the user',
        () async {
          final client = await e2e.client(transport);
          final response = await client.requestText(
            method: HttpMethod.post,
            url: e2e.url(transport, '/echo'),
            headers: const HttpHeaders.rawMap({
              'content-type': 'multipart/form-data',
              'Content-Length': '1',
            }),
            body: HttpBody.multipart({
              'name': const MultipartItem.text(text: 'Tom'),
            }),
          );

          final echo = Echo.of(response);
          final boundary = echo.body.split('\r\n').first.substring(2);
          expect(echo.header('content-type'), [
            'multipart/form-data; boundary=$boundary',
          ]);
          expect(echo.header('content-length'), ['${echo.bodyLength}']);
        },
      );
    });
  }

  e2e.test('Should report why a multipart file cannot be opened', () async {
    final client = await e2e.client(Transport.http1);
    await expectLater(
      client.requestText(
        method: HttpMethod.post,
        url: e2e.url(Transport.http1, '/echo'),
        body: HttpBody.multipart({
          'file': const MultipartItem.file(file: '/does/not/exist'),
        }),
      ),
      throwsA(
        isA<OxHttpUnknownException>().having(
          (e) => e.message,
          'message',
          allOf(contains('/does/not/exist'), contains('NotFound')),
        ),
      ),
    );
  });
}
