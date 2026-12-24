import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/client/ox_http_client.dart';
import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/interceptor/sequential_interceptor.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/header.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/model/websocket.dart';
import 'package:oxhttp/src/request.dart';
import 'package:oxhttp/src/rust/api/http.dart' as rust;
import 'package:oxhttp/src/util/collection.dart';
import 'package:oxhttp/src/util/http_header.dart';

/// Sentinel defaults that let [HttpRequest.copyWith] tell "keep" from an explicit null.
const Map<String, String> _keepQuery = {'__oxhttp_keep__': '__oxhttp_keep__'};
const List<(String, String)> _keepQueryRaw = [
  ('__oxhttp_keep__', '__oxhttp_keep__'),
];
const HttpHeaders _keepHeaders = HttpHeaders.rawMap({'__keep__': '__keep__'});
const HttpBody _keepBody = HttpBody.text('__oxhttp_keep__');

/// A callback that can be used to report progress.
/// [count] is the current count of bytes received / sent.
/// [total] is the total count of bytes to receive / send.
/// [total] might be -1 when it is unknown (e.g. missing Content-Length header).
///
/// Note:
/// This is currently only implemented for byte(stream) and file requests and responses.
typedef ProgressCallback = void Function(int count, int total);

/// An HTTP request that can be used
/// on a client or statically.
class BaseHttpRequest {
  /// The HTTP method to use.
  final HttpMethod method;

  /// The URL to request.
  final String url;

  /// Query parameters.
  /// This can be null, if there are no query parameters
  /// or if they are already part of the URL.
  final Map<String, String>? query;

  /// Raw query parameters as a list of key-value pairs.
  /// This allows for duplicate keys, which is not possible with [query].
  /// Cannot be used together with [query].
  final List<(String, String)>? queryRaw;

  /// Headers to send with the request.
  final HttpHeaders? headers;

  /// The body of the request.
  final HttpBody? body;

  /// The expected body type of the response.
  final HttpExpectBody expectBody;

  /// Where to save the response body if [expectBody] is [HttpExpectBody.file].
  final DownloadTarget? downloadTarget;

  /// The options of the WebSocket if [expectBody] is [HttpExpectBody.webSocket].
  final OxWebSocketOptions? webSocketOptions;

  /// Cancels the request when it completes, like `Abortable.abortTrigger` of
  /// `package:http`; the request then fails with an [OxHttpCancelException].
  ///
  /// One trigger can be shared by several requests to cancel them together. A
  /// request whose trigger has already completed is cancelled right after it starts.
  final Future<void>? abortTrigger;

  /// Replaces [ClientSettings.redirectSettings] for this request.
  final RedirectSettings? redirectSettings;

  /// Replaces [TimeoutSettings.timeout] for this request;
  /// [TimeoutSettings.noTimeout] lifts it.
  final Duration? timeout;

  /// Replaces [TimeoutSettings.readTimeout] for this request;
  /// [TimeoutSettings.noTimeout] lifts it.
  final Duration? readTimeout;

  /// Send progress callback.
  final ProgressCallback? onSendProgress;

  /// Receive progress callback.
  final ProgressCallback? onReceiveProgress;

  /// Map that can be used to store additional information.
  /// Primarily used by interceptors.
  /// This is not const to allow for modifications.
  final Map<String, dynamic> additionalData = {};

