import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Trusting the server's CA, which no platform trusts, or its public key over every
/// TLS transport.
void defineCustomCaTests(E2eContext e2e) {
  for (final transport in Transport.values.where((t) => t.secure)) {
    e2e.group('Custom CA over ${transport.label}', () {
      /// Requests `/echo` on [host] with [tlsSettings].
      Future<Echo> get(TlsSettings? tlsSettings, {String? host}) async {
        final client = await OxHttpClient.create(
          settings: e2e.settingsWithTls(transport, tlsSettings),
        );
        e2e.harness.addTearDown(client.dispose);
        return Echo.of(
          await client.get(e2e.url(transport, '/echo', host: host)),
        );
      }

      e2e.test('Should trust the custom CA as the only root', () async {
        final echo = await get(
          TlsSettings(
            rootCertSource: RootCertSource.none,
            trustedRootCertificates: [e2e.server.caPem],
          ),
        );
        expect(echo.tls, isTrue);
        expect(echo.version, transport.serverVersion);
      });

      e2e.test(
        'Should trust the custom CA in addition to the Mozilla roots',
        () async {
          final echo = await get(
            TlsSettings(trustedRootCertificates: [e2e.server.caPem]),
          );
          expect(echo.tls, isTrue);
        },
      );

      e2e.test(
        'Should trust the custom CA in addition to the platform roots',
        () async {
          final echo = await get(
            TlsSettings(
              rootCertSource: RootCertSource.platform,
              trustedRootCertificates: [e2e.server.caPem],
            ),
          );
          expect(echo.tls, isTrue);
        },
      );

      e2e.test('Should verify the host name against the certificate', () async {
        final echo = await get(e2e.trustServerCa, host: 'www.example.test');
        expect(echo.tls, isTrue);
        await expectLater(
          get(e2e.trustServerCa, host: 'wrong.test'),
          throwsA(isA<OxHttpInvalidCertificateException>()),
        );
      });

      for (final (name, settings) in [
        ('without TLS settings', null),
        ('with the Mozilla roots', const TlsSettings()),
        (
          'with the platform roots',
          const TlsSettings(rootCertSource: RootCertSource.platform),
        ),
      ]) {
        e2e.test('Should reject the server certificate $name', () async {
          await expectLater(
            get(settings),
            throwsA(isA<OxHttpInvalidCertificateException>()),
          );
        });
      }

      e2e.test(
        'Should reject a certificate whose CA is not the trusted one',
        () async {
          await expectLater(
            get(
              TlsSettings(
                rootCertSource: RootCertSource.none,
                trustedRootCertificates: [e2e.server.unrelatedCaPem],
              ),
            ),
            throwsA(isA<OxHttpInvalidCertificateException>()),
          );
        },
      );

      e2e.test('Should trust a pinned public key without roots', () async {
        final echo = await get(
          TlsSettings(
            rootCertSource: RootCertSource.none,
            certificatePins: [
              CertificatePin.publicKey(e2e.server.publicKeySha256),
            ],
          ),
        );
        expect(echo.version, transport.serverVersion);
      });

      for (final source in [RootCertSource.none, RootCertSource.platform]) {
        e2e.test(
          'Should require a pin in addition to the custom CA with $source',
          () async {
            /// Trusts the custom CA and the public key with the hash [pin].
            TlsSettings pinned(String pin) => TlsSettings(
              rootCertSource: source,
              trustedRootCertificates: [e2e.server.caPem],
              certificatePins: [CertificatePin.publicKey(pin)],
            );
            final echo = await get(pinned(e2e.server.publicKeySha256));
            expect(echo.version, transport.serverVersion);
            await expectLater(
              get(pinned('00' * 32)),
              throwsA(isA<OxHttpInvalidCertificateException>()),
            );
          },
        );
      }

      e2e.test(
        'Should accept any certificate if verification is disabled',
        () async {
          final echo = await get(
            const TlsSettings(verifyCertificates: false),
            host: 'wrong.test',
          );
          expect(echo.tls, isTrue);
        },
      );
    });
  }
}
