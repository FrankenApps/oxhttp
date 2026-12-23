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
    });
  }
}