  /// Creates a request; throws an [ArgumentError] if both [query] and [queryRaw] are
  /// given, if [expectBody] is [HttpExpectBody.file] without a [downloadTarget], or if it
  /// is [HttpExpectBody.webSocket] without [webSocketOptions], with a [body] or with a
  /// [method] other than `GET`.
  BaseHttpRequest({
    this.method = HttpMethod.get,
    required this.url,
    this.query,
    this.queryRaw,
    this.headers,
    this.body,
    this.expectBody = HttpExpectBody.stream,
    this.downloadTarget,
    this.webSocketOptions,
    this.abortTrigger,
    this.redirectSettings,
    this.timeout,
    this.readTimeout,
    this.onSendProgress,
    this.onReceiveProgress,
  }) {
    if (query != null && queryRaw != null) {
      throw ArgumentError('Cannot specify both query and queryRaw parameters');
    }
    if (expectBody == HttpExpectBody.file && downloadTarget == null) {
      throw ArgumentError('HttpExpectBody.file requires a downloadTarget');
    }
    if (expectBody == HttpExpectBody.webSocket) {
      if (webSocketOptions == null) {
        throw ArgumentError(
          'HttpExpectBody.webSocket requires webSocketOptions',
        );
      }
      if (method.value != HttpMethod.get.value || body != null) {
        throw ArgumentError(
          'HttpExpectBody.webSocket requires a GET request without a body',
        );
      }
    }
  }
}

/// An HTTP request with the information which client to use.
class HttpRequest extends BaseHttpRequest {
  /// The client to use for the request.
  final OxHttpClient? client;

  /// The settings to use for the request.
  final ClientSettings? settings;

  /// The interceptor to use for the request.
  /// This can be a [SequentialInterceptor] if there are multiple interceptors.
  final Interceptor? interceptor;

  /// Creates a request sent with [client], or with a new client from [settings].
  HttpRequest({
    this.client,
    this.settings,
    this.interceptor,
    super.method,
    required super.url,
    super.query,
    super.queryRaw,
    super.headers,
    super.body,
    super.expectBody,
    super.downloadTarget,
    super.webSocketOptions,
    super.abortTrigger,
    super.redirectSettings,
    super.timeout,
    super.readTimeout,
    super.onSendProgress,
    super.onReceiveProgress,
  });

  /// Creates a request from [request], sent with [client] or [settings].
  factory HttpRequest.from({
    required BaseHttpRequest request,
    OxHttpClient? client,
    ClientSettings? settings,
    Interceptor? interceptor,
  }) => HttpRequest(
    client: client,
    settings: settings,
    interceptor: interceptor,
    method: request.method,
    url: request.url,
    query: request.query,
    queryRaw: request.queryRaw,
    headers: request.headers,
    body: request.body,
    expectBody: request.expectBody,
    downloadTarget: request.downloadTarget,
    webSocketOptions: request.webSocketOptions,
    abortTrigger: request.abortTrigger,
    redirectSettings: request.redirectSettings,
    timeout: request.timeout,
    readTimeout: request.readTimeout,
    onSendProgress: request.onSendProgress,
    onReceiveProgress: request.onReceiveProgress,
  );

  /// Sends the request using the specified client / settings
  /// and returns the response.
  Future<HttpResponse> send() => requestInternalGeneric(this);

  /// Returns a copy with the given fields replaced; [query], [queryRaw], [headers]
  /// and [body] can be set to null explicitly. Copies [additionalData].
  HttpRequest copyWith({
    OxHttpClient? client,
    ClientSettings? settings,
    HttpMethod? method,
    String? url,
    Map<String, String>? query = _keepQuery,
    List<(String, String)>? queryRaw = _keepQueryRaw,
    HttpHeaders? headers = _keepHeaders,
    HttpBody? body = _keepBody,
    HttpExpectBody? expectBody,
    DownloadTarget? downloadTarget,
    OxWebSocketOptions? webSocketOptions,
    Future<void>? abortTrigger,
    RedirectSettings? redirectSettings,
    Duration? timeout,
    Duration? readTimeout,
  }) {
    final request = HttpRequest(
      client: client ?? this.client,
      settings: settings ?? this.settings,
      interceptor: interceptor,
      method: method ?? this.method,
      url: url ?? this.url,
      query: identical(query, _keepQuery) ? this.query : query,
      queryRaw: identical(queryRaw, _keepQueryRaw) ? this.queryRaw : queryRaw,
      headers: identical(headers, _keepHeaders) ? this.headers : headers,
      body: identical(body, _keepBody) ? this.body : body,
      expectBody: expectBody ?? this.expectBody,
      downloadTarget: downloadTarget ?? this.downloadTarget,
      webSocketOptions: webSocketOptions ?? this.webSocketOptions,
      abortTrigger: abortTrigger ?? this.abortTrigger,
      redirectSettings: redirectSettings ?? this.redirectSettings,
      timeout: timeout ?? this.timeout,
      readTimeout: readTimeout ?? this.readTimeout,
      onSendProgress: onSendProgress,
      onReceiveProgress: onReceiveProgress,
    );

    request.additionalData.addAll(additionalData);

    return request;
  }

