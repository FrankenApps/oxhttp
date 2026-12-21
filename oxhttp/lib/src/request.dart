import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';
import 'package:meta/meta.dart';
import 'package:oxhttp/src/dev_tools.dart';
import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/header.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/rust/api/error.dart' as rust_error;
import 'package:oxhttp/src/rust/api/http.dart' as rust;
import 'package:oxhttp/src/rust/api/stream.dart' as rust_stream;
import 'package:oxhttp/src/rust/lib.dart' as rust_lib;
import 'package:oxhttp/src/util/byte_stream_converter.dart';
import 'package:oxhttp/src/util/byte_stream_subscription.dart';
import 'package:oxhttp/src/util/collection.dart';
import 'package:oxhttp/src/util/progress_notifier.dart';
import 'package:oxhttp/src/util/stream_listener.dart';
import 'package:oxhttp/src/util/strings.dart';

/// Sends [request] through its interceptors and the Rust client: the one request
/// pipeline behind `Oxhttp` and every client.
///
/// Converts Rust errors into [OxhttpException]s, reports to DevTools and logs
/// to [ClientSettings.logger].
@internal
Future<HttpResponse> requestInternalGeneric(HttpRequest request) async {
  final logger = request.settings?.logger;
  if (request.client?.ref.isDisposed ?? false) {
    logger?.info('${request.method.value} ${request.url}: client is disposed');
    throw OxhttpClientDisposedException(request);
  }

  final interceptors = request.interceptor;

  if (interceptors != null) {
    try {
      final result = await interceptors.beforeRequest(request);
      switch (result) {
        case InterceptorNextResult<HttpRequest>() ||
            InterceptorStopResult<HttpRequest>():
          request = result.value ?? request;
        case InterceptorResolveResult<HttpRequest>():
          logger?.fine(
            '${request.method.value} ${request.url}: resolved by an interceptor',
          );
          return result.response;
      }
    } on OxhttpException catch (e) {
      logger?.info('Interceptor rejected the request: $e');
      rethrow;
    } catch (e, st) {
      logger?.info('Interceptor failed before the request', e, st);
      Error.throwWithStackTrace(OxhttpInterceptorException(request, e), st);
    }
  }

  final ProgressNotifier? sendNotifier;
  if (request.onSendProgress != null) {
    switch (request.body) {
      case HttpBodyBytesStream():
        sendNotifier = ProgressNotifier(request.onSendProgress!);
        break;
      case HttpBodyBytes body:
        request = request.copyWith(
          body: HttpBody.stream(
            body.bytes.toStream(chunkSize: 1024),
            length: body.bytes.length,
          ),
        );
        sendNotifier = ProgressNotifier(request.onSendProgress!);
        break;
      default:
        sendNotifier = null;
        logger?.warning(
          'Progress callback is not supported for ${request.body.runtimeType}',
        );
    }
  } else {
    sendNotifier = null;
  }

  HttpHeaders? headers = request.headers;
  headers = _digestHeaders(headers: headers, body: request.body);

  final requestBodyStream = switch (request.body) {
    HttpBodyBytesStream body => await _createDart2RustStream(
      body: body,
      headers: headers,
      sendNotifier: sendNotifier,
    ),
    _ => null,
  };

  final ProgressNotifier? receiveNotifier;
  final bool convertBackToBytes;
  if (request.onReceiveProgress != null) {
    switch (request.expectBody) {
      case HttpExpectBody.stream:
        receiveNotifier = ProgressNotifier(request.onReceiveProgress!);
        convertBackToBytes = false;
        break;
      case HttpExpectBody.bytes:
        request = request.copyWith(expectBody: HttpExpectBody.stream);
        receiveNotifier = ProgressNotifier(request.onReceiveProgress!);
        convertBackToBytes = true;
        break;
      default:
        receiveNotifier = null;
        convertBackToBytes = false;
        logger?.warning(
          'Progress callback is not supported for ${request.expectBody}',
        );
    }
  } else {
    receiveNotifier = null;
    convertBackToBytes = false;
  }

  bool exceptionByInterceptor = false;
  final url = switch (request.settings?.baseUrl) {
    String baseUrl => baseUrl + request.url,
    null => request.url,
  };

  final profile = createDevToolsProfile(
    request: request,
    url: url,
    headers: headers,
  );

  final method = request.method.value;
  final stopwatch = logger == null ? null : (Stopwatch()..start());
  logger?.fine('--> $method $url');

  /// Logs the head of [response] with the time since the request started.
  void logResponse(HttpResponse response) => logger?.fine(
    '<-- ${response.statusCode} $method $url '
    '(${response.version.name}, ${stopwatch!.elapsedMilliseconds} ms)',
  );

  try {
    final rustRequest = rust.OxhttpRequest(
      method: request.method._toRustType(),
      url: url,
      query:
          request.queryRaw ??
          request.query?.entries.map((e) => (e.key, e.value)).toList(),
      headers: headers?._toRustType(),
      body: request.body?._toRustType(),
      bodyStream: requestBodyStream,
    );

    if (request.expectBody == HttpExpectBody.stream) {
      final cancelRefCompleter = Completer<rust_lib.CancellationToken>();
      final responseCompleter = Completer<rust.HttpResponse>();
      Stream<Uint8List> stream = rust.makeHttpRequestReceiveStream(
        client: request.client?.ref,
        settings: request.settings?.toRustType(),
        request: rustRequest,
        onResponse: (r) {
          if (!responseCompleter.isCompleted) {
            responseCompleter.complete(r);
          }
        },
        onError: (e) {
          if (!responseCompleter.isCompleted) {
            responseCompleter.completeError(e);
          }
        },
        onCancelToken: (cancelRef) => cancelRefCompleter.complete(cancelRef),
        cancelable: request.cancelToken != null,
      );

      final cancelToken = request.cancelToken;
      if (cancelToken != null) {
        final cancelRef = await cancelRefCompleter.future;
        cancelToken.addRef(cancelRef);
      }

      final rustResponse = await responseCompleter.future;
      final profileByteStream = profile == null || convertBackToBytes
          ? null
          : ByteStreamSubscription();

      if (receiveNotifier != null) {
        final contentLengthStr =
            rustResponse.headers
                .firstWhereOrNull((e) => e.$1.toLowerCase() == 'content-length')
                ?.$2 ??
            '-1';
        final contentLength = int.tryParse(contentLengthStr) ?? -1;

        // Type promotion of [receiveNotifier] does not reach into the closures.
        final receiveNotifierNotNull = receiveNotifier;

        stream = stream.transform(
          _createStreamTransformer(
            request: request,
            onData: (chunk) {
              receiveNotifierNotNull.notify(chunk.length, contentLength);
              profileByteStream?.addBytes(chunk);
            },
            onDone: () {
              if (contentLength != -1) {
                receiveNotifierNotNull.notifyDone(contentLength);
              }
              profileByteStream?.close();
            },
          ),
        );
      } else {
        stream = stream.transform(
          _createStreamTransformer(
            request: request,
            onData: profileByteStream == null
                ? null
                : (chunk) => profileByteStream.addBytes(chunk),
            onDone: profileByteStream?.close,
          ),
        );
      }

      HttpResponse response = parseHttpResponse(
        request,
        rustResponse,
        bodyStream: stream,
      );
      logResponse(response);

      if (convertBackToBytes) {
        response = HttpBytesResponse(
          remoteIp: response.remoteIp,
          request: request,
          version: response.version,
          statusCode: response.statusCode,
          headers: response.headers,
          body: await stream.toUint8List(),
        );

        profile?.trackResponse(response);
      } else if (profile != null && profileByteStream != null) {
        // `then` instead of `await`: return the response before the body is read.
        profileByteStream.waitForBytes().then((bytes) {
          profile.trackStreamResponse(
            response: response as HttpStreamResponse,
            streamBody: bytes,
          );
        });
      }

      if (interceptors != null) {
        try {
          final result = await interceptors.afterResponse(response);
          switch (result) {
            case InterceptorNextResult<HttpResponse>() ||
                InterceptorStopResult<HttpResponse>():
              response = result.value ?? response;
            case InterceptorResolveResult<HttpResponse>():
              return result.response;
          }
        } on OxhttpException catch (e) {
          exceptionByInterceptor = true;
          logger?.info('Interceptor rejected the response: $e');
          rethrow;
        } catch (e, st) {
          exceptionByInterceptor = true;
          logger?.info('Interceptor failed after the response', e, st);
          Error.throwWithStackTrace(OxhttpInterceptorException(request, e), st);
        }
      }

      return response;
    } else {
      final cancelRefCompleter = Completer<rust_lib.CancellationToken>();
      final responseFuture = rust.makeHttpRequest(
        client: request.client?.ref,
        settings: request.settings?.toRustType(),
        request: rustRequest,
        expectBody: request.expectBody.toRustType(),
        onCancelToken: (cancelRef) => cancelRefCompleter.complete(cancelRef),
        cancelable: request.cancelToken != null,
      );

      final cancelToken = request.cancelToken;
      if (cancelToken != null) {
        final cancelRef = await cancelRefCompleter.future;
        cancelToken.addRef(cancelRef);
      }

      final rustResponse = await responseFuture;

      HttpResponse response = parseHttpResponse(request, rustResponse);
      logResponse(response);

      profile?.trackResponse(response);

      if (interceptors != null) {
        try {
          final result = await interceptors.afterResponse(response);
          switch (result) {
            case InterceptorNextResult<HttpResponse>() ||
                InterceptorStopResult<HttpResponse>():
              response = result.value ?? response;
            case InterceptorResolveResult<HttpResponse>():
              return result.response;
          }
        } on OxhttpException catch (e) {
          exceptionByInterceptor = true;
          logger?.info('Interceptor rejected the response: $e');
          rethrow;
        } catch (e, st) {
          exceptionByInterceptor = true;
          logger?.info('Interceptor failed after the response', e, st);
          Error.throwWithStackTrace(OxhttpInterceptorException(request, e), st);
        }
      }

      return response;
    }
  } catch (e, st) {
    if (exceptionByInterceptor) {
      rethrow;
    }
    if (e is rust_error.OxhttpError) {
      OxhttpException exception = parseError(request, e);
      final elapsed = '${stopwatch?.elapsedMilliseconds} ms';
      switch (exception) {
        case OxhttpCancelException():
          logger?.fine('<-- cancelled $method $url ($elapsed)');
        case OxhttpStatusCodeException(:final statusCode):
          logger?.fine('<-- $statusCode $method $url ($elapsed)');
        default:
          logger?.info('<-- failed $method $url ($elapsed): $exception');
      }

      if (profile != null) {
        if (exception is OxhttpStatusCodeException) {
          profile.trackCustomResponse(
            statusCode: exception.statusCode,
            headers: exception.headers,
            body: exception.body,
          );
        } else {
          profile.trackError(error: e.toString());
        }
      }

      if (interceptors == null) {
        Error.throwWithStackTrace(exception, st);
      }

      try {
        final result = await interceptors.onError(exception);
        switch (result) {
          case InterceptorNextResult<OxhttpException>() ||
              InterceptorStopResult<OxhttpException>():
            exception = result.value ?? exception;
          case InterceptorResolveResult<OxhttpException>():
            logger?.fine('$method $url: error resolved by an interceptor');
            return result.response;
        }
        Error.throwWithStackTrace(exception, st);
      } on OxhttpException {
        rethrow;
      } catch (e, st) {
        logger?.info('Interceptor failed handling an error', e, st);
        Error.throwWithStackTrace(OxhttpInterceptorException(request, e), st);
      }
    } else {
      rethrow;
    }
  }
}

