import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Progress callbacks for bodies of unknown length over every transport.
void defineProgressTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.test(
      'Should end the progress with all bytes over ${transport.label}',
      () async {
        final client = await e2e.client(transport);
        final sent = <(int, int)>[];
        final received = <(int, int)>[];

        await client.post(
          e2e.url(transport, '/echo'),
          body: HttpBody.stream(
            Stream.fromIterable([
              [1, 2, 3],
              [4, 5, 6, 7],
            ]),
          ),
          onSendProgress: (count, total) => sent.add((count, total)),
        );
        final response = await client.getBytes(
          e2e.url(transport, '/stream'),
          query: {
            'id': 'progress-${transport.name}',
            'chunks': '5',
            // Shorter than the minimum time between two notifications.
            'interval_ms': '5',
          },
          onReceiveProgress: (count, total) => received.add((count, total)),
        );

        expect(sent.last, (7, 7));
        expect(received.first.$2, -1);
        expect(received.last, (response.body.length, response.body.length));
      },
    );
  }
}