  /// Convenience method to add a header to the request.
  /// Returns a new instance of [HttpRequest] with the added header.
  HttpRequest addHeader({required HttpHeaderName name, required String value}) {
    return copyWith(
      headers: (headers ?? HttpHeaders.empty).copyWith(
        name: name,
        value: value,
      ),
    );
  }
}

/// How the response body is returned.
enum HttpExpectBody {
  /// The response body is parsed as text.
  text,

  /// The response body is parsed as bytes.
  bytes,

  /// The response body is a stream of bytes.
  stream,

  /// The response body is saved to [BaseHttpRequest.downloadTarget].
  file,

  /// The request opens a WebSocket with [BaseHttpRequest.webSocketOptions]; the response
  /// is an `HttpWebSocketResponse`.
  webSocket,
}

/// Where the response body of a request is saved, see [HttpExpectBody.file].
class DownloadTarget {
  /// The path of the file, whose directory must exist.
  final String path;

  /// Whether to replace the file if it exists, once the download is complete.
  /// Otherwise, the request fails with an [OxHttpFileExistsException].
  final bool overwrite;

  /// Creates the target [path].
  const DownloadTarget(this.path, {this.overwrite = true});
}

/// The HTTP method to use.
class HttpMethod {
  /// The method name, e.g. `GET`.
  final String value;

  /// Creates a method from its name, e.g. for custom methods.
  const HttpMethod(this.value);

  /// The `OPTIONS` method.
  static const options = HttpMethod('OPTIONS');

  /// The `GET` method.
  static const get = HttpMethod('GET');

  /// The `POST` method.
  static const post = HttpMethod('POST');

  /// The `PUT` method.
  static const put = HttpMethod('PUT');

  /// The `DELETE` method.
  static const delete = HttpMethod('DELETE');

  /// The `HEAD` method.
  static const head = HttpMethod('HEAD');

  /// The `TRACE` method.
  static const trace = HttpMethod('TRACE');

  /// The `CONNECT` method.
  static const connect = HttpMethod('CONNECT');

  /// The `PATCH` method.
  static const patch = HttpMethod('PATCH');
}

/// The HTTP version(s) a client may use.
enum HttpVersionPref {
  /// Only use HTTP/1.0.
  http1_0,

  /// Only use HTTP/1.1.
  http1_1,

  /// Only use HTTP/2.
  http2,

  /// Only use HTTP/3. Creating a client fails if the native library was built
  /// with `hooks.user_defines.oxhttp.http3: false`.
  ///
  /// A request fails if nothing is transferred on its connection for 30 seconds, e.g.
  /// with long polling. Use HTTP/2 if the server can be silent for so long.
  http3,

  /// Default behavior: Let the server decide.
  all,
}

/// The headers of a request.
sealed class HttpHeaders {
  /// Base constructor for the header variants.
  const HttpHeaders();

  /// A typed header map with a set of predefined keys.
  const factory HttpHeaders.map(Map<HttpHeaderName, String> map) =
      HttpHeaderMap._;

  /// A raw header map where the keys are strings.
  const factory HttpHeaders.rawMap(Map<String, String> map) =
      HttpHeaderRawMap._;

  /// A raw header list.
  /// This allows for multiple headers with the same name.
  const factory HttpHeaders.list(List<(String, String)> list) =
      HttpHeaderList._;

