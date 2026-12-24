import 'dart:convert';
import 'dart:io' show gzip;

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Request and response headers over every transport.
void defineHeaderTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.group('Headers over ${transport.label}', () {
      e2e.test('Should send a header list with duplicates in order', () async {
        final client = await e2e.client(transport);
        final response = await client.get(
          e2e.url(transport, '/echo'),
          headers: const HttpHeaders.list([
            ('X-Multi', 'first'),
            ('x-multi', 'second'),
            ('X-Punctuation', 'a  b, c;d="e"'),
            ('x-empty', ''),
          ]),
        );
        final echo = Echo.of(response);
        expect(response.version, transport.version);
        expect(echo.header('x-multi'), ['first', 'second']);
        expect(echo.header('x-punctuation'), ['a  b, c;d="e"']);
        expect(echo.header('x-empty'), ['']);
      });

      e2e.test('Should add the default headers of the client', () async {
        final client = await e2e.client(
          transport,
          defaultHeaders: const HttpHeaders.list([
            ('X-Multi', 'first'),
            ('x-multi', 'second'),
            ('X-Both', 'default'),
          ]),
        );
        final echo = Echo.of(
          await client.get(
            e2e.url(transport, '/echo'),
            headers: const HttpHeaders.rawMap({'x-both': 'request'}),
          ),
        );
        expect(echo.header('x-multi'), ['first', 'second']);
        expect(echo.header('x-both'), ['request']);
      });

      e2e.test('Should decompress bodies unless disabled', () async {
        final url = e2e.url(transport, '/gzip');
        final client = await e2e.client(transport);
        final response = await client.get(url);
        expect(response.body, 'compressed');
        expect(response.headerMap, isNot(contains('content-encoding')));

        final raw = await e2e.client(transport, decompress: false);
        final rawResponse = await raw.getBytes(url);
        expect(rawResponse.headerMap['content-encoding'], 'gzip');
        expect(utf8.decode(gzip.decode(rawResponse.body)), 'compressed');

        final echo = Echo.of(await raw.get(e2e.url(transport, '/echo')));
        expect(echo.header('accept-encoding'), isEmpty);
      });

      e2e.test('Should send typed and raw header maps', () async {
        final client = await e2e.client(transport);
        final typed = Echo.of(
          await client.get(
            e2e.url(transport, '/echo'),
            headers: const HttpHeaders.map({
              HttpHeaderName.accept: 'text/plain',
              HttpHeaderName.acceptLanguage: 'de-AT, en;q=0.5',
              HttpHeaderName.authorization: 'Bearer token',
            }),
          ),
        );
        expect(typed.header('accept'), ['text/plain']);
        expect(typed.header('accept-language'), ['de-AT, en;q=0.5']);
        expect(typed.header('authorization'), ['Bearer token']);

        final raw = Echo.of(
          await client.get(
            e2e.url(transport, '/echo'),
            headers: const HttpHeaders.rawMap({'X-Raw-Name': 'raw value'}),
          ),
        );
        expect(raw.header('x-raw-name'), ['raw value']);
      });

      e2e.test('Should send and receive values that are not ASCII', () async {
        const value = 'attachment; filename="übung 🌍.txt"';
        final client = await e2e.client(transport);
        final echo = Echo.of(
          await client.get(
            e2e.url(transport, '/echo'),
            headers: const HttpHeaders.rawMap({'x-text': value}),
          ),
        );
        expect(echo.header('x-text'), [value]);

        final response = await client.get(
          e2e.url(transport, '/response-headers'),
          queryRaw: const [('content-disposition', value)],
        );
        expect(response.headerMap['content-disposition'], value);
      });

      e2e.test('Should send the user agent of the settings', () async {
        final client = await e2e.client(transport, userAgent: 'oxhttp-e2e/1');
        final echo = Echo.of(await client.get(e2e.url(transport, '/echo')));
        expect(echo.header('user-agent'), ['oxhttp-e2e/1']);
      });

      e2e.test(
        'Should send the content type and body of a JSON body',
        () async {
          final client = await e2e.client(transport);
          final json = {
            'text': 'äöü 🌍',
            'list': [1, 2, 3],
          };
          final echo = Echo.of(
            await client.post(
              e2e.url(transport, '/echo'),
              body: HttpBody.json(json),
            ),
          );
          expect(echo.method, 'POST');
          expect(echo.header('content-type'), ['application/json']);
          expect(jsonDecode(echo.body), json);
          expect(echo.bodyLength, utf8.encode(jsonEncode(json)).length);
        },
      );

      e2e.test('Should send the fields of a form in order', () async {
        final client = await e2e.client(transport);
        // Enough fields that a random order is never the right one by chance.
        final form = {for (var i = 20; i > 0; i--) 'field $i': 'ü&$i'};
        final echo = Echo.of(
          await client.post(
            e2e.url(transport, '/echo'),
            body: HttpBody.form(form),
          ),
        );
        expect(echo.header('content-type'), [
          'application/x-www-form-urlencoded',
        ]);
        expect(
          echo.body,
          [for (var i = 20; i > 0; i--) 'field+$i=%C3%BC%26$i'].join('&'),
        );
      });

      e2e.test(
        'Should receive duplicate and custom response headers',
        () async {
          final client = await e2e.client(transport);
          final response = await client.get(
            e2e.url(transport, '/response-headers'),
            queryRaw: const [
              ('x-multi', 'a'),
              ('x-multi', 'b'),
              ('X-Custom', 'Mixed Case Value'),
            ],
          );
          expect(response.body, 'ok');
          // Header names are case-insensitive and arrive lowercase.
          expect(
            response.headers,
            containsAllInOrder([('x-multi', 'a'), ('x-multi', 'b')]),
          );
          expect(response.headerMapList['x-multi'], ['a', 'b']);
          expect(response.headerMap['x-custom'], 'Mixed Case Value');
          expect(
            response.headerMap['content-type'],
            'text/plain; charset=utf-8',
          );
        },
      );

      e2e.test(
        'Should throw for a status code error with the response headers',
        () async {
          final client = await e2e.client(transport);
          await expectLater(
            client.get(e2e.url(transport, '/status'), query: {'code': '418'}),
            throwsA(
              isA<OxHttpStatusCodeException>()
                  .having((e) => e.statusCode, 'statusCode', 418)
                  .having(
                    (e) => e.headers.any((h) => h.$1 == 'content-type'),
                    'has content-type',
                    isTrue,
                  ),
            ),
          );
        },
      );
    });
  }
}
