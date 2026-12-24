import 'dart:async';
import 'dart:io';

import 'package:oxhttp/src/client/io/io_request.dart';
import 'package:oxhttp/src/client/ox_http_client.dart';
import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/model/settings.dart';

/// An HTTP client that is compatible with dart:io package.
/// This minimizes the changes needed to switch from dart:io to `oxhttp`
/// and also avoids vendor lock-in.
///
/// Like [HttpClient], it returns 4xx and 5xx responses instead of throwing,
/// whatever the value of [ClientSettings.throwOnStatusCode].
///
/// It also throws the same exceptions: a [SocketException] if there is no connection or a
/// timeout expires, a [HandshakeException] if the certificate is rejected, a
/// [RedirectException] if there are too many redirects and an [HttpException] otherwise.
/// Each is also the `OxHttpException` that an [OxHttpClient] throws.
class IoCompatibleClient implements HttpClient {
  /// The actual client that is used to make requests.
  final OxHttpClient client;

  /// Wraps [client].
  IoCompatibleClient._(this.client);

  /// Creates a new HTTP client asynchronously.
  /// Use this method if your app is already running to avoid blocking the UI.
  static Future<IoCompatibleClient> create({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
  }) async {
    final oxHttpClient = await OxHttpClient.create(
      settings: _digest(settings),
      interceptors: interceptors,
    );
    return IoCompatibleClient._(oxHttpClient);
  }

  /// Creates a new HTTP client synchronously.
  /// Use this method if your app is starting up to simplify the code
  /// that might arise by using async/await.
  factory IoCompatibleClient.createSync({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
  }) {
    final oxHttpClient = OxHttpClient.createSync(
      settings: _digest(settings),
      interceptors: interceptors,
    );
    return IoCompatibleClient._(oxHttpClient);
  }

  /// Returns [settings] with 4xx and 5xx responses returned instead of thrown.
  static ClientSettings _digest(ClientSettings? settings) =>
      (settings ?? const ClientSettings()).copyWith(throwOnStatusCode: false);

  /// Creates a new request, or throws a [StateError] if the client is closed.
  ///
  /// Note:
  /// The request is not sent
  /// until you add a body or call [HttpClientRequest.close].
  Future<OxHttpIoRequest> _createRequest(String method, Uri url) async {
    if (client.ref.isDisposed) {
      throw StateError('Client is closed');
    }
    return OxHttpIoRequest(client, method, url);
  }

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('GET', host, port, path);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('POST', host, port, path);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('PUT', host, port, path);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('DELETE', host, port, path);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('HEAD', host, port, path);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('PATCH', host, port, path);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);

  /// Opens a plain `http` request; use [openUrl] for HTTPS.
  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) => openUrl(method, Uri.parse('http://$host:$port$path'));

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _createRequest(method, url);

  /// The value of [ClientSettings.decompress].
  @override
  bool get autoUncompress => client.settings.decompress;

  /// Ignored: use [ClientSettings.decompress] instead.
  @override
  set autoUncompress(bool value) {}

  /// Ignored: use [TimeoutSettings.connectTimeout] instead.
  @override
  Duration? connectionTimeout;

  /// The value of [PoolSettings.idleTimeout], or a year if there is no limit.
  @override
  Duration get idleTimeout =>
      (client.settings.poolSettings ?? const PoolSettings()).idleTimeout ??
      const Duration(days: 365);

  /// Ignored: use [PoolSettings.idleTimeout] instead.
  @override
  set idleTimeout(Duration d) {}

  /// Ignored: the connection pool is managed by the Rust client.
  @override
  int? maxConnectionsPerHost;

  /// Ignored: use [ClientSettings.userAgent] instead.
  @override
  String? userAgent;

  /// Not supported; throws an [UnimplementedError].
  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => throw UnimplementedError("addCredentials is not supported");

  /// Not supported; throws an [UnimplementedError].
  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => throw UnimplementedError("addProxyCredentials is not supported");

  /// Not supported; throws an [UnimplementedError].
  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => throw UnimplementedError("authenticate is not supported");

  /// Not supported; throws an [UnimplementedError].
  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => throw UnimplementedError("authenticateProxy is not supported");

  /// Not supported; throws an [UnimplementedError] unless [callback] is null. Use
  /// [ClientSettings.tlsSettings] instead, e.g. [TlsSettings.certificatePins].
  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => _checkUnset(
    callback,
    'badCertificateCallback is not supported, use ClientSettings.tlsSettings',
  );

  /// Disposes the client; [force] cancels the running requests.
  @override
  void close({bool force = false}) {
    client.dispose(cancelRunningRequests: force);
  }

  /// Not supported; throws an [UnimplementedError] unless [f] is null.
  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => _checkUnset(f, 'connectionFactory is not supported');

  /// Not supported; throws an [UnimplementedError] unless [f] is null. Use
  /// [ClientSettings.proxySettings] instead.
  @override
  set findProxy(String Function(Uri url)? f) => _checkUnset(
    f,
    'findProxy is not supported, use ClientSettings.proxySettings',
  );

  /// Throws an [UnimplementedError] with [message] unless [callback] is null, which
  /// is the default and changes nothing.
  static void _checkUnset(Function? callback, String message) {
    if (callback != null) {
      throw UnimplementedError(message);
    }
  }

  /// Not supported; throws an [UnimplementedError].
  @override
  set keyLog(Function(String line)? callback) =>
      throw UnimplementedError("keyLog is not supported");
}
