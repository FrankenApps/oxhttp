import 'package:oxhttp/oxhttp.dart';

/// The address, ports and CA certificate of a running test server
/// (`test/e2e/server`).
class E2eServer {
  /// The IP address the device under test reaches the server at, e.g.
  /// `10.0.2.2` from an Android emulator.
  final String host;

  /// The port of plain HTTP/1.1, h2c and `ws://`.
  final int httpPort;

  /// The port of HTTP/1.1 and HTTP/2 over TLS, and `wss://`.
  final int httpsPort;

  /// The UDP port of HTTP/3.
  final int h3Port;

  /// The PEM of the CA that signed the server certificate; not trusted by any
  /// platform, so every TLS test depends on trusting it explicitly.
  final String caPem;

  /// The PEM of a CA that signed nothing the server uses.
  final String unrelatedCaPem;

  /// The SHA-256 hash of the server's public key in hexadecimal.
  final String publicKeySha256;

  /// Creates the description of a server.
  const E2eServer({
    required this.host,
    required this.httpPort,
    required this.httpsPort,
    required this.h3Port,
    required this.caPem,
    required this.unrelatedCaPem,
    required this.publicKeySha256,
  });

  /// Parses the JSON the server prints on start and serves at `/info`.
  factory E2eServer.fromInfo(String host, Map<String, Object?> info) =>
      E2eServer(
        host: host,
        httpPort: info['httpPort'] as int,
        httpsPort: info['httpsPort'] as int,
        h3Port: info['h3Port'] as int,
        caPem: info['ca'] as String,
        unrelatedCaPem: info['unrelatedCa'] as String,
        publicKeySha256: info['publicKeySha256'] as String,
      );

  /// Asks the server at [host]:[httpPort] for its other ports and its CA, so
  /// that a device only needs to know the plain HTTP address.
  static Future<E2eServer> fetch(String host, int httpPort) async {
    final response = await OxHttp.get(
      'http://$host:$httpPort/info',
      settings: const ClientSettings(proxySettings: ProxySettings.noProxy()),
    );
    return E2eServer.fromInfo(
      host,
      response.bodyToJson as Map<String, Object?>,
    );
  }

  @override
  String toString() =>
      'E2eServer($host, http: $httpPort, https: $httpsPort, h3: $h3Port)';
}
