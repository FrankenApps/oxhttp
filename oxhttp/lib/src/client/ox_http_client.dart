import 'dart:async';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/client/cookies.dart';
import 'package:oxhttp/src/client/ox_web_socket_connection.dart';
import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/model/cookie.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/model/websocket.dart';
import 'package:oxhttp/src/request.dart';
import 'package:oxhttp/src/rust/api/client.dart' as rust_client;
import 'package:oxhttp/src/rust/api/cookie.dart' as rust_cookie;
import 'package:oxhttp/src/rust/api/error.dart' as rust_error;
import 'package:oxhttp/src/rust/api/http.dart' as rust;

/// An HTTP client that is used to make requests.
/// Creating this is an expensive operation, so it is recommended to reuse it.
/// Internally, it holds a connection pool and other resources on the Rust side.
class OxHttpClient {
  /// Settings for the client.
  final ClientSettings settings;

  /// One or more interceptors that are used to modify requests and responses.
  final Interceptor? interceptor;

  /// Internal reference to the Rust client.
  @internal
  final rust_client.RequestClient ref;

  /// Wraps the Rust client [ref].
  const OxHttpClient._({
    required this.settings,
    required this.interceptor,
    required this.ref,
  });

  /// Creates a new HTTP client asynchronously.
  /// Use this method if your app is already running to avoid blocking the UI.
  ///
  /// Throws an [OxHttpClientCreationException] if the [settings] cannot be
  /// applied, e.g. an invalid proxy URL or certificate.
  static Future<OxHttpClient> create({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
  }) async {
    settings ??= const ClientSettings();
    final rustSettings = settings.toRustType();
    final rust_client.RequestClient ref;
    try {
      ref = await rust.registerClient(settings: rustSettings);
    } on rust_error.OxHttpError catch (e, st) {
      Error.throwWithStackTrace(parseClientCreationError(e), st);
    }
    return OxHttpClient._(
      settings: settings,
      interceptor: parseInterceptorList(interceptors),
      ref: ref,
    );
  }

  /// Creates a new HTTP client synchronously.
  /// Use this method if your app is starting up to simplify the code
  /// that might arise by using async/await.
  ///
  /// Throws an [OxHttpClientCreationException] if the [settings] cannot be
  /// applied, e.g. an invalid proxy URL or certificate.
  factory OxHttpClient.createSync({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
  }) {
    settings ??= const ClientSettings();
    final rustSettings = settings.toRustType();
    final rust_client.RequestClient ref;
    try {
      ref = rust.registerClientSync(settings: rustSettings);
    } on rust_error.OxHttpError catch (e, st) {
      Error.throwWithStackTrace(parseClientCreationError(e), st);
    }
    return OxHttpClient._(
      settings: settings,
      interceptor: parseInterceptorList(interceptors),
      ref: ref,
    );
  }

  /// Disposes the client.
  /// This frees the resources associated with the client.
  /// After calling this method, the client should not be used anymore.
  ///
  /// If [cancelRunningRequests] is true, running requests are cancelled and WebSockets of
  /// [connectWebSocket] end without a close handshake; otherwise, both continue.
  ///
  /// Note:
  /// This might improve performance but it is not necessary because the client
  /// is automatically disposed when the Dart object is garbage collected.
  void dispose({bool cancelRunningRequests = false}) async {
    if (ref.isDisposed) {
      return;
    }

    if (cancelRunningRequests) {
      await rust.cancelRunningRequests(client: ref);
    }
    ref.dispose();
    settings.logger?.fine('Disposed the client');
  }

  /// Returns the cookies stored by this client, e.g. to persist them.
  /// Expired cookies are never returned. The order is unspecified.
  ///
  /// Supply them to a new client with `CookieSettings.cookies`.
  ///
  /// Requires `CookieSettings(storeCookies: true)`.
  List<OxHttpCookie> getCookies() {
    _checkCookieStore();
    return rust_cookie.getCookies(client: ref).map(toOxHttpCookie).toList();
  }

  /// Stores [cookie] and sends it with later requests. Replaces the stored
  /// cookie with the same name, domain and path; if [cookie] is expired, that
  /// one is only removed.
  ///
  /// Throws an [ArgumentError] if the name, value, domain or path is invalid.
  ///
  /// Requires `CookieSettings(storeCookies: true)`.
  void addCookie(OxHttpCookie cookie) {
    _checkCookieStore();
    rust_cookie.addCookie(client: ref, cookie: toStoredCookie(cookie));
  }

