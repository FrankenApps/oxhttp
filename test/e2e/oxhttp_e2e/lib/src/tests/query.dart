import 'package:matcher/expect.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Values that break naive query encoding.
const _tricky = {
  'space': 'a b',
  'plus': 'a+b',
  'ampersand': 'a&b',
  'equals': 'a=b',
  'hash': 'a#b',
  'question': 'a?b',
  'slash': 'a/b',
  'percent': '100%',
  'percent-escape': '%20',
  'umlauts': 'äöü ß',
  'emoji': '🌍',
  'empty': '',
  'key with space & =': 'value',
  'ключ': 'значение',
};

/// Query parameters and their encoding over every transport.
void defineQueryTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.group('Query over ${transport.label}', () {
      e2e.test(
        'Should encode query values that decode to the originals',
        () async {
          final client = await e2e.client(transport);
          final echo = Echo.of(
            await client.get(e2e.url(transport, '/echo'), query: _tricky),
          );
          expect(echo.query, [
            for (final e in _tricky.entries) (e.key, e.value),
          ]);
          // A literal plus must be escaped, a raw one would decode as a space.
          expect(echo.rawQuery, contains('plus=a%2Bb'));
        },
      );

      e2e.test(
        'Should keep duplicate keys and their order with queryRaw',
        () async {
          final client = await e2e.client(transport);
          const pairs = [('a', '1'), ('b', '2'), ('a', '3'), ('a', '')];
          final echo = Echo.of(
            await client.get(e2e.url(transport, '/echo'), queryRaw: pairs),
          );
          expect(echo.query, pairs);
        },
      );

      e2e.test('Should send a query in the URL unchanged', () async {
        final client = await e2e.client(transport);
        const raw = 'a=b%20c&d=%2B&flag&e=f+g';
        final echo = Echo.of(
          await client.get(e2e.url(transport, '/echo?$raw')),
        );
        expect(echo.rawQuery, raw);
        expect(echo.query, [
          ('a', 'b c'),
          ('d', '+'),
          ('flag', ''),
          ('e', 'f g'),
        ]);
      });

      e2e.test('Should append parameters to a query in the URL', () async {
        final client = await e2e.client(transport);
        final echo = Echo.of(
          await client.get(
            e2e.url(transport, '/echo?fixed=1&path=%2Fa'),
            query: {'added': 'x y'},
          ),
        );
        expect(echo.rawQuery, startsWith('fixed=1&path=%2Fa&'));
        expect(echo.query, [('fixed', '1'), ('path', '/a'), ('added', 'x y')]);
      });

      e2e.test('Should not add a question mark for an empty query', () async {
        final client = await e2e.client(transport);
        final echo = Echo.of(
          await client.get(e2e.url(transport, '/echo'), query: {}),
        );
        expect(echo.rawQuery, isNull);
        expect(echo.path, '/echo');
      });

      e2e.test(
        'Should combine the base URL, a relative path and a query',
        () async {
          final client = await e2e.client(
            transport,
            baseUrl: e2e.url(transport, ''),
          );
          final echo = Echo.of(await client.get('/echo', query: {'q': 'a b'}));
          expect(echo.path, '/echo');
          expect(echo.query, [('q', 'a b')]);
        },
      );

      e2e.test(
        'Should percent-encode unescaped characters in the URL',
        () async {
          final client = await e2e.client(transport);
          final echo = Echo.of(
            await client.get(e2e.url(transport, '/echo?q=ä b"<>')),
          );
          expect(echo.rawQuery, 'q=%C3%A4%20b%22%3C%3E');
          expect(echo.query, [('q', 'ä b"<>')]);
        },
      );
    });
  }
}
