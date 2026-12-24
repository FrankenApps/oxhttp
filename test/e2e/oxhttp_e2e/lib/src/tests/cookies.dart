import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// The cookie store over every transport, on host names resolved to the server.
void defineCookieTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.group('Cookies over ${transport.label}', () {
      /// Returns the URL of [path] on [host], a name covered by the certificate.
      String url(String path, {String host = 'example.test'}) =>
          e2e.url(transport, path, host: host);

      /// Creates a client that stores cookies, starting with [cookies].
      Future<OxHttpClient> cookieClient({
        List<OxHttpCookie> cookies = const [],
      }) => e2e.client(
        transport,
        cookieSettings: CookieSettings(cookies: cookies),
      );

      e2e.test(
        'Should store cookies from Set-Cookie and send them back',
        () async {
          final client = await cookieClient();
          await client.get(
            url('/cookies'),
            queryRaw: const [
              ('set', 'session=abc; Path=/; HttpOnly'),
              ('set', 'theme=dark'),
            ],
          );
          final echo = Echo.of(await client.get(url('/echo')));
          expect(echo.cookies, {'session=abc', 'theme=dark'});
          expect(
            client.getCookies().map((c) => '${c.name}=${c.value}'),
            unorderedEquals(['session=abc', 'theme=dark']),
          );
        },
      );

      e2e.test(
        'Should store cookies of a redirect and send them after it',
        () async {
          final client = await cookieClient();
          final echo = Echo.of(
            await client.get(
              url('/cookies'),
              queryRaw: const [
                ('set', 'login=1; Path=/'),
                ('redirect', '/echo'),
              ],
            ),
          );
          expect(echo.path, '/echo');
          expect(echo.cookies, {'login=1'});
        },
      );

      e2e.test('Should respect the Domain and Path of cookies', () async {
        final client = await cookieClient();
        await client.get(
          url('/cookies'),
          queryRaw: const [
            ('set', 'hostOnly=1'),
            ('set', 'shared=2; Domain=example.test'),
            ('set', 'scoped=3; Path=/echo'),
          ],
        );
        final apex = Echo.of(await client.get(url('/echo')));
        expect(apex.cookies, {'hostOnly=1', 'shared=2', 'scoped=3'});

        final otherPath = Echo.of(await client.get(url('/cookies')));
        expect(otherPath.cookies, {'hostOnly=1', 'shared=2'});

        final subdomain = Echo.of(
          await client.get(url('/echo', host: 'www.example.test')),
        );
        // Without a Domain attribute, scoped is host-only.
        expect(subdomain.cookies, {'shared=2'});
      });

      e2e.test('Should ignore cookies for a top-level domain', () async {
        final client = await cookieClient();
        await client.get(
          url('/cookies', host: 'www.example.test'),
          queryRaw: const [
            ('set', 'wide=1; Domain=test'),
            ('set', 'shared=2; Domain=example.test'),
          ],
        );
        expect(client.getCookies().map((c) => c.name), ['shared']);
        expect(Echo.of(await client.get(url('/echo'))).cookies, {'shared=2'});
      });

      e2e.test(
        'Should replace and delete cookies as the server says',
        () async {
          final client = await cookieClient(
            cookies: const [
              OxHttpCookie(name: 'a', value: '1', domain: 'example.test'),
              OxHttpCookie(name: 'b', value: '2', domain: 'example.test'),
            ],
          );
          await client.get(
            url('/cookies'),
            queryRaw: const [('set', 'a=3'), ('set', 'b=; Max-Age=0')],
          );
          expect(Echo.of(await client.get(url('/echo'))).cookies, {'a=3'});
        },
      );

      e2e.test('Should add and remove cookies of an existing client', () async {
        final client = await cookieClient();
        await client.get(
          url('/cookies'),
          queryRaw: const [('set', 'session=abc'), ('set', 'theme=dark')],
        );
        client.addCookie(
          const OxHttpCookie(name: 'own', value: '1', domain: 'example.test'),
        );
        client.getCookies().where((c) => c.name == 'session').forEach((c) {
          expect(client.removeCookie(c), isTrue);
        });
        expect(Echo.of(await client.get(url('/echo'))).cookies, {
          'theme=dark',
          'own=1',
        });

        client.removeAllCookies();
        expect(Echo.of(await client.get(url('/echo'))).cookies, isEmpty);
      });

      e2e.test('Should restore persisted cookies in a new client', () async {
        final first = await cookieClient();
        await first.get(
          url('/cookies'),
          queryRaw: const [
            ('set', 'session=abc; HttpOnly'),
            ('set', 'remember=1; Max-Age=3600; Domain=example.test'),
          ],
        );
        final second = await cookieClient(
          cookies: [
            for (final cookie in first.getCookies())
              OxHttpCookie.fromJson(cookie.toJson()),
          ],
        );
        final echo = Echo.of(await second.get(url('/echo')));
        expect(echo.cookies, {'session=abc', 'remember=1'});
      });

      e2e.test(
        'Should neither store nor send cookies without a store',
        () async {
          final client = await e2e.client(
            transport,
            cookieSettings: const CookieSettings.none(),
          );
          await client.get(url('/cookies'), query: {'set': 'ignored=1'});
          expect(Echo.of(await client.get(url('/echo'))).cookies, isEmpty);
        },
      );
    });
  }

  e2e.group('Public suffixes', () {
    e2e.test('Should not send cookies to unrelated sites', () async {
      final client = await e2e.client(
        Transport.http1,
        cookieSettings: const CookieSettings(),
      );
      await client.get(
        e2e.url(Transport.http1, '/cookies', host: 'shop.co.uk'),
        queryRaw: const [
          ('set', 'wide=1; Domain=co.uk'),
          ('set', 'own=2; Domain=shop.co.uk'),
        ],
      );
      final shop = e2e.url(Transport.http1, '/echo', host: 'shop.co.uk');
      final bank = e2e.url(Transport.http1, '/echo', host: 'bank.co.uk');
      expect(Echo.of(await client.get(shop)).cookies, {'own=2'});
      expect(Echo.of(await client.get(bank)).cookies, isEmpty);
    });
  });

  e2e.group('Secure cookies', () {
    e2e.test('Should send Secure cookies only over TLS', () async {
      final client = await e2e.client(
        Transport.http2,
        cookieSettings: const CookieSettings(),
      );
      final https = e2e.url(Transport.http2, '/echo', host: 'example.test');
      final http = e2e.url(Transport.http1, '/echo', host: 'example.test');
      await client.get(
        e2e.url(Transport.http2, '/cookies', host: 'example.test'),
        queryRaw: const [('set', 'secret=1; Secure'), ('set', 'open=2')],
      );
      expect(Echo.of(await client.get(https)).cookies, {'secret=1', 'open=2'});
      expect(Echo.of(await client.get(http)).cookies, {'open=2'});
    });
  });
}
