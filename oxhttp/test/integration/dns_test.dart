import 'dart:io';

import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

void main() {
  /// Creates a client resolving host names with [resolver].
  Future<OxHttpClient> createClient(
    Future<List<String>> Function(String host) resolver,
  ) async {
    final client = await OxHttpClient.create(
      settings: ClientSettings(
        proxySettings: const ProxySettings.noProxy(),
        dnsSettings: DnsSettings.dynamic(resolver: resolver),
      ),
    );
    addTearDown(client.dispose);
    return client;
  }

  setUpAll(OxHttp.init);

  test('Should resolve host names with the Dart resolver', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) => request.response.close());
    final hosts = <String>[];
    final client = await createClient((host) async {
      hosts.add(host);
      return ['127.0.0.1'];
    });

    final response = await client.get('http://oxhttp.test:${server.port}/');

    expect(response.statusCode, 200);
    expect(hosts, ['oxhttp.test']);
  });

  group('IPv6 addresses', () {
    late HttpServer server;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv6, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) => request.response.close());
    });

    for (final address in ['::1', '[::1]']) {
      test('Should accept $address in every setting', () async {
        for (final settings in [
          DnsSettings.static(
            overrides: {
              'oxhttp.test': [address],
            },
          ),
          DnsSettings.static(fallback: address),
          DnsSettings.dynamic(resolver: (_) async => ['invalid', address]),
        ]) {
          final client = await OxHttpClient.create(
            settings: ClientSettings(
              proxySettings: const ProxySettings.noProxy(),
              dnsSettings: settings,
            ),
          );
          addTearDown(client.dispose);
          final response = await client.get(
            'http://oxhttp.test:${server.port}/',
          );
          expect(response.statusCode, 200);
        }
      });
    }
  });

  test('Should reject an override that is no IP address', () async {
    await expectLater(
      OxHttpClient.create(
        settings: const ClientSettings(
          dnsSettings: DnsSettings.static(
            overrides: {
              'oxhttp.test': ['localhost'],
            },
          ),
        ),
      ),
      throwsA(
        isA<OxHttpClientCreationException>().having(
          (e) => e.message,
          'message',
          'Invalid IP address: "localhost"',
        ),
      ),
    );
  });

  // The error became a panic in Rust, which aborted the whole process.
  test('Should fail the request if the Dart resolver throws', () async {
    final client = await createClient(
      (host) async => throw StateError('no record for $host'),
    );

    for (var i = 0; i < 2; i++) {
      await expectLater(
        client.get('http://oxhttp.test/'),
        throwsA(
          isA<OxHttpConnectionException>().having(
            (e) => e.toString(),
            'toString()',
            allOf(
              contains('The DNS resolver failed: Bad state: no record for'),
              isNot(contains('dns_test.dart')),
            ),
          ),
        ),
      );
    }
  });
}
