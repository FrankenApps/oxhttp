import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/harness.dart';
import 'package:oxhttp_e2e/src/server.dart';

/// A way of reaching the test server: HTTP version and plain or TLS.
enum Transport {
  /// HTTP/1.1 over plain TCP.
  http1('HTTP/1.1', HttpVersionPref.http1_1, HttpVersion.http1_1, false),

  /// HTTP/2 over plain TCP with prior knowledge (h2c).
  h2c('h2c', HttpVersionPref.http2, HttpVersion.http2, false),

  /// HTTP/1.1 over TLS, negotiated with ALPN.
  http1Tls(
    'HTTP/1.1 over TLS',
    HttpVersionPref.http1_1,
    HttpVersion.http1_1,
    true,
  ),

  /// HTTP/2 over TLS, negotiated with ALPN from the default preference.
  http2('HTTP/2 over TLS', HttpVersionPref.all, HttpVersion.http2, true),

  /// HTTP/3 over QUIC with prior knowledge.
  http3('HTTP/3', HttpVersionPref.http3, HttpVersion.http3, true);

  /// The name used in test descriptions.
  final String label;

  /// The client preference that selects this transport.
  final HttpVersionPref preference;

  /// The version the response must report.
  final HttpVersion version;

  /// Whether the connection uses TLS.
  final bool secure;

  const Transport(this.label, this.preference, this.version, this.secure);

  /// The version as the server reports it in `/echo`.
  String get serverVersion => switch (version) {
    HttpVersion.http2 => 'HTTP/2.0',
    HttpVersion.http3 => 'HTTP/3.0',
    _ => 'HTTP/1.1',
  };
}

/// The host names the clients resolve to the server, for cookie domains and
/// certificate host name checks. The certificate covers `example.test` and
/// `*.example.test`, but not the others.
const testHosts = [
  'example.test',
  'www.example.test',
  'wrong.test',
  'shop.co.uk',
  'bank.co.uk',
];

/// Gives the tests access to the harness, the server and client factories.
class E2eContext {
  /// The functions of the test framework.
  final TestHarness harness;

  /// Locates or starts the server; called once before all tests.
  final Future<E2eServer> Function() _locate;

  /// Whether the server is the proxy in the settings of the operating system.
  final bool isSystemProxy;

  E2eServer? _server;

  /// Creates a context that obtains the server from [_locate].
  E2eContext(this.harness, this._locate, {this.isSystemProxy = false});

  /// The server; only available inside tests.
  E2eServer get server =>
      _server ?? (throw StateError('The server is not located yet'));

  /// Locates the server; called by the suite before all tests.
  Future<void> locateServer() async => _server = await _locate();

  /// Declares a group, see [TestHarness.group].
  void group(String description, void Function() body) =>
      harness.group(description, body);

  /// Declares a test, see [TestHarness.test].
  void test(String description, dynamic Function() body) =>
      harness.test(description, body);

  /// Returns the port of [transport].
  int port(Transport transport) => transport == Transport.http3
      ? server.h3Port
      : transport.secure
      ? server.httpsPort
      : server.httpPort;

  /// Returns the URL of [path] (including any query) over [transport], at
  /// [host] or else the server's IP address.
  String url(Transport transport, String path, {String? host}) =>
      '${transport.secure ? 'https' : 'http'}://${host ?? server.host}'
      ':${port(transport)}$path';

  /// TLS settings that trust only the server's CA.
  TlsSettings get trustServerCa => TlsSettings(
    rootCertSource: RootCertSource.none,
    trustedRootCertificates: [server.caPem],
  );

  /// Settings for [transport]: no system proxy, [testHosts] resolved to the
  /// server, a 30 s timeout against hangs, and by default only the server's
  /// CA trusted.
  ClientSettings settings(
    Transport transport, {
    TlsSettings? tlsSettings,
    CookieSettings? cookieSettings,
    String? userAgent,
    String? baseUrl,
    PoolSettings? poolSettings,
    HttpHeaders? defaultHeaders,
    bool decompress = true,
  }) => settingsWithTls(
    transport,
    tlsSettings ?? trustServerCa,
    cookieSettings: cookieSettings,
    userAgent: userAgent,
    baseUrl: baseUrl,
    poolSettings: poolSettings,
    defaultHeaders: defaultHeaders,
    decompress: decompress,
  );