/// Adds the Content-Type of JSON bodies and the Content-Length of streamed
/// bodies with a known length, unless already set.
HttpHeaders? _digestHeaders({
  required HttpHeaders? headers,
  required HttpBody? body,
}) {
  if (body is HttpBodyJson) {
    headers = _addHeaderIfNotExists(
      headers: headers,
      name: HttpHeaderName.contentType,
      value: 'application/json',
    );
  }

  if (body is HttpBodyBytesStream && body.length != null) {
    headers = _addHeaderIfNotExists(
      headers: headers,
      name: HttpHeaderName.contentLength,
      value: body.length.toString(),
    );
  }

  return headers;
}

/// Returns [headers] with [name] set to [value] unless [name] is already present.
HttpHeaders? _addHeaderIfNotExists({
  required HttpHeaders? headers,
  required HttpHeaderName name,
  required String value,
}) {
  if (headers == null || !headers.containsKey(name)) {
    return (headers ?? HttpHeaders.empty).copyWith(name: name, value: value);
  }
  return headers;
}

/// Pipes the body stream into a new Rust stream with backpressure, reporting
/// progress to [sendNotifier], and returns the Rust end.
Future<rust_stream.Dart2RustStreamReceiver> _createDart2RustStream({
  required HttpBodyBytesStream body,
  required HttpHeaders? headers,
  required ProgressNotifier? sendNotifier,
}) async {
  final bodyLength =
      body.length ?? headers?[HttpHeaderName.contentLength]?.toInt() ?? -1;
  final (sender, receiver) = await rust_stream.createStream();
  listenToStreamWithBackpressure(
    stream: body.stream,
    onData: sendNotifier == null
        ? (data) async {
            await sender.add(data: data);
          }
        : (data) async {
            sendNotifier.notify(data.length, bodyLength);
            await sender.add(data: data);
          },
    onDone: () async {
      sendNotifier?.notifyDone(bodyLength);
      await sender.close();
    },
  ).catchError((e) {
    // Sending errors are caught later anyways.
  });

  return receiver;
}

