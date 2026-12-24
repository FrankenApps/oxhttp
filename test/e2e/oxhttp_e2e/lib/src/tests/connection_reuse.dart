import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Reuse of idle connections over every transport.
void defineConnectionReuseTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.test(
      'Should reuse an idle connection over ${transport.label}',
      () async {
        final client = await e2e.client(transport);
        final connections = <int>{};
        for (var i = 0; i < 3; i++) {
          final response = await client.get(e2e.url(transport, '/echo'));
          connections.add(Echo.of(response).connection);
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        expect(connections, hasLength(1));
      },
    );

    e2e.test(
      'Should not interrupt a response on a connection past the idle timeout '
      'over ${transport.label}',
      () async {
        for (final pool in [
          const PoolSettings(idleTimeout: Duration(milliseconds: 100)),
          const PoolSettings(maxIdlePerHost: 0),
        ]) {
          final client = await e2e.client(transport, poolSettings: pool);
          final response = await client.getStream(
            e2e.url(transport, '/stream?id=pool&chunks=10&interval_ms=100'),
          );
          final body = response.body.toList();
          for (var i = 0; i < 2; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 300));
            await client.get(e2e.url(transport, '/echo'));
          }
          expect(await body, isNotEmpty);
        }
      },
    );

    for (final (name, pool) in [
      (
        'after the idle timeout',
        const PoolSettings(idleTimeout: Duration(milliseconds: 100)),
      ),
      ('without idle connections', const PoolSettings(maxIdlePerHost: 0)),
    ]) {
      e2e.test(
        // The pool settings do not apply to HTTP/3.
        'Should ${transport == Transport.http3 ? 'still reuse a' : 'open a new'} '
        'connection $name over ${transport.label}',
        () async {
          final client = await e2e.client(transport, poolSettings: pool);
          final connections = <int>{};
          for (var i = 0; i < 3; i++) {
            final response = await client.get(e2e.url(transport, '/echo'));
            connections.add(Echo.of(response).connection);
            await Future<void>.delayed(const Duration(milliseconds: 400));
          }
          expect(connections, hasLength(transport == Transport.http3 ? 1 : 3));
        },
      );
    }
  }
}
