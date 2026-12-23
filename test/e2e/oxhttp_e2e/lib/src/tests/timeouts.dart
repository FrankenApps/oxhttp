import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';
import 'package:oxhttp_e2e/src/tests/protocol.dart';

/// Timeouts of single requests over every transport.
void defineTimeoutTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.group('Timeouts over ${transport.label}', () {
      e2e.test('Should limit the total time of one request', () async {
        final client = await e2e.client(transport);
        await expectLater(
          client.get(
            e2e.url(transport, '/delay'),
            query: const {'ms': '20000'},
            timeout: const Duration(milliseconds: 500),
          ),
          throwsA(isA<OxHttpTimeoutException>()),
        );
        final echo = Echo.of(await client.get(e2e.url(transport, '/echo')));
        expect(echo.version, transport.serverVersion);
      });

      e2e.test('Should limit the time without receiving anything', () async {
        final client = await e2e.client(transport);
        const readTimeout = Duration(seconds: 2);

        /// Requests [chunks] chunks sent every [intervalMs] milliseconds.
        Future<HttpTextResponse> get(int chunks, int intervalMs) => client.get(
          e2e.url(transport, '/stream'),
          query: {
            'id': uniqueId(transport),
            'chunks': '$chunks',
            'interval_ms': '$intervalMs',
          },
          readTimeout: readTimeout,
        );

        // Longer than the timeout in total.
        final steady = await get(6, 500);
        expect(steady.body, endsWith('chunk 5\n'));
        expect(steady.version, transport.version);
        await expectLater(
          get(2, 20000),
          throwsA(isA<OxHttpTimeoutException>()),
        );
      });
    });
  }
}