  /// Like [settings], but with exactly [tlsSettings]; null leaves TLS to the
  /// defaults of the client.
  ClientSettings settingsWithTls(
    Transport transport,
    TlsSettings? tlsSettings, {
    CookieSettings? cookieSettings,
    String? userAgent,
    String? baseUrl,
    PoolSettings? poolSettings,
    HttpHeaders? defaultHeaders,
    bool decompress = true,
  }) => ClientSettings(
    httpVersionPref: transport.preference,
    proxySettings: const ProxySettings.noProxy(),
    dnsSettings: DnsSettings.static(
      overrides: {
        for (final host in testHosts) host: [server.host],
      },
    ),
    timeoutSettings: const TimeoutSettings(timeout: Duration(seconds: 30)),
    tlsSettings: tlsSettings,
    cookieSettings: cookieSettings,
    userAgent: userAgent,
    baseUrl: baseUrl,
    poolSettings: poolSettings,
    defaultHeaders: defaultHeaders,
    decompress: decompress,
  );

  /// Creates a client for [transport] that is disposed after the test.
  Future<OxHttpClient> client(
    Transport transport, {
    TlsSettings? tlsSettings,
    CookieSettings? cookieSettings,
    String? userAgent,
    String? baseUrl,
    PoolSettings? poolSettings,
    HttpHeaders? defaultHeaders,
    bool decompress = true,
  }) async {
    final client = await OxHttpClient.create(
      settings: settings(
        transport,
        tlsSettings: tlsSettings,
        cookieSettings: cookieSettings,
        userAgent: userAgent,
        baseUrl: baseUrl,
        poolSettings: poolSettings,
        defaultHeaders: defaultHeaders,
        decompress: decompress,
      ),
    );
    harness.addTearDown(client.dispose);
    return client;
  }
}

/// The request as the server saw it, parsed from an `/echo` response.
class Echo {
  /// The HTTP method.
  final String method;

  /// The path without the query.
  final String path;

  /// The query exactly as received, or null if the URL had none.
  final String? rawQuery;

  /// The query decoded as `application/x-www-form-urlencoded`, in order.
  final List<(String, String)> query;

  /// The headers in order with lowercase names.
  final List<(String, String)> headers;

  /// The body, decoded as UTF-8.
  final String body;

  /// The body length in bytes.
  final int bodyLength;

  /// The HTTP version, e.g. `HTTP/2.0`.
  final String version;

  /// Whether the request arrived over TLS.
  final bool tls;

  /// The number of the connection; requests with the same one shared it.
  final int connection;

  /// Parses the JSON body of [response] and checks that the server saw the
  /// same HTTP version as the client.
  factory Echo.of(HttpTextResponse response) {
    final echo = Echo._fromJson(response.bodyToJson as Map<String, Object?>);
    expect(echo.version, switch (response.version) {
      HttpVersion.http2 => 'HTTP/2.0',
      HttpVersion.http3 => 'HTTP/3.0',
      HttpVersion.http1_0 => 'HTTP/1.0',
      _ => 'HTTP/1.1',
    }, reason: 'client and server must agree on the HTTP version');
    return echo;
  }

  Echo._fromJson(Map<String, Object?> json)
    : method = json['method'] as String,
      path = json['path'] as String,
      rawQuery = json['rawQuery'] as String?,
      query = _pairs(json['query']),
      headers = _pairs(json['headers']),
      body = json['body'] as String,
      bodyLength = json['bodyLength'] as int,
      version = json['version'] as String,
      tls = json['tls'] as bool,
      connection = json['connection'] as int;

  /// Converts a JSON list of `[key, value]` lists to records.
  static List<(String, String)> _pairs(Object? json) => [
    for (final pair in json as List)
      ((pair as List)[0] as String, pair[1] as String),
  ];

  /// The values of the header [name] (lowercase) in order.
  List<String> header(String name) => [
    for (final (key, value) in headers)
      if (key == name) value,
  ];

  /// The cookies sent, as `name=value`. HTTP/2 and HTTP/3 clients may split
  /// them over several `cookie` headers, so all of them are combined.
  Set<String> get cookies => {
    for (final value in header('cookie'))
      for (final cookie in value.split(';'))
        if (cookie.trim().isNotEmpty) cookie.trim(),
  };
}
