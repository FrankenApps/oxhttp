import 'dart:convert';
import 'dart:typed_data';

import 'package:oxhttp/src/util/x509_certificate.dart';
import 'package:test/test.dart';

/// A self-signed certificate whose name has many attributes, and which is valid until a
/// year that needs the longer time format.
const _pem = '''
-----BEGIN CERTIFICATE-----
MIICfjCCAiUCFC8EPqVCFpzyNF3jWecMFhSylpxCMAoGCCqGSM49BAMCMIHAMQsw
CQYDVQQGEwJBVDENMAsGA1UECAwEV2llbjEZMBcGA1UECgwQTcO8bGxlciAmIFPD
tmhuZTENMAsGA1UECwwEVGVzdDELMAkGA1UEBRMCNDIxDjAMBgJTBAwGY3VzdG9t
MRcwFQYKCZImiZPyLGQBGRYHZXhhbXBsZTEgMB4GCSqGSIb3DQEJARYRdGVzdEBl
eGFtcGxlLnRlc3QxIDAeBgNVBAMMF2F0dHJpYnV0ZXMuZXhhbXBsZS50ZXN0MCAX
DTI2MTIyNDEzNTQzMloYDzIwODEwOTI2MTM1NDMyWjCBwDELMAkGA1UEBhMCQVQx
DTALBgNVBAgMBFdpZW4xGTAXBgNVBAoMEE3DvGxsZXIgJiBTw7ZobmUxDTALBgNV
BAsMBFRlc3QxCzAJBgNVBAUTAjQyMQ4wDAYCUwQMBmN1c3RvbTEXMBUGCgmSJomT
8ixkARkWB2V4YW1wbGUxIDAeBgkqhkiG9w0BCQEWEXRlc3RAZXhhbXBsZS50ZXN0
MSAwHgYDVQQDDBdhdHRyaWJ1dGVzLmV4YW1wbGUudGVzdDBZMBMGByqGSM49AgEG
CCqGSM49AwEHA0IABHQbco1XSaDjAYkUi1nTzT3wl0SfnCM6g0/NMlpYFYr3YqHp
id0VUzzIXDDYxNXN6pGHwamD+g+vMXpsaC0hFuEwCgYIKoZIzj0EAwIDRwAwRAIg
Qya4op9Po+NAdDN57bUOdkEYQpjl7GwyzPz3IAmaFVoCIG261p1VyRNmV5yibpZu
bhga8j9tiKyvjEhviYpONHcI
-----END CERTIFICATE-----
''';

/// Decodes [pem].
Uint8List _decode(String pem) => base64.decode(
  pem.split('\n').where((line) => !line.startsWith('-----')).join(),
);

void main() {
  test('Should parse the fields of a certificate', () {
    final certificate = DerCertificate(_decode(_pem));

    // Like dart:io, except that it escapes the umlauts.
    const name =
        '/C=AT/ST=Wien/O=Müller & Söhne/OU=Test/serialNumber=42/2.3.4=custom'
        '/DC=example/emailAddress=test@example.test/CN=attributes.example.test';
    expect(certificate.subject, name);
    expect(certificate.issuer, name);
    expect(certificate.startValidity, DateTime.utc(2026, 12, 24, 13, 54, 32));
    expect(certificate.endValidity, DateTime.utc(2081, 9, 26, 13, 54, 32));
    expect(certificate.pem, _pem);
    expect(
      certificate.sha1.map((byte) => byte.toRadixString(16).padLeft(2, '0')),
      '2F:7B:AE:BF:09:BC:9A:B0:E2:CD:06:42:72:C0:92:25:F0:52:13:29'
          .toLowerCase()
          .split(':'),
    );
  });

  test('Should reject a malformed certificate at any length', () {
    final der = _decode(_pem);
    for (var length = 0; length < der.length; length++) {
      final certificate = DerCertificate(Uint8List.sublistView(der, 0, length));
      expect(() => certificate.subject, throwsFormatException);
    }
  });

  test('Should only throw FormatExceptions for corrupt bytes', () {
    final der = _decode(_pem);
    for (var i = 0; i < der.length; i++) {
      for (final value in [0x00, 0x7f, 0x80, 0x84, 0xff]) {
        final certificate = DerCertificate(
          Uint8List.fromList(der)..[i] = value,
        );
        try {
          certificate.subject;
        } on FormatException {
          // Expected; anything else fails the test.
        }
      }
    }
  });
}