  /// An empty header map.
  static const HttpHeaders empty = HttpHeaderMap._({});

  /// Returns true if the headers contain the [key].
  bool containsKey(HttpHeaderName key) {
    return switch (this) {
      HttpHeaderMap map => map.map.containsKey(key),
      HttpHeaderRawMap rawMap => rawMap.map.keys.any(
        (e) => e.toLowerCase() == key.httpName,
      ),
      HttpHeaderList list => list.list.any(
        (e) => e.$1.toLowerCase() == key.httpName,
      ),
    };
  }

  /// Returns the value of the header with the [key].
  /// Returns null if the header is not found.
  String? operator [](HttpHeaderName key) {
    return switch (this) {
      HttpHeaderMap map => map.map[key],
      HttpHeaderRawMap rawMap =>
        rawMap.map[key.httpName] ??
            rawMap.map.entries
                .firstWhereOrNull((e) => e.key.toLowerCase() == key.httpName)
                ?.value,
      HttpHeaderList list =>
        list.list
            .firstWhereOrNull((e) => e.$1.toLowerCase() == key.httpName)
            ?.$2,
    };
  }

  /// Adds a header to the headers.
  /// Returns a new instance of [HttpHeaders] with the added header.
  /// Converts [HttpHeaderMap] to [HttpHeaderRawMap].
  HttpHeaders copyWithRaw({required String name, required String value}) {
    return switch (this) {
      HttpHeaderMap map => HttpHeaders.rawMap({
        for (final entry in map.map.entries) entry.key.httpName: entry.value,
        name: value,
      }),
      HttpHeaderRawMap rawMap => HttpHeaders.rawMap({
        ...rawMap.map,
        name: value,
      }),
      HttpHeaderList list => HttpHeaders.list([...list.list, (name, value)]),
    };
  }

  /// Adds a header to the headers.
  /// Returns a new instance of [HttpHeaders] with the added header.
  HttpHeaders copyWith({required HttpHeaderName name, required String value}) {
    return switch (this) {
      HttpHeaderMap map => HttpHeaders.map({...map.map, name: value}),
      HttpHeaderRawMap rawMap => HttpHeaders.rawMap({
        ...rawMap.map,
        name.httpName: value,
      }),
      HttpHeaderList list => HttpHeaders.list([
        ...list.list,
        (name.httpName, value),
      ]),
    };
  }

  /// Removes a header from the headers.
  /// Returns a new instance of [HttpHeaders] without the [key].
  HttpHeaders copyWithout(HttpHeaderName key) {
    return switch (this) {
      HttpHeaderMap map => HttpHeaders.map({
        for (final entry in map.map.entries)
          if (entry.key != key) entry.key: entry.value,
      }),
      HttpHeaderRawMap rawMap => HttpHeaders.rawMap({
        for (final entry in rawMap.map.entries)
          if (entry.key.toLowerCase() != key.httpName) entry.key: entry.value,
      }),
      HttpHeaderList list => HttpHeaders.list([
        for (final entry in list.list)
          if (entry.$1.toLowerCase() != key.httpName) entry,
      ]),
    };
  }

  /// Removes a header from the headers.
  /// Returns a new instance of [HttpHeaders] without the [key].
  /// Converts [HttpHeaderMap] to [HttpHeaderRawMap].
  HttpHeaders copyWithoutRaw(String key) {
    key = key.toLowerCase();
    return switch (this) {
      HttpHeaderMap map => HttpHeaders.rawMap({
        for (final entry in map.map.entries)
          if (entry.key.httpName != key) entry.key.httpName: entry.value,
      }),
      HttpHeaderRawMap rawMap => HttpHeaders.rawMap({
        for (final entry in rawMap.map.entries)
          if (entry.key.toLowerCase() != key) entry.key: entry.value,
      }),
      HttpHeaderList list => HttpHeaders.list([
        for (final entry in list.list)
          if (entry.$1.toLowerCase() != key) entry,
      ]),
    };
  }

