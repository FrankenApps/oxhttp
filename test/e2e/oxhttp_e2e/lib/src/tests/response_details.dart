import 'dart:convert';
import 'dart:io' show Cookie;

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// The reason phrase, server certificate and connection of responses, and the cookies of
/// the `dart:io` adapter, over every transport.
void defineResponseDetailTests(E2eContext e2e) {
  for (final transport in Transport.values) {
    e2e.group('Response details over ${transport.label}', () {
      e2e.test('Should return the reason phrase if there is one', () async {
        final client = await e2e.client(transport);
        final response = await client.get(e2e.url(transport, '/echo'));
        expect(
          response.reasonPhrase,
          transport.version == HttpVersion.http1_1 ? 'OK' : isNull,
        );
      });

      e2e.test('Should return the certificate of the server', () async {
        final client = await e2e.client(transport);
        final response = await client.get(e2e.url(transport, '/echo'));
        final certificate = response.certificate;
        if (!transport.secure || transport == Transport.http3) {
          expect(certificate, isNull);
          return;
        }
        final now = DateTime.now();
        expect(certificate!.subject, isNotEmpty);
        expect(certificate.issuer, isNot(certificate.subject));
        expect(certificate.startValidity.isBefore(now), isTrue);
        expect(certificate.endValidity.isAfter(now), isTrue);
      });

      e2e.test('Should return the addresses of the connection', () async {
        final client = await e2e.client(transport);
        final response = await client.get(e2e.url(transport, '/echo'));
        if (transport == Transport.http3) {
          expect(response.remoteIp, isNull);
          expect(response.remotePort, isNull);
          expect(response.localPort, isNull);
          return;
        }
        expect(response.remoteIp, e2e.server.host);
        expect(response.remotePort, e2e.port(transport));
        // The server may see another port, behind the NAT of an emulator.
        expect(response.localPort, isPositive);
      });

      e2e.test('Should exchange cookies with the dart:io adapter', () async {
        final client = await IoCompatibleClient.create(
          settings: e2e.settings(transport),
        );
        e2e.harness.addTearDown(client.close);
        final url = e2e.url(transport, '/cookies?set=a%3D1&set=b%3D2');
        final request = await client.getUrl(Uri.parse(url));
        request.cookies.addAll([Cookie('c', '3'), Cookie('d', '4')]);

        final response = await request.close();

        expect(await request.done, same(response));
        expect(response.cookies.map((c) => '${c.name}=${c.value}'), [
          'a=1',
          'b=2',
        ]);
        final echo = await utf8.decodeStream(response);
        expect(echo, contains('c=3; d=4'));
      });
    });
  }
}
