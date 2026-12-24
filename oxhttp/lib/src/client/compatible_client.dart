import 'dart:typed_data';

import 'package:http/http.dart';
import 'package:oxhttp/src/client/ox_http_client.dart';
import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/util/redirects.dart';

/// An HTTP client that is compatible with the `http` package.
/// This minimizes the changes needed to switch from `http` to `oxhttp`
/// and also avoids vendor lock-in.
///
/// This comes with some downsides, such as:
/// - inferior type safety due to the flaw that `body` is of type `Object?`
///   instead of a sane supertype.
/// - body of type [Map] is implicitly interpreted as `x-www-form-urlencoded`
///   that is only documented in StackOverflow (as of writing this).
/// - no out-of-the-box support for multipart requests
///
/// [BaseRequest.followRedirects] and [BaseRequest.maxRedirects] are respected, with
/// two exceptions if [ClientSettings.redirectSettings] is set: it replaces the
/// default of 5 redirects, and [RedirectSettings.none] applies to every request.
///
/// The [StreamedResponse]s implement [BaseResponseWithUrl].
///
/// Bodies of [StreamedRequest]s and [MultipartRequest]s are streamed instead of
/// being buffered in memory. As a stream can only be read once, such requests
/// cannot be repeated by the `RetryInterceptor`.
class OxHttpCompatibleClient with BaseClient {
  /// The actual client that is used to make requests.
  final OxHttpClient client;

  /// Creates a new HTTP client from an existing [OxHttpClient].
  /// Only for advanced use cases.
  OxHttpCompatibleClient.of(this.client);

  /// Creates a new HTTP client asynchronously.
  /// Use this method if your app is already running to avoid blocking the UI.
  static Future<OxHttpCompatibleClient> create({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
  }) async {
    final client = await OxHttpClient.create(
      settings: (settings ?? const ClientSettings()).digest(),
      interceptors: interceptors,
    );
    return OxHttpCompatibleClient.of(client);
  }

  /// Creates a new HTTP client synchronously.
  /// Use this method if your app is starting up to simplify the code
  /// that might arise by using async/await.
  factory OxHttpCompatibleClient.createSync({
    ClientSettings? settings,
    List<Interceptor>? interceptors,
  }) {
    final client = OxHttpClient.createSync(
      settings: (settings ?? const ClientSettings()).digest(),
      interceptors: interceptors,
    );
    return OxHttpCompatibleClient.of(client);
  }

  /// Sends [request], streaming the response body; errors become [ClientException]s.
  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    final abortTrigger = request is Abortable ? request.abortTrigger : null;

    try {
      // Finalize before reading the headers: e.g. `MultipartRequest` only sets
      // its content-type (including the boundary) during finalization.
      final bodyStream = request.finalize();
      final body = switch (request) {
        // The body is in memory already. Sending it as bytes avoids a copy and
        // keeps the request replayable, e.g. for the `RetryInterceptor`.
        Request() => HttpBody.bytes(request.bodyBytes),
        BaseRequest(contentLength: 0) => HttpBody.bytes(Uint8List(0)),
        // Send the body while it is being read (e.g. a file upload) instead of
        // buffering all of it in memory first.
        _ => HttpBody.stream(bodyStream, length: request.contentLength),
      };

      final response = await client.requestStream(
        method: HttpMethod(request.method.toUpperCase()),
        url: request.url.toString(),
        headers: HttpHeaders.rawMap(request.headers),
        body: body,
        abortTrigger: abortTrigger,
        redirectSettings: adapterRedirectSettings(
          followRedirects: request.followRedirects,
          maxRedirects: request.maxRedirects,
          clientSettings: client.settings.redirectSettings,
        ),
      );

      final responseHeaderMap = response.headerMapList.map(
        // Combine multiple values as per `http` package specification.
        (key, value) => MapEntry(key, value.join(', ')),
      );

      return _StreamedResponseWithUrl(
        response.body.handleError((e, st) {
          if (e is OxHttpException) {
            if (e is OxHttpCancelException) {
              Error.throwWithStackTrace(
                OxHttpWrappedRequestAbortedException(request.url, e),
                st,
              );
            }
            Error.throwWithStackTrace(
              OxHttpWrappedClientException(e.toString(), request.url, e),
              st,
            );
          }
          Error.throwWithStackTrace(
            ClientException(e.toString(), request.url),
            st,
          );
        }),
        response.statusCode,
        url: Uri.parse(response.url),
        contentLength: switch (responseHeaderMap['content-length']) {
          String s => int.parse(s),
          null => null,
        },
        request: request,
        headers: responseHeaderMap,
        isRedirect: isRedirectResponse(request.method, response.statusCode),
        // Unknown: the connection pool is not exposed.
        persistentConnection: true,
        reasonPhrase: response.reasonPhrase,
      );
    } on OxHttpException catch (e, st) {
      if (e is OxHttpCancelException) {
        Error.throwWithStackTrace(
          OxHttpWrappedRequestAbortedException(request.url, e),
          st,
        );
      }
      // The clients of the `http` package have this message in common.
      final message = e is OxHttpRedirectException
          ? 'Redirect limit exceeded'
          : e.toString();
      Error.throwWithStackTrace(
        OxHttpWrappedClientException(message, request.url, e),
        st,
      );
    } catch (e, st) {
      Error.throwWithStackTrace(ClientException(e.toString(), request.url), st);
    }
  }

  /// Disposes the client and cancels its running requests.
  @override
  void close() {
    client.dispose(cancelRunningRequests: true);
  }
}

/// A response that exposes its URL like the clients of the `http` package.
class _StreamedResponseWithUrl extends StreamedResponse
    implements BaseResponseWithUrl {
  @override
  final Uri url;

  /// Creates a response sent by [url].
  _StreamedResponseWithUrl(
    super.stream,
    super.statusCode, {
    required this.url,
    super.contentLength,
    super.request,
    super.headers,
    super.isRedirect,
    super.persistentConnection,
    super.reasonPhrase,
  });
}

/// Every exception must be a subclass of [ClientException]
/// as per contract of [BaseClient].
class OxHttpWrappedClientException extends ClientException {
  /// The original exception that was thrown by oxhttp.
  final OxHttpException oxHttpException;

  /// Wraps [oxHttpException] for [uri].
  OxHttpWrappedClientException(super.message, super.uri, this.oxHttpException);

  @override
  String toString() => oxHttpException.toString();
}

/// Special case for [RequestAbortedException].
class OxHttpWrappedRequestAbortedException extends RequestAbortedException {
  /// The original exception that was thrown by oxhttp.
  final OxHttpException oxHttpException;

  /// Wraps the cancellation [oxHttpException] for [uri].
  OxHttpWrappedRequestAbortedException(super.uri, this.oxHttpException);

  @override
  String toString() => oxHttpException.toString();
}

/// Adjustments for the `http` package.
extension on ClientSettings {
  /// Returns settings that return 4xx and 5xx responses instead of throwing,
  /// as [BaseClient] requires.
  ClientSettings digest() {
    ClientSettings settings = this;
    if (throwOnStatusCode) {
      settings = settings.copyWith(throwOnStatusCode: false);
    }

    return settings;
  }
}