  /// Converts the headers to a map where duplicate headers are represented
  /// using a list of values.
  Map<String, List<String>> toMapList() {
    return switch (this) {
      HttpHeaderMap map => {
        for (final entry in map.map.entries) entry.key.httpName: [entry.value],
      },
      HttpHeaderRawMap rawMap => {
        for (final entry in rawMap.map.entries) entry.key: [entry.value],
      },
      HttpHeaderList list => list.list.asHeaderMapList,
    };
  }
}

/// A typed header map with a set of predefined keys.
class HttpHeaderMap extends HttpHeaders {
  /// The headers by typed name.
  final Map<HttpHeaderName, String> map;

  const HttpHeaderMap._(this.map);

  @override
  String toString() {
    return 'HttpHeaderMap(${map.toString()})';
  }
}

/// A raw header map where the keys are strings.
class HttpHeaderRawMap extends HttpHeaders {
  /// The headers by name.
  final Map<String, String> map;

  const HttpHeaderRawMap._(this.map);

  @override
  String toString() {
    return 'HttpHeaderRawMap(${map.toString()})';
  }
}

/// A raw header list.
/// This allows for multiple headers with the same name.
class HttpHeaderList extends HttpHeaders {
  /// The headers as name-value pairs.
  final List<(String, String)> list;

  const HttpHeaderList._(this.list);

  @override
  String toString() {
    return 'HttpHeaderList(${list.toString()})';
  }
}

/// The body of a request.
sealed class HttpBody {
  /// Base constructor for the body variants.
  const HttpBody();

  /// A plain text body.
  const factory HttpBody.text(String text) = HttpBodyText._;

  /// A JSON body.
  /// The Content-Type header will be set to `application/json` if not provided.
  const factory HttpBody.json(Object? json) = HttpBodyJson._;

  /// A body of raw bytes.
  const factory HttpBody.bytes(Uint8List bytes) = HttpBodyBytes._;

  /// A body of a raw bytes stream.
  /// This is useful to avoid loading the entire body into memory.
  /// The Content-Length header will be set if [length] is provided.
  const factory HttpBody.stream(Stream<List<int>> stream, {int? length}) =
      HttpBodyBytesStream._;

  /// The content of the file at [path], which is read while it is sent, without
  /// passing through Dart. The Content-Length header is set to its size.
  ///
  /// The request fails with an [OxHttpFileException] if the file cannot be opened.
  const factory HttpBody.file(String path) = HttpBodyFile._;

  /// A www-form-urlencoded body.
  /// The Content-Type header will be set to `application/x-www-form-urlencoded`
  /// if not provided.
  const factory HttpBody.form(Map<String, String> form) = HttpBodyForm._;

  /// Multi-part form data.
  /// The Content-Type header will be overridden to `multipart/form-data`
  /// with a random boundary.
  factory HttpBody.multipart(Map<String, MultipartItem> formData) =
      HttpBodyMultipart.map;
}

/// A plain text body.
class HttpBodyText extends HttpBody {
  /// The text.
  final String text;

  const HttpBodyText._(this.text);
}

/// A JSON body.
/// The Content-Type header will be set to `application/json` if not provided.
class HttpBodyJson extends HttpBody {
  /// The value encoded as JSON.
  final Object? json;

  const HttpBodyJson._(this.json);
}

/// A body of raw bytes.
class HttpBodyBytes extends HttpBody {
  /// The bytes.
  final Uint8List bytes;

  const HttpBodyBytes._(this.bytes);
}

/// A body of a raw bytes stream.
/// This is useful to avoid loading the entire body into memory.
/// The Content-Length header will be set if [length] is provided.
class HttpBodyBytesStream extends HttpBody {
  /// The total length in bytes, sent as Content-Length if known.
  final int? length;

  /// The chunks of the body.
  final Stream<List<int>> stream;

  const HttpBodyBytesStream._(this.stream, {this.length});
}

