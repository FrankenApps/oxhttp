import 'dart:io' show RedirectException;

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Redirect settings of single requests over every transport.
void defineRedirectTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.group('Redirects over ${transport.label}', () {
      e2e.test('Should override redirects for one request', () async {
        final client = await e2e.client(transport);

        /// Requests a URL that redirects once.
        Future<HttpTextResponse> get(RedirectSettings? redirects) =>
            client.requestText(
              method: HttpMethod.get,
              url: e2e.url(transport, '/cookies'),
              query: const {'redirect': '/echo'},
              redirectSettings: redirects,
            );

        final notFollowed = await get(const RedirectSettings.none());
        expect(notFollowed.statusCode, 302);
        expect(notFollowed.version, transport.version);
        final redirected = '${e2e.url(transport, '/cookies')}?redirect=%2Fecho';
        expect(notFollowed.url, redirected);
        final followed = await get(null);
        expect(Echo.of(followed).path, '/echo');
        expect(followed.url, e2e.url(transport, '/echo'));
        await expectLater(
          get(RedirectSettings.limited(0)),
          throwsA(isA<OxHttpRedirectException>()),
        );
      });

      e2e.test('Should return the redirects that were followed', () async {
        final client = await IoCompatibleClient.create(
          settings: e2e.settings(transport),
        );
        e2e.harness.addTearDown(client.close);
        final echo = e2e.url(transport, '/echo');
        final second = Uri.parse(e2e.url(transport, '/cookies'))
            .replace(queryParameters: {'redirect': '/echo'});
        final first = second.replace(queryParameters: {'redirect': '$second'});

        final request = await client.postUrl(first);
        final response = await request.close();
        await response.drain<void>();
        expect(
          response.redirects.map((r) => (r.statusCode, r.method, r.location)),
          [(302, 'GET', second), (302, 'GET', Uri.parse(echo))],
        );

        final limited = await client.getUrl(first);
        limited.maxRedirects = 1;
        await expectLater(
          limited.close(),
          throwsA(
            isA<RedirectException>().having(
              (e) => e.redirects.map((r) => r.location),
              'locations',
              [second],
            ),
          ),
        );
      });
    });
  }
}
