import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/isolate.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/request.dart';
import 'package:oxhttp/src/rust/api/isolate.dart' as rust_isolate;
import 'package:oxhttp/src/rust/frb_generated.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

/// Forces the Rust library — registered as a Dart code asset by the build hook
/// (see `hook/build.dart`) under this asset id — to be loaded into the process.
///
/// flutter_rust_bridge resolves its symbols via [DynamicLibrary.lookup], not
/// `@Native`, so nothing would otherwise trigger the native asset to load.
/// Native assets load lazily on the first `@Native` call referencing their
/// asset id; invoking this once dlopens the library so its symbols become
/// visible through [DynamicLibrary.process], which is what we hand to frb.
@Native<Uint32 Function()>(
  assetId: 'package:oxhttp/src/rust/frb_generated.dart',
  symbol: 'frb_get_rust_content_hash',
)
external int _frbLoadNativeAsset();

/// Counts this isolate as a user of the Rust library and returns the callback
/// that undoes it.
///
/// flutter_rust_bridge drops every message to Dart once its last user is gone.
@Native<Pointer<NativeFinalizerFunction> Function()>(
  assetId: 'package:oxhttp/src/rust/frb_generated.dart',
  symbol: 'frb_create_shutdown_callback',
)
external Pointer<NativeFinalizerFunction> _frbCreateShutdownCallback();

/// Keeps this isolate counted as a user of the Rust library until it exits.
final class _IsolateGuard implements Finalizable {
  /// Runs the shutdown callback when the isolate exits.
  final _finalizer = NativeFinalizer(_frbCreateShutdownCallback());

  _IsolateGuard() {
    _finalizer.attach(this, nullptr);
  }
}

/// The guard of this isolate, created by the first [OxHttp.init].
_IsolateGuard? _isolateGuard;

/// Initialization and static requests without a client of their own.
///
/// Requests without `settings` share one client, and so its open connections. With
/// `settings`, each request creates a new client: reuse an [OxHttpClient] instead.
class OxHttp {
  /// Not instantiable.
  const OxHttp._();

  /// The running or completed initialization of this isolate.
  static Future<void>? _initialization;

  /// Initializes the Rust library. Call it once in every isolate that uses oxhttp.
  ///
  /// Further calls return the same future, so it may run again on a hot reload. After a
  /// failure, the next call tries again.
  static Future<void> init() => _initialization ??= _init();

  /// Initializes the Rust library, and forgets the attempt if it fails.
  static Future<void> _init() async {
    try {
      await _load();
    } catch (_) {
      _initialization = null;
      rethrow;
    }
  }

  /// Loads the Rust library and connects it to this isolate.
  static Future<void> _load() async {
    // Trigger lazy loading of the native asset before frb looks up symbols.
    _frbLoadNativeAsset();

    // frb counts this isolate only after enabling messages to Dart. If the last
    // other isolate exits in between, it disables them and init never completes.
    _isolateGuard ??= _IsolateGuard();

    await RustLib.init(
      // Apple platforms link the asset into the process. Elsewhere it is a
      // separate library outside the global symbol scope, which frb must
      // dlopen by name (liboxhttp.so / oxhttp.dll).
      externalLibrary: Platform.isIOS || Platform.isMacOS
          ? ExternalLibrary.process(iKnowHowToUseIt: true)
          : null,
      // Apps may use another frb version for their own bindings.
      forceSameCodegenVersion: false,
    );
    isolateHandle = rust_isolate.createIsolateHandle();
  }

