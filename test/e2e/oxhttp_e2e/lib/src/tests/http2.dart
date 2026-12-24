import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';
import 'package:oxhttp_e2e/src/tests/protocol.dart';

/// Version negotiation and multiplexing of HTTP/2.
void defineHttp2Tests(E2eContext e2e) {
  e2e.group('HTTP/2', () {
    /// Requests `/echo` over [transport] with the version [preference].
    Future<Echo> echo(Transport transport, HttpVersionPref preference) async {
      final client = await OxHttpClient.create(
        settings: e2e.settings(transport).copyWith(httpVersionPref: preference),
      );
      e2e.harness.addTearDown(client.dispose);
      return Echo.of(await client.get(e2e.url(transport, '/echo')));
    }

    e2e.test('Should negotiate HTTP/2 with ALPN over TLS by default', () async {
      final result = await echo(Transport.http2, HttpVersionPref.all);
      expect(result.version, 'HTTP/2.0');
      expect(result.tls, isTrue);
    });

    e2e.test(
      'Should use HTTP/2 over TLS when only HTTP/2 is allowed',
      () async {
        final result = await echo(Transport.http2, HttpVersionPref.http2);
        expect(result.version, 'HTTP/2.0');
      },
    );

    e2e.test(
      'Should negotiate HTTP/1.1 over TLS when it is preferred',
      () async {
        final result = await echo(Transport.http2, HttpVersionPref.http1_1);
        expect(result.version, 'HTTP/1.1');
      },
    );

    e2e.test('Should use h2c with prior knowledge over plain TCP', () async {
      final result = await echo(Transport.h2c, HttpVersionPref.http2);
      expect(result.version, 'HTTP/2.0');
      expect(result.tls, isFalse);
    });

    e2e.test('Should use HTTP/1.1 over plain TCP by default', () async {
      final result = await echo(Transport.h2c, HttpVersionPref.all);
      expect(result.version, 'HTTP/1.1');
    });

    e2e.test(
      'Should open several HTTP/1.1 connections for concurrent requests',
      () async {
        final client = await e2e.client(Transport.http1Tls);
        final responses = await Future.wait([
          for (var i = 0; i < 4; i++)
            client.get(
              e2e.url(Transport.http1Tls, '/delay'),
              query: {'ms': '300'},
            ),
        ]);
        expect(
          responses.map(Echo.of).map((e) => e.connection).toSet(),
          hasLength(4),
        );
      },
    );

    for (final transport in [Transport.http2, Transport.h2c]) {
      e2e.group(transport.label, () {
        defineMultiplexingTests(e2e, transport);
      });
    }
  });
}
