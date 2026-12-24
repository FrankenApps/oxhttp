import 'dart:convert';

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Requests through the server as an HTTP proxy, which forwards every host to itself.
void defineProxyTests(E2eContext e2e) {
  /// Creates a client that trusts the server and uses [proxy].
  Future<OxHttpClient> createClient(
    ProxySettings proxy, {
    HttpVersionPref version = HttpVersionPref.all,
  }) async {
    final client = await OxHttpClient.create(
      settings: ClientSettings(
        httpVersionPref: version,
        proxySettings: proxy,
        tlsSettings: e2e.trustServerCa,
        timeoutSettings: const TimeoutSettings(timeout: Duration(seconds: 30)),
      ),
    );
    e2e.harness.addTearDown(client.dispose);
    return client;
  }

  for (final (name, enabled, proxy) in [
    (
      'a proxy URL',
      true,
      () => ProxySettings.proxy(e2e.url(Transport.http1, '')),
    ),
    ('the system proxy', e2e.isSystemProxy, ProxySettings.system),
  ]) {
    if (!enabled) {
      continue;
    }

    // DNS does not know the host, so only the proxy can answer.
    e2e.group('Requests to example.test through $name', () {
      for (final (label, scheme, version, expected) in [
        ('http', 'http', HttpVersionPref.all, HttpVersion.http1_1),
        ('https', 'https', HttpVersionPref.http1_1, HttpVersion.http1_1),
        ('HTTP/2', 'https', HttpVersionPref.all, HttpVersion.http2),
      ]) {
        e2e.test('Should be sent over $label', () async {
          final client = await createClient(proxy(), version: version);
          for (var i = 0; i < 2; i++) {
            final response = await client.post(
              '$scheme://example.test/echo?a=b',
              body: const HttpBody.text('body'),
            );
            final echo = Echo.of(response);
            expect(response.version, expected);
            expect(echo.path, '/echo');
            expect(echo.rawQuery, 'a=b');
            expect(echo.body, 'body');
            expect(echo.tls, scheme == 'https');
          }
        });
      }

      for (final scheme in ['ws', 'wss']) {
        e2e.test('Should open a $scheme connection', () async {
          final client = await createClient(proxy());
          final connection = await client.connectWebSocket(
            '$scheme://example.test/ws',
          );
          e2e.harness.addTearDown(() async {
            connection.abort();
            await connection.done;
          });
          final hello = await connection.stream.first as OxWebSocketText;
          final handshake = jsonDecode(hello.text) as Map<String, Object?>;
          expect(handshake['path'], '/ws');
        });
      }
    });
  }

  e2e.test('Should not use the proxy for excluded hosts', () async {
    final client = await createClient(
      ProxySettings.proxy(
        e2e.url(Transport.http1, ''),
        noProxy: const ['example.test'],
      ),
    );
    await expectLater(
      client.get('http://www.example.test/echo'),
      throwsA(isA<OxHttpConnectionException>()),
    );
    await client.get('http://other.test/echo');
  });

  e2e.test('Should reach the server with the system settings', () async {
    final client = await createClient(const ProxySettings.system());
    for (final transport in [Transport.http1, Transport.http2]) {
      Echo.of(await client.get(e2e.url(transport, '/echo')));
    }
  });
}
