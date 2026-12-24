import 'dart:io' show HttpException, SocketException;

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Connections lost, and responses broken off by the server, over every transport.
void defineConnectionLossTests(E2eContext e2e) {
  /// Matches the exception of a lost connection that contains a cause.
  final throwsConnectionLost = throwsA(
    isA<OxHttpConnectionException>()
        .having(
          (e) => e.message,
          'message',
          allOf(
            isNotEmpty,
            isNot(contains('error decoding response body')),
            isNot(contains('STREAM_')),
            isNot(contains('backtrace')),
          ),
        )
        .having((e) => e.wasConnected, 'wasConnected', isTrue),
  );

  for (final transport in Transport.values) {
    e2e.group('Connection loss over ${transport.label}', () {
      e2e.test('Should report a failed DNS lookup', () async {
        final client = await OxHttpClient.create(
          settings: e2e
              .settings(transport)
              .copyWith(
                dnsSettings: DnsSettings.dynamic(
                  resolver: (host) async => throw StateError('no such host'),
                ),
              ),
        );
        e2e.harness.addTearDown(client.dispose);
        await expectLater(
          client.get(e2e.url(transport, '/echo', host: 'example.test')),
          throwsA(
            isA<OxHttpConnectionException>()
                .having((e) => e.message, 'message', contains('no such host'))
                .having((e) => e.wasConnected, 'wasConnected', isFalse),
          ),
        );
      });

      e2e.test('Should report a loss before the response begins', () async {
        final client = await e2e.client(transport);
        await expectLater(
          client.get(
            e2e.url(transport, '/abort'),
            query: const {'chunks': '0'},
          ),
          throwsConnectionLost,
        );
        final echo = Echo.of(await client.get(e2e.url(transport, '/echo')));
        expect(echo.version, transport.serverVersion);
      });

      e2e.test('Should throw the exceptions of dart:io', () async {
        final client = await IoCompatibleClient.create(
          settings: e2e.settings(transport),
        );
        e2e.harness.addTearDown(client.close);
        final url = Uri.parse(e2e.url(transport, '/abort'));

        final request = await client.getUrl(
          url.replace(queryParameters: {'chunks': '0'}),
        );
        await expectLater(request.close(), throwsA(isA<HttpException>()));
        final response = await (await client.getUrl(url)).close();
        await expectLater(
          response.drain<void>(),
          throwsA(isA<HttpException>()),
        );
        final unknown = await client.getUrl(
          url.replace(host: 'oxhttp.invalid'),
        );
        await expectLater(unknown.close(), throwsA(isA<SocketException>()));
      });

      for (final scope in ['connection', 'response']) {
        e2e.test('Should report a lost $scope while reading', () async {
          final client = await e2e.client(transport);
          final url = e2e.url(transport, '/abort');
          final query = {'scope': scope};
          await expectLater(
            client.get(url, query: query),
            throwsConnectionLost,
          );
          await expectLater(
            client.getBytes(url, query: query, onReceiveProgress: (_, _) {}),
            throwsConnectionLost,
          );

          final response = await client.getStream(url, query: query);
          final received = <int>[];
          await expectLater(
            response.body.forEach(received.addAll),
            throwsConnectionLost,
          );
          expect(String.fromCharCodes(received), 'chunk 0\n');
        });
      }
    });
  }
}
