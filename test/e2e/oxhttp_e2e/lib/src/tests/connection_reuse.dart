import 'package:matcher/expect.dart';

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
  }
}
