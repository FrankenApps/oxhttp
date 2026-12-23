import 'dart:io';
import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

/// Failures to connect over HTTP/3, which reqwest reports differently than over TCP.
void main() {
  setUpAll(OxHttp.init);

  /// Creates an HTTP/3 client that is disposed after the test.
  Future<OxHttpClient> createClient() async {
    final client = await OxHttpClient.create(
      settings: const ClientSettings(httpVersionPref: HttpVersionPref.http3),
    );
    addTearDown(client.dispose);
    return client;
  }

  test('Should report a server that cannot be connected to', () async {
    final server = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(server.close);
    server.listen((_) {
      if (server.receive() case final packet?) {
        server.send(_rejectVersion(packet.data), packet.address, packet.port);
      }
    });
    final client = await createClient();
    final url = 'https://127.0.0.1:${server.port}/';

    // The second request waits for the connection attempt of the first one.
    await Future.wait([
      for (var i = 0; i < 2; i++)
        expectLater(client.get(url), throwsA(isA<OxHttpConnectionException>())),
    ]);
  });

  test('Should not take an http URL for a connection error', () async {
    final client = await createClient();
    await expectLater(
      client.get('http://127.0.0.1:1/'),
      throwsA(isA<OxHttpUnknownException>()),
    );
  });
}

/// Returns the answer to the first QUIC [packet] of a client from a server that supports
/// none of its versions (RFC 9000, section 17.2.1).
List<int> _rejectVersion(Uint8List packet) {
  final destinationEnd = 6 + packet[5];
  final sourceEnd = destinationEnd + 1 + packet[destinationEnd];
  return [
    0x80, 0, 0, 0, 0, //
    // The connection IDs of the client, swapped and with their lengths.
    ...packet.sublist(destinationEnd, sourceEnd),
    ...packet.sublist(5, destinationEnd),
    0x1a, 0x2a, 0x3a, 0x4a, // A reserved version.
  ];
}