/// The content of a file, which is read while it is sent, without passing through Dart.
/// The Content-Length header is set to its size.
class HttpBodyFile extends HttpBody {
  /// The path of the file.
  final String path;

  const HttpBodyFile._(this.path);
}

/// A www-form-urlencoded body.
/// The Content-Type header will be set to `application/x-www-form-urlencoded`
/// if not provided.
class HttpBodyForm extends HttpBody {
  /// The form fields, sent in the order of the map.
  final Map<String, String> form;

  const HttpBodyForm._(this.form);
}

/// Multi-part form data.
/// The Content-Type header will be overridden to `multipart/form-data`
/// with a random boundary.
class HttpBodyMultipart extends HttpBody {
  /// The parts in order, each with its field name.
  final List<(String, MultipartItem)> parts;

  const HttpBodyMultipart._(this.parts);

  /// Creates a body with one part per entry of [map].
  factory HttpBodyMultipart.map(Map<String, MultipartItem> map) {
    return HttpBodyMultipart._([
      for (final entry in map.entries) (entry.key, entry.value),
    ]);
  }

  /// Public in case you want to create a list of form data manually.
  const factory HttpBodyMultipart.list(List<(String, MultipartItem)> list) =
      HttpBodyMultipart._;
}

/// One part of a multipart body.
sealed class MultipartItem {
  /// The file name sent in the Content-Disposition header.
  final String? fileName;

  /// The Content-Type of the part.
  final String? contentType;

  /// Base constructor for the part variants.
  const MultipartItem({this.fileName, this.contentType});

  /// A plain text value.
  const factory MultipartItem.text({
    required String text,
    String? fileName,
    String? contentType,
  }) = MultiPartText._;

  /// A value of raw bytes.
  const factory MultipartItem.bytes({
    required Uint8List bytes,
    String? fileName,
    String? contentType,
  }) = MultiPartBytes._;

  /// The content of the file at the path [file], which is read while it is sent.
  /// The request fails if the file cannot be read or becomes shorter meanwhile.
  const factory MultipartItem.file({
    required String file,
    String? fileName,
    String? contentType,
  }) = MultiPartFile._;
}

/// A plain text value.
class MultiPartText extends MultipartItem {
  /// The text.
  final String text;

  const MultiPartText._({
    required this.text,
    super.fileName,
    super.contentType,
  });
}

/// A value of raw bytes.
class MultiPartBytes extends MultipartItem {
  /// The bytes.
  final Uint8List bytes;

  const MultiPartBytes._({
    required this.bytes,
    super.fileName,
    super.contentType,
  });
}

/// A file path.
class MultiPartFile extends MultipartItem {
  /// The path of the file, which is streamed when sending.
  final String file;

  const MultiPartFile._({
    required this.file,
    super.fileName,
    super.contentType,
  });
}

/// Conversion to the Rust type.
@internal
extension HttpHeadersExt on HttpHeaders {
  /// Returns the Rust type, keyed by the wire names.
  rust.HttpHeaders toRustType() {
    return switch (this) {
      HttpHeaderMap map => rust.HttpHeaders.map({
        for (final entry in map.map.entries) entry.key.httpName: entry.value,
      }),
      HttpHeaderRawMap rawMap => rust.HttpHeaders.map(rawMap.map),
      HttpHeaderList list => rust.HttpHeaders.list(list.list),
    };
  }
}

/// Conversion to the Rust type.
@internal
extension HttpExpectBodyExt on HttpExpectBody {
  /// Returns the Rust type; only [HttpExpectBody.text] and [HttpExpectBody.bytes] have one,
  /// the others throw.
  rust.HttpExpectBody toRustType() {
    return switch (this) {
      HttpExpectBody.text => rust.HttpExpectBody.text,
      HttpExpectBody.bytes => rust.HttpExpectBody.bytes,
      HttpExpectBody.stream ||
      HttpExpectBody.file ||
      HttpExpectBody.webSocket => throw UnimplementedError(),
    };
  }
}