/// Conversion to the Rust type.
extension on HttpMethod {
  /// Returns the Rust type.
  rust.HttpMethod _toRustType() {
    return rust.HttpMethod(method: value);
  }
}

/// Conversion to the Rust type.
extension on HttpHeaders {
  /// Returns the Rust type, keyed by the wire names.
  rust.HttpHeaders _toRustType() {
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
extension on HttpBody {
  /// Returns the Rust type; JSON is encoded, streams are passed separately.
  rust.HttpBody _toRustType() {
    return switch (this) {
      HttpBodyText text => rust.HttpBody.text(text.text),
      HttpBodyJson json => rust.HttpBody.text(jsonEncode(json.json)),
      HttpBodyBytes bytes => rust.HttpBody.bytes(bytes.bytes),
      HttpBodyBytesStream _ => const rust.HttpBody.bytesStream(),
      HttpBodyForm form => rust.HttpBody.form(form.form),
      HttpBodyMultipart multipart => rust.HttpBody.multipart(
        rust.MultipartPayload(
          parts: multipart.parts.map((e) {
            final name = e.$1;
            final item = e.$2;
            final rustItem = rust.MultipartItem(
              value: switch (item) {
                MultiPartText() => rust.MultipartValue.text(item.text),
                MultiPartBytes() => rust.MultipartValue.bytes(item.bytes),
                MultiPartFile() => rust.MultipartValue.file(item.file),
              },
              fileName: item.fileName,
              contentType: item.contentType,
            );
            return (name, rustItem);
          }).toList(),
        ),
      ),
    };
  }
}

/// Creates a [StreamTransformer] that listens to the byte stream.
/// Maps the error type to [OxhttpException].
StreamTransformer<Uint8List, Uint8List> _createStreamTransformer({
  required HttpRequest request,
  void Function(Uint8List chunk)? onData,
  void Function()? onDone,
}) {
  return StreamTransformer<Uint8List, Uint8List>.fromHandlers(
    handleData: onData == null
        ? null
        : (data, sink) {
            onData(data);
            sink.add(data);
          },
    handleDone: onDone == null
        ? null
        : (sink) {
            onDone();
            sink.close();
          },
    handleError: (error, stackTrace, sink) {
      final mappedError = switch (error) {
        // Flutter Rust Bridge currently always throws AnyhowException
        AnyhowException _ => switch (error.message) {
          _ when error.message.contains('STREAM_CANCEL_ERROR') =>
            OxhttpCancelException(request),
          _ => OxhttpUnknownException(request, error.message),
        },
        rust_error.OxhttpError e => parseError(request, e),
        _ => OxhttpUnknownException(request, error.toString()),
      };
      sink.addError(mappedError);
    },
  );
}
