import 'dart:async';

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';
import 'package:oxhttp_e2e/src/tests/protocol.dart';

/// Matches the exception of a cancelled request.
final _cancelled = throwsA(isA<OxHttpCancelException>());

/// Cancelling requests with an abort trigger or by disposing the client, and
/// checking on the server that the transfer really stopped.
void defineCancellationTests(E2eContext e2e) {
  for (final transport in [
    Transport.http1,
    Transport.http1Tls,
    Transport.h2c,
    Transport.http2,
    Transport.http3,
  ]) {
    e2e.group('Cancellation over ${transport.label}', () {
      /// Polls the server until it reports the stream [id] as aborted.
      Future<Map<String, Object?>> awaitServerAbort(
        OxHttpClient client,
        String id,
      ) async {
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (true) {
          final stats =
              (await client.get(
                    e2e.url(transport, '/stream-stats'),
                    query: {'id': id},
                  )).bodyToJson
                  as Map<String, Object?>;
          if (stats['aborted'] == true || DateTime.now().isAfter(deadline)) {
            return stats;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }

      e2e.test(
        'Should cancel a request waiting for the response head',
        () async {
          final client = await e2e.client(transport);
          final stopwatch = Stopwatch()..start();
          await expectLater(
            client.get(
              e2e.url(transport, '/delay'),
              query: {'ms': '20000'},
              abortTrigger: Future.delayed(const Duration(milliseconds: 200)),
            ),
            _cancelled,
          );
          expect(stopwatch.elapsed, lessThan(const Duration(seconds: 10)));
        },
      );

      e2e.test(
        'Should cancel a request whose trigger already completed',
        () async {
          final client = await e2e.client(transport);
          await expectLater(
            client.get(
              e2e.url(transport, '/delay'),
              abortTrigger: Future.value(),
            ),
            _cancelled,
          );
        },
      );

      e2e.test('Should cancel all requests sharing a trigger', () async {
        final client = await e2e.client(transport);
        // Over HTTP/3, a request fails if the one whose connection it waits for is cancelled:
        // see "Limitations of reqwest" in the README. Let them use an open connection.
        await client.get(e2e.url(transport, '/echo'));
        final trigger = Completer<void>();
        final requests = [
          for (var i = 0; i < 3; i++)
            client.get(
              e2e.url(transport, '/delay'),
              query: {'ms': '20000'},
              abortTrigger: trigger.future,
            ),
        ];
        await Future<void>.delayed(const Duration(milliseconds: 200));
        trigger.complete();
        // Expect all at once: awaiting them one by one leaves the later
        // failures unhandled.
        await Future.wait([
          for (final request in requests) expectLater(request, _cancelled),
        ]);
      });

      e2e.test(
        'Should cancel a streamed body and stop the server sending it',
        () async {
          final client = await e2e.client(transport);
          final id = uniqueId(transport);
          final trigger = Completer<void>();
          final response = await client.getStream(
            e2e.url(transport, '/stream'),
            query: {'id': id, 'chunks': '1000', 'interval_ms': '20'},
            abortTrigger: trigger.future,
          );
          final received = <List<int>>[];
          final done = Completer<Object?>();
          response.body.listen(
            (chunk) {
              received.add(chunk);
              if (!trigger.isCompleted) trigger.complete();
            },
            onError: (Object e) {
              if (!done.isCompleted) done.complete(e);
            },
            onDone: () {
              if (!done.isCompleted) done.complete(null);
            },
          );
          expect(await done.future, isA<OxHttpCancelException>());
          expect(received, isNotEmpty);

          final stats = await awaitServerAbort(client, id);
          expect(stats['aborted'], isTrue, reason: '$stats');
          expect(stats['completed'], isFalse, reason: '$stats');
        },
      );

      e2e.test('Should stop the server sending when the body subscription is cancelled', () async {
        final client = await e2e.client(transport);
        final id = uniqueId(transport);
        final response = await client.getStream(
          e2e.url(transport, '/stream'),
          query: {'id': id, 'chunks': '1000', 'interval_ms': '20'},
        );
        await response.body.first;

        final stats = await awaitServerAbort(client, id);
        expect(stats['aborted'], isTrue, reason: '$stats');
        expect(stats['completed'], isFalse, reason: '$stats');
      });

      e2e.test(
        'Should stop reading while the body subscription is paused',
        () async {
          const chunks = 1024;
          const chunkBytes = 32 * 1024;
          final client = await e2e.client(transport);
          final id = uniqueId(transport);
          final response = await client.getStream(
            e2e.url(transport, '/stream'),
            query: {
              'id': id,
              'chunks': '$chunks',
              'interval_ms': '0',
              'chunk_bytes': '$chunkBytes',
            },
          );

          /// Returns the number of chunks the server has sent.
          Future<int> chunksSent() async {
            // Over the same connection, which the paused body must not block.
            final stats = await client.get(
              e2e.url(transport, '/stream-stats'),
              query: {'id': id},
            );
            return (stats.bodyToJson as Map<String, Object?>)['chunksSent']!
                as int;
          }

          var received = 0;
          final done = Completer<void>();
          final subscription = response.body.listen(
            (chunk) => received += chunk.length,
            onDone: done.complete,
          );
          subscription.pause();

          var previous = -1;
          var sent = await chunksSent();
          while (sent != previous) {
            previous = sent;
            await Future<void>.delayed(const Duration(milliseconds: 300));
            sent = await chunksSent();
          }
          expect(sent, lessThan(chunks));

          subscription.resume();
          await done.future;
          expect(received, chunks * chunkBytes);
        },
      );

      e2e.test(
        'Should cancel running requests when the client is disposed',
        () async {
          final client = await OxHttpClient.create(
            settings: e2e.settings(transport),
          );
          final request = client.get(
            e2e.url(transport, '/delay'),
            query: {'ms': '20000'},
          );
          await Future<void>.delayed(const Duration(milliseconds: 200));
          client.dispose(cancelRunningRequests: true);
          await expectLater(request, _cancelled);
        },
      );

      e2e.test(
        'Should keep the client usable after a cancelled request',
        () async {
          final client = await e2e.client(transport);
          await expectLater(
            client.get(
              e2e.url(transport, '/delay'),
              query: {'ms': '20000'},
              abortTrigger: Future.delayed(const Duration(milliseconds: 100)),
            ),
            _cancelled,
          );
          final echo = Echo.of(await client.get(e2e.url(transport, '/echo')));
          expect(echo.version, transport.serverVersion);
        },
      );
    });
  }
}
