import 'dart:convert';
import 'dart:io';

import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

// The hashes of `server.pem`, see the README of the fixtures.
const _publicKey = 'taTRY8PLLrlS1ULWFG5GNTEdwHB60FoyE+64O0sDMsI=';
const _fingerprint =
    'CA:EF:54:3C:2E:53:9F:74:A0:5B:B8:7D:26:E8:49:76:'
    '7C:E2:28:19:E5:48:86:39:3F:39:15:68:E8:1F:68:FE';

/// The hash of the public key of `ca.pem`, which issued `server.pem`.
const _caPublicKey = 'MuXROnTo2iv5QMwEkHe9ez2GUDteKROTFQ3mjagoVCM=';

/// Matches the exception of a rejected server certificate.
final _rejected = throwsA(isA<OxHttpInvalidCertificateException>());

void main() {
  const fixtures = 'test/fixtures/websocket';
  late String ca;
  late HttpServer server;

  setUpAll(() async {
    await OxHttp.init();
    ca = await File('$fixtures/ca.pem').readAsString();
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChain('$fixtures/server.pem')
        ..usePrivateKey('$fixtures/server.key'),
    );
    server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.close(1000);
        return;
      }
      await request.response.close();
    });
  });

  tearDownAll(() => server.close(force: true));

  /// Returns settings with [tlsSettings] that resolve `wrong.test`, a name the
  /// certificate does not cover, to the server.
  ClientSettings settings(TlsSettings tlsSettings) => ClientSettings(
    proxySettings: const ProxySettings.noProxy(),
    dnsSettings: const DnsSettings.static(
      overrides: {
        'wrong.test': ['127.0.0.1'],
      },
    ),
    tlsSettings: tlsSettings,
  );

  /// Sends a request to the server as [host] with a new client.
  Future<void> get(TlsSettings tlsSettings, {String host = 'localhost'}) async {
    final client = await OxHttpClient.create(settings: settings(tlsSettings));
    addTearDown(client.dispose);
    final response = await client.get('https://$host:${server.port}/');
    expect(response.statusCode, 200);
  }

  group('without root certificates', () {
    final hexFingerprint = _fingerprint.replaceAll(':', '').toLowerCase();
    for (final (name, pin) in [
      ('public key', const CertificatePin.publicKey(_publicKey)),
      ('prefixed key', const CertificatePin.publicKey('sha256/$_publicKey')),
      ('fingerprint', const CertificatePin.certificate(_fingerprint)),
      ('hexadecimal', CertificatePin.certificate(hexFingerprint)),
    ]) {
      test('Should trust a server by its pin alone: $name', () async {
        await get(
          TlsSettings(
            rootCertSource: RootCertSource.none,
            certificatePins: [pin],
          ),
          host: 'wrong.test',
        );
      });
    }

    test('Should reject every server without pins', () async {
      await expectLater(
        get(const TlsSettings(rootCertSource: RootCertSource.none)),
        _rejected,
      );
    });

    test('Should reject other servers and report their hashes', () async {
      await expectLater(
        get(
          const TlsSettings(
            rootCertSource: RootCertSource.none,
            certificatePins: [
              // The kinds must not be mixed up.
              CertificatePin.certificate(_publicKey),
              CertificatePin.publicKey(_fingerprint),
              CertificatePin.publicKey(_caPublicKey),
            ],
          ),
        ),
        throwsA(
          isA<OxHttpInvalidCertificateException>().having(
            (e) => e.message,
            'message',
            allOf(
              contains(hexFingerprint),
              contains(
                base64
                    .decode(_publicKey)
                    .map((e) => e.toRadixString(16).padLeft(2, '0'))
                    .join(),
              ),
            ),
          ),
        ),
      );
    });
  });

  for (final source in RootCertSource.values) {
    test('Should verify pins in addition to custom roots: $source', () async {
      /// Returns settings trusting the issuer of the certificate and [pins].
      TlsSettings tls(List<CertificatePin> pins) => TlsSettings(
        rootCertSource: source,
        trustedRootCertificates: [ca],
        certificatePins: pins,
      );
      const pin = CertificatePin.publicKey(_publicKey);
      const backup = CertificatePin.publicKey(_caPublicKey);

      await get(tls([backup, pin]));
      await expectLater(get(tls([backup])), _rejected);
      await expectLater(get(tls([pin]), host: 'wrong.test'), _rejected);
    });
  }

  for (final source in [RootCertSource.webpki, RootCertSource.platform]) {
    test('Should reject a pinned but untrusted server: $source', () async {
      await expectLater(
        get(
          TlsSettings(
            rootCertSource: source,
            certificatePins: const [CertificatePin.publicKey(_publicKey)],
          ),
        ),
        _rejected,
      );
    });
  }

  test('Should apply to WebSockets', () async {
    /// Connects trusting only the public key with the hash [pin].
    Future<OxWebSocketConnection> connect(String pin) =>
        OxWebSocketConnection.connect(
          'wss://localhost:${server.port}',
          settings: settings(
            TlsSettings(
              rootCertSource: RootCertSource.none,
              certificatePins: [CertificatePin.publicKey(pin)],
            ),
          ),
        );

    final connection = await connect(_publicKey);
    await connection.done;
    expect(connection.closeCode, 1000);
    await expectLater(
      connect(_caPublicKey),
      throwsA(isA<OxWebSocketException>()),
    );
  });

  test('Should reject pins with disabled verification', () async {
    await expectLater(
      OxHttpClient.create(
        settings: const ClientSettings(
          tlsSettings: TlsSettings(
            verifyCertificates: false,
            certificatePins: [CertificatePin.publicKey(_publicKey)],
          ),
        ),
      ),
      throwsA(isA<OxHttpClientCreationException>()),
    );
  });

  for (final hash in [
    '',
    'sha256/',
    'AAAA',
    'not a hash',
    '$_fingerprint:00',
  ]) {
    test('Should reject the malformed pin "$hash"', () async {
      await expectLater(
        OxHttpClient.create(
          settings: ClientSettings(
            tlsSettings: TlsSettings(
              certificatePins: [CertificatePin.publicKey(hash)],
            ),
          ),
        ),
        throwsArgumentError,
      );
    });
  }
}