  /// Removes the stored cookie with the name, domain and path of [cookie],
  /// e.g. one returned by [getCookies]. The other attributes are ignored.
  /// Returns whether there was such a cookie.
  ///
  /// Requires `CookieSettings(storeCookies: true)`.
  bool removeCookie(OxHttpCookie cookie) {
    _checkCookieStore();
    return rust_cookie.removeCookie(
      client: ref,
      name: cookie.name,
      domain: cookie.domain,
      path: cookie.path,
    );
  }

  /// Removes all stored cookies, e.g. on a logout.
  ///
  /// The responses of requests that are still running can set new cookies.
  ///
  /// Requires `CookieSettings(storeCookies: true)`.
  void removeAllCookies() {
    _checkCookieStore();
    rust_cookie.removeAllCookies(client: ref);
  }

  /// Throws a [StateError] if the client is disposed or does not store cookies.
  void _checkCookieStore() {
    if (ref.isDisposed) {
      throw StateError('The client is disposed');
    }
    if (settings.cookieSettings?.storeCookies != true) {
      throw StateError(
        'The client does not store cookies. '
        'Enable it with CookieSettings(storeCookies: true).',
      );
    }
  }

  /// Makes an HTTP request.
  /// Use [send] if you already have a [BaseHttpRequest] object.
  ///
  /// [redirectSettings], [timeout] and [readTimeout] replace the settings of the
  /// client for this request; [TimeoutSettings.noTimeout] lifts a timeout.
  Future<HttpResponse> request({
    required HttpMethod method,
    required String url,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    required HttpExpectBody expectBody,
    Future<void>? abortTrigger,
    RedirectSettings? redirectSettings,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestInternalGeneric(
    HttpRequest(
      client: this,
      settings: settings,
      interceptor: interceptor,
      method: method,
      url: url,
      query: query,
      queryRaw: queryRaw,
      headers: headers,
      body: body,
      expectBody: expectBody,
      abortTrigger: abortTrigger,
      redirectSettings: redirectSettings,
      timeout: timeout,
      readTimeout: readTimeout,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
    ),
  );

  /// Similar to [request], but uses a [BaseHttpRequest] object
  /// instead of individual parameters.
  Future<HttpResponse> send(BaseHttpRequest request) => requestInternalGeneric(
    HttpRequest.from(
      request: request,
      client: this,
      settings: settings,
      interceptor: interceptor,
    ),
  );

  /// Makes an HTTP request and returns the response as text.
  Future<HttpTextResponse> requestText({
    required HttpMethod method,
    required String url,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    RedirectSettings? redirectSettings,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    final response = await request(
      method: method,
      url: url,
      query: query,
      queryRaw: queryRaw,
      headers: headers,
      body: body,
      expectBody: HttpExpectBody.text,
      abortTrigger: abortTrigger,
      redirectSettings: redirectSettings,
      timeout: timeout,
      readTimeout: readTimeout,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
    );
    return response as HttpTextResponse;
  }

  /// Makes an HTTP request and returns the response as bytes.
  Future<HttpBytesResponse> requestBytes({
    required HttpMethod method,
    required String url,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    RedirectSettings? redirectSettings,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    final response = await request(
      method: method,
      url: url,
      query: query,
      queryRaw: queryRaw,
      headers: headers,
      body: body,
      expectBody: HttpExpectBody.bytes,
      abortTrigger: abortTrigger,
      redirectSettings: redirectSettings,
      timeout: timeout,
      readTimeout: readTimeout,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
    );
    return response as HttpBytesResponse;
  }

  /// Makes an HTTP request and returns the response as a stream.
  Future<HttpStreamResponse> requestStream({
    required HttpMethod method,
    required String url,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    RedirectSettings? redirectSettings,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    final response = await request(
      method: method,
      url: url,
      query: query,
      queryRaw: queryRaw,
      headers: headers,
      body: body,
      expectBody: HttpExpectBody.stream,
      abortTrigger: abortTrigger,
      redirectSettings: redirectSettings,
      timeout: timeout,
      readTimeout: readTimeout,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
    );
    return response as HttpStreamResponse;
  }

  /// Sends the file at [path] as the request body and returns the response as text.
  ///
  /// The file is read while it is sent, without passing through Dart. Its size is sent as
  /// Content-Length. Set the Content-Type with [headers] if the server needs it.
  /// Redirects that repeat the body (307 and 308) are not followed.
  ///
  /// Use [HttpBody.file] with other methods for other response types.
  ///
  /// Throws an [OxHttpFileException] if the file cannot be opened.
  Future<HttpTextResponse> uploadFile(
    String url,
    String path, {
    HttpMethod method = HttpMethod.put,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    RedirectSettings? redirectSettings,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
  }) => requestText(
    method: method,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: HttpBody.file(path),
    abortTrigger: abortTrigger,
    redirectSettings: redirectSettings,
    timeout: timeout,
    readTimeout: readTimeout,
    onSendProgress: onSendProgress,
  );

  /// Saves the response body as the file at [path], whose directory must exist, without
  /// passing it through Dart.
  ///
  /// The file only appears once the download is complete: until then, a temporary file in
  /// the same directory is written, which is deleted if the download fails or is
  /// cancelled. An existing file is replaced. If [overwrite] is false, an
  /// [OxHttpFileExistsException] is thrown instead: before the request is sent, or after
  /// the download if the file appeared meanwhile.
  ///
  /// Every status but 2xx throws an [OxHttpStatusCodeException], even if
  /// [ClientSettings.throwOnStatusCode] is false, so that an error page is never saved.
  /// Throws an [OxHttpFileException] if the file cannot be written.
  Future<HttpFileResponse> downloadFile(
    String url,
    String path, {
    bool overwrite = true,
    HttpMethod method = HttpMethod.get,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    RedirectSettings? redirectSettings,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onReceiveProgress,
  }) async {
    final response = await send(
      BaseHttpRequest(
        method: method,
        url: url,
        query: query,
        queryRaw: queryRaw,
        headers: headers,
        body: body,
        expectBody: HttpExpectBody.file,
        downloadTarget: DownloadTarget(path, overwrite: overwrite),
        abortTrigger: abortTrigger,
        redirectSettings: redirectSettings,
        timeout: timeout,
        readTimeout: readTimeout,
        onReceiveProgress: onReceiveProgress,
      ),
    );
    return response as HttpFileResponse;
  }

  /// Opens a WebSocket to [url] with the settings and the cookies of this client.
  ///
  /// The [url] must be a ws:// or wss:// URL, unless there is a [ClientSettings.baseUrl]:
  /// its http:// or https:// stands for ws:// or wss://.
  ///
  /// The interceptors of this client run for the handshake, unless [skipInterceptors] is
  /// true. They receive a `GET` request with [HttpExpectBody.webSocket] and either an
  /// [HttpWebSocketResponse] or an [OxHttpException]. Every status but 101 is an
  /// [OxHttpStatusCodeException] without a body, even if
  /// [ClientSettings.throwOnStatusCode] is false. A `RetryInterceptor` repeats a failed
  /// handshake, but does not reconnect later.
  ///
  /// Each WebSocket has its own connection, which stays open when the client is disposed,
  /// except with `cancelRunningRequests`.
  ///
  /// See [OxWebSocketConnection.connect] for the other parameters. Throws an
  /// [OxWebSocketException] if the handshake fails; an [OxHttpException] that an
  /// interceptor throws is passed on.
  Future<OxWebSocketConnection> connectWebSocket(
    String url, {
    HttpHeaders? headers,
    List<String> protocols = const [],
    int maxMessageSize = 16 * 1024 * 1024,
    Duration closeTimeout = const Duration(seconds: 5),
    Duration sendTimeout = const Duration(seconds: 30),
    Duration? pingInterval,
    bool skipInterceptors = false,
  }) async => connectWebSocketInternal(
    HttpRequest(
      client: this,
      settings: settings,
      interceptor: skipInterceptors ? null : interceptor,
      url: url,
      headers: headers,
      expectBody: HttpExpectBody.webSocket,
      webSocketOptions: OxWebSocketOptions(
        protocols: protocols,
        maxMessageSize: maxMessageSize,
        closeTimeout: closeTimeout,
        sendTimeout: sendTimeout,
        pingInterval: pingInterval,
      ),
    ),
  );

  /// Alias for [getText].
  Future<HttpTextResponse> get(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.get,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP GET request and returns the response as text.
  Future<HttpTextResponse> getText(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.get,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP GET request and returns the response as bytes.
  Future<HttpBytesResponse> getBytes(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onReceiveProgress,
  }) => requestBytes(
    method: HttpMethod.get,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP GET request and returns the response as a stream.
  Future<HttpStreamResponse> getStream(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onReceiveProgress,
  }) => requestStream(
    method: HttpMethod.get,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP POST request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  Future<HttpTextResponse> post(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.post,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP PUT request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  Future<HttpTextResponse> put(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.put,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP DELETE request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  Future<HttpTextResponse> delete(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.delete,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP HEAD request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  Future<HttpTextResponse> head(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.head,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP PATCH request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  Future<HttpTextResponse> patch(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.patch,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP OPTIONS request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  Future<HttpTextResponse> options(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.options,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP TRACE request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  Future<HttpTextResponse> trace(
    String url, {
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    Duration? timeout,
    Duration? readTimeout,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    method: HttpMethod.trace,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    timeout: timeout,
    readTimeout: readTimeout,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );
}
