import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

  /// Settings the Rust side cannot turn into a client, by what is invalid.
  final invalid = {
    'proxy URL': const ClientSettings(
      proxySettings: ProxySettings.proxy('not a url'),
    ),
    'DNS override': ClientSettings(
      dnsSettings: DnsSettings.static(
        overrides: {
          'example.test': ['not an ip'],
        },
      ),
    ),
    for (final source in RootCertSource.values)
      'root certificate in addition to ${source.name}': ClientSettings(
        tlsSettings: TlsSettings(
          rootCertSource: source,
          trustedRootCertificates: const ['not a certificate'],
        ),
      ),
    'root certificate in addition to pins': ClientSettings(
      tlsSettings: TlsSettings(
        trustedRootCertificates: const ['not a certificate'],
        certificatePins: [CertificatePin.certificate('00' * 32)],
      ),
    ),
    'client certificate': const ClientSettings(
      tlsSettings: TlsSettings(
        clientCertificate: ClientCertificate(
          certificate: 'not a certificate',
          privateKey: 'not a key',
        ),
      ),
    ),
  };

  for (final MapEntry(key: what, value: settings) in invalid.entries) {
    test('Should throw a creation exception for an invalid $what', () async {
      final matcher = throwsA(
        isA<OxHttpClientCreationException>().having(
          (e) => e.message,
          'message',
          isNotEmpty,
        ),
      );
      await expectLater(OxHttpClient.create(settings: settings), matcher);
      expect(() => OxHttpClient.createSync(settings: settings), matcher);
    });
  }

  test(
    'Should share OxException with request and WebSocket exceptions',
    () async {
      await expectLater(
        OxHttpClient.create(settings: invalid['proxy URL']),
        throwsA(
          isA<OxException>().having((e) => e, 'is Exception', isA<Exception>()),
        ),
      );
      final request = HttpRequest(url: 'https://example.test');
      expect(OxHttpCancelException(request), isA<OxException>());
      expect(
        const OxWebSocketException(
          kind: OxWebSocketErrorKind.closed,
          message: 'closed',
        ),
        isA<OxException>(),
      );
    },
  );

  test('Should create a client from valid settings', () async {
    final client = await OxHttpClient.create(
      settings: const ClientSettings(proxySettings: ProxySettings.noProxy()),
    );
    client.dispose();
  });
}