  /// Makes an HTTP request.
  /// Use [send] if you already have a [BaseHttpRequest] object.
  static Future<HttpResponse> request({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    required HttpMethod method,
    required String url,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    required HttpExpectBody expectBody,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestInternalGeneric(
    HttpRequest(
      client: null,
      settings: settings,
      interceptor: parseInterceptorList(interceptors),
      method: method,
      url: url,
      query: query,
      queryRaw: queryRaw,
      headers: headers,
      body: body,
      expectBody: expectBody,
      abortTrigger: abortTrigger,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
    ),
  );

  /// Similar to [request], but uses a [BaseHttpRequest] object
  /// instead of individual parameters.
  static Future<HttpResponse> send(
    BaseHttpRequest request, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
  }) => requestInternalGeneric(
    HttpRequest.from(
      request: request,
      client: null,
      settings: settings,
      interceptor: parseInterceptorList(interceptors),
    ),
  );

  /// Makes an HTTP request and returns the response as text.
  static Future<HttpTextResponse> requestText({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    required HttpMethod method,
    required String url,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    final response = await request(
      settings: settings,
      interceptors: interceptors,
      method: method,
      url: url,
      query: query,
      queryRaw: queryRaw,
      headers: headers,
      body: body,
      expectBody: HttpExpectBody.text,
      abortTrigger: abortTrigger,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
    );
    return response as HttpTextResponse;
  }

  /// Makes an HTTP request and returns the response as bytes.
  static Future<HttpBytesResponse> requestBytes({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    required HttpMethod method,
    required String url,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    final response = await request(
      settings: settings,
      interceptors: interceptors,
      method: method,
      url: url,
      query: query,
      queryRaw: queryRaw,
      headers: headers,
      body: body,
      expectBody: HttpExpectBody.bytes,
      abortTrigger: abortTrigger,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
    );
    return response as HttpBytesResponse;
  }

  /// Makes an HTTP request and returns the response as a stream.
  static Future<HttpStreamResponse> requestStream({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    required HttpMethod method,
    required String url,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    final response = await request(
      settings: settings,
      interceptors: interceptors,
      method: method,
      url: url,
      query: query,
      queryRaw: queryRaw,
      headers: headers,
      body: body,
      expectBody: HttpExpectBody.stream,
      abortTrigger: abortTrigger,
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
  static Future<HttpTextResponse> uploadFile(
    String url,
    String path, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    HttpMethod method = HttpMethod.put,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: method,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: HttpBody.file(path),
    abortTrigger: abortTrigger,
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
  static Future<HttpFileResponse> downloadFile(
    String url,
    String path, {
    bool overwrite = true,
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    HttpMethod method = HttpMethod.get,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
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
        onReceiveProgress: onReceiveProgress,
      ),
      settings: settings,
      interceptors: interceptors,
    );
    return response as HttpFileResponse;
  }

  /// Alias for [getText].
  static Future<HttpTextResponse> get(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.get,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP GET request and returns the response as text.
  static Future<HttpTextResponse> getText(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.get,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP GET request and returns the response as bytes.
  static Future<HttpBytesResponse> getBytes(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    ProgressCallback? onReceiveProgress,
  }) => requestBytes(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.get,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP GET request and returns the response as a stream.
  static Future<HttpStreamResponse> getStream(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    ProgressCallback? onReceiveProgress,
  }) => requestStream(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.get,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP POST request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  static Future<HttpTextResponse> post(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.post,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP PUT request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  static Future<HttpTextResponse> put(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.put,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP DELETE request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  static Future<HttpTextResponse> delete(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.delete,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP HEAD request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  static Future<HttpTextResponse> head(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    Future<void>? abortTrigger,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.head,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    abortTrigger: abortTrigger,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP PATCH request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  static Future<HttpTextResponse> patch(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.patch,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP OPTIONS request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  static Future<HttpTextResponse> options(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.options,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );

  /// Makes an HTTP TRACE request and returns the response as text.
  /// Use [requestBytes], or [requestStream] for other response types.
  static Future<HttpTextResponse> trace(
    String url, {
    ClientSettings? settings,
    List<Interceptor>? interceptors,
    Map<String, String>? query,
    List<(String, String)>? queryRaw,
    HttpHeaders? headers,
    HttpBody? body,
    Future<void>? abortTrigger,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) => requestText(
    settings: settings,
    interceptors: interceptors,
    method: HttpMethod.trace,
    url: url,
    query: query,
    queryRaw: queryRaw,
    headers: headers,
    body: body,
    abortTrigger: abortTrigger,
    onSendProgress: onSendProgress,
    onReceiveProgress: onReceiveProgress,
  );
}
