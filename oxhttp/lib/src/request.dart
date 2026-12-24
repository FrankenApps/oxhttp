import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';
import 'package:meta/meta.dart';
import 'package:oxhttp/src/client/ox_web_socket_connection.dart';
import 'package:oxhttp/src/dev_tools.dart';
import 'package:oxhttp/src/interceptor/interceptor.dart';
import 'package:oxhttp/src/isolate.dart';
import 'package:oxhttp/src/logging.dart';
import 'package:oxhttp/src/model/exception.dart';
import 'package:oxhttp/src/model/header.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/rust/api/client.dart' as rust_client;
import 'package:oxhttp/src/rust/api/download.dart' as rust_download;
import 'package:oxhttp/src/rust/api/error.dart' as rust_error;
import 'package:oxhttp/src/rust/api/http.dart' as rust;
import 'package:oxhttp/src/rust/api/response_stream.dart'
    as rust_response_stream;
import 'package:oxhttp/src/rust/api/stream.dart' as rust_stream;
import 'package:oxhttp/src/rust/lib.dart' as rust_lib;
import 'package:oxhttp/src/util/byte_stream_converter.dart';
import 'package:oxhttp/src/util/collection.dart';
import 'package:oxhttp/src/util/native_buffer.dart';
import 'package:oxhttp/src/util/progress_notifier.dart';
import 'package:oxhttp/src/util/stream_listener.dart';
import 'package:oxhttp/src/util/strings.dart';
import 'package:oxhttp/src/util/transfer_progress_poller.dart';

/// Sends [request] through its interceptors and the Rust client: the one request
/// pipeline behind `OxHttp` and every client.
///
/// Converts Rust errors into [OxHttpException]s, reports to DevTools and logs
/// to [ClientSettings.logger].
@internal
Future<HttpResponse> requestInternalGeneric(HttpRequest request) async {
  final logger = request.settings?.logger;
  if (request.client?.ref.isDisposed ?? false) {
    logger?.info('${request.method.value} ${request.url}: client is disposed');
    throw OxHttpClientDisposedException(request);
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
    } on OxHttpException catch (e) {
      logger?.info('Interceptor rejected the request: $e');
      rethrow;
    } catch (e, st) {
      logger?.info('Interceptor failed before the request', e, st);
      Error.throwWithStackTrace(OxHttpInterceptorException(request, e), st);
    }
  }

  // The body as sent. [request] keeps the original, which a retry can send again.
  HttpBody? body = request.body;

  final ProgressNotifier? sendNotifier;
  TransferProgressPoller? sendPoller;
  if (request.onSendProgress != null) {
    switch (body) {
      case HttpBodyBytesStream():
        sendNotifier = ProgressNotifier(request.onSendProgress!);
        break;
      case HttpBodyBytes(:final bytes):
        body = HttpBody.stream(
          bytes.toStream(chunkSize: 1024),
          length: bytes.length,
        );
        sendNotifier = ProgressNotifier(request.onSendProgress!);
        break;
      case HttpBodyFile():
        sendNotifier = null;
        sendPoller = TransferProgressPoller(request.onSendProgress!);
        break;
      default:
        sendNotifier = null;
        logger?.warning(
          'Progress callback is not supported for ${body.runtimeType}',
        );
    }
  } else {
    sendNotifier = null;
  }

  HttpHeaders? headers = request.headers;
  headers = _digestHeaders(headers: headers, body: body);

  /// The error of the request body stream, if it failed.
  Object? bodyStreamError;

  final requestBodyStream = switch (body) {
    HttpBodyBytesStream body => await _createDart2RustStream(
      body: body,
      headers: headers,
      sendNotifier: sendNotifier,
      onError: (e) => bodyStreamError = e,
    ),
    _ => null,
  };

  // The kind of body requested from Rust. [request] keeps the original for retries.
  HttpExpectBody expectBody = request.expectBody;

  final ProgressNotifier? receiveNotifier;
  TransferProgressPoller? receivePoller;
  final bool convertBackToBytes;
  if (request.onReceiveProgress != null) {
    switch (expectBody) {
      case HttpExpectBody.stream:
        receiveNotifier = ProgressNotifier(request.onReceiveProgress!);
        convertBackToBytes = false;
        break;
      case HttpExpectBody.bytes:
        expectBody = HttpExpectBody.stream;
        receiveNotifier = ProgressNotifier(request.onReceiveProgress!);
        convertBackToBytes = true;
        break;
      case HttpExpectBody.file:
        receiveNotifier = null;
        receivePoller = TransferProgressPoller(request.onReceiveProgress!);
        convertBackToBytes = false;
        break;
      default:
        receiveNotifier = null;
        convertBackToBytes = false;
        logger?.warning('Progress callback is not supported for $expectBody');
    }
  } else {
    receiveNotifier = null;
    convertBackToBytes = false;
  }

  bool exceptionByInterceptor = false;
  final url = switch (request.settings?.baseUrl) {
    String baseUrl when expectBody == HttpExpectBody.webSocket =>
      _webSocketBaseUrl(baseUrl) + request.url,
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
    sendPoller?.start();
    receivePoller?.start();

    final rustRequest = rust.OxHttpRequest(
      method: request.method._toRustType(),
      url: url,
      query:
          request.queryRaw ??
          request.query?.entries.map((e) => (e.key, e.value)).toList(),
      headers: headers?._toRustType(),
      body: body?._toRustType(),
      bodyStream: requestBodyStream,
      sendProgress: sendPoller?.progress,
      redirectSettings: request.redirectSettings?.toRustType(),
      timeout: request.timeout,
      readTimeout: request.readTimeout,
      isolate: isolateHandle,
    );

    final cancelToken = _createCancelToken(request.abortTrigger);

    if (expectBody == HttpExpectBody.stream) {
      final (streamHandle, streamMonitor) = rust_response_stream
          .createResponseStream();
      final (head, rustStream) = _sendForStream(
        request: request,
        rustRequest: rustRequest,
        expectErrorBody: convertBackToBytes ? rust.HttpExpectBody.bytes : null,
        cancelToken: cancelToken,
        streamMonitor: streamMonitor,
      );

      final rustResponse = await head;
      sendPoller?.complete();
      // The profile of a response converted to bytes is reported as a whole.
      final streamProfile = convertBackToBytes ? null : profile;
      streamProfile?.trackStreamHead(
        statusCode: rustResponse.statusCode,
        reasonPhrase: rustResponse.reasonPhrase,
        headers: rustResponse.headers,
      );
      final contentLength = switch (rustResponse.headers.firstWhereOrNull(
        (e) => e.$1.toLowerCase() == 'content-length',
      )) {
        (_, final value) => int.tryParse(value) ?? -1,
        null => -1,
      };

      final stream = _createBodyStream(
        request: request,
        stream: rustStream,
        handle: streamHandle,
        onData: receiveNotifier == null && streamProfile == null
            ? null
            : (chunk) {
                receiveNotifier?.notify(chunk.length, contentLength);
                streamProfile?.trackStreamChunk(chunk);
              },
        onEnd: (error) {
          if (error == null) {
            receiveNotifier?.notifyDone();
          }
          streamProfile?.trackStreamEnd(error);
        },
      );

      HttpResponse response = parseHttpResponse(
        request,
        rustResponse,
        bodyStream: stream,
      );
      logResponse(response);

      if (convertBackToBytes) {
        response = parseHttpResponse(
          request,
          rustResponse,
          body: rust.HttpResponseBody.bytes(await stream.toUint8List()),
        );

        profile?.trackResponse(response);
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
        } on OxHttpException catch (e) {
          exceptionByInterceptor = true;
          logger?.info('Interceptor rejected the response: $e');
          rethrow;
        } catch (e, st) {
          exceptionByInterceptor = true;
          logger?.info('Interceptor failed after the response', e, st);
          Error.throwWithStackTrace(OxHttpInterceptorException(request, e), st);
        }
      }

      return response;
    } else {
      HttpResponse response;
      if (expectBody == HttpExpectBody.file) {
        final target = request.downloadTarget!;
        final rustResponse = await rust_download.downloadFile(
          client: request.client?.ref,
          settings: _rustSettings(request),
          request: rustRequest,
          path: target.path,
          overwrite: target.overwrite,
          progress: receivePoller?.progress,
          cancelToken: cancelToken,
        );
        response = parseFileResponse(request, rustResponse, target.path);
      } else if (expectBody == HttpExpectBody.webSocket) {
        response = await openWebSocket(request, rustRequest, cancelToken);
      } else {
        final rustResponse = await rust.makeHttpRequest(
          client: request.client?.ref,
          settings: _rustSettings(request),
          request: rustRequest,
          expectBody: expectBody.toRustType(),
          cancelToken: cancelToken,
        );
        response = parseHttpResponse(
          request,
          rustResponse,
          body: switch (rustResponse.largeBody) {
            final largeBody? => await _takeLargeBody(largeBody, expectBody),
            null => rustResponse.body,
          },
        );
      }
      sendPoller?.complete();
      receivePoller?.complete();
      logResponse(response);

      profile?.trackResponse(response);

      if (interceptors != null) {
        try {
          final result = await _afterResponse(interceptors, response);
          switch (result) {
            case InterceptorNextResult<HttpResponse>() ||
                InterceptorStopResult<HttpResponse>():
              response = result.value ?? response;
            case InterceptorResolveResult<HttpResponse>():
              return result.response;
          }
        } on OxHttpException catch (e) {
          exceptionByInterceptor = true;
          logger?.info('Interceptor rejected the response: $e');
          rethrow;
        } catch (e, st) {
          exceptionByInterceptor = true;
          logger?.info('Interceptor failed after the response', e, st);
          Error.throwWithStackTrace(OxHttpInterceptorException(request, e), st);
        }
      }

      return response;
    }
  } catch (e, st) {
    sendPoller?.stop();
    receivePoller?.stop();
    if (exceptionByInterceptor) {
      rethrow;
    }
    // Reading the body of a bytes response with progress throws the latter.
    if (e is rust_error.OxHttpError || e is OxHttpException) {
      OxHttpException exception = e is rust_error.OxHttpError
          ? parseError(request, e)
          : e as OxHttpException;
      if (bodyStreamError != null && exception is OxHttpUnknownException) {
        // Rust does not know the cause with HTTP/2, only that the stream was reset.
        exception = OxHttpUnknownException(
          request,
          'The request body stream failed: $bodyStreamError',
        );
      }
      final elapsed = '${stopwatch?.elapsedMilliseconds} ms';
      switch (exception) {
        case OxHttpCancelException():
          logger?.fine('<-- cancelled $method $url ($elapsed)');
        case OxHttpStatusCodeException(:final statusCode):
          logger?.fine('<-- $statusCode $method $url ($elapsed)');
        default:
          logger?.info('<-- failed $method $url ($elapsed): $exception');
      }

      if (profile != null) {
        if (exception is OxHttpStatusCodeException) {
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
          case InterceptorNextResult<OxHttpException>() ||
              InterceptorStopResult<OxHttpException>():
            exception = result.value ?? exception;
          case InterceptorResolveResult<OxHttpException>():
            logger?.fine('$method $url: error resolved by an interceptor');
            return result.response;
        }
        Error.throwWithStackTrace(exception, st);
      } on OxHttpException {
        rethrow;
      } catch (e, st) {
        logger?.info('Interceptor failed handling an error', e, st);
        Error.throwWithStackTrace(OxHttpInterceptorException(request, e), st);
      }
    } else {
      rethrow;
    }
  }
}

/// Returns [baseUrl] with the scheme `ws` or `wss` in place of `http` or `https`.
String _webSocketBaseUrl(String baseUrl) =>
    baseUrl.replaceFirst(RegExp('^http(?=s?:)', caseSensitive: false), 'ws');

/// Runs [Interceptor.afterResponse] of [interceptors]. If [response] opened a WebSocket
/// that is not part of the result, nobody can use it, so it is closed.
Future<InterceptorResult<HttpResponse>> _afterResponse(
  Interceptor interceptors,
  HttpResponse response,
) async {
  if (response is! HttpWebSocketResponse) {
    return interceptors.afterResponse(response);
  }
  var isKept = false;
  try {
    final result = await interceptors.afterResponse(response);
    final newResponse = switch (result) {
      InterceptorResolveResult(:final response) => response,
      _ => result.value ?? response,
    };
    isKept =
        newResponse is HttpWebSocketResponse &&
        identical(newResponse.connection, response.connection);
    return result;
  } finally {
    if (!isKept) {
      response.connection.abort();
    }
  }
}

/// Returns the content of [largeBody], which Rust kept.
Future<rust.HttpResponseBody> _takeLargeBody(
  rust.LargeBody largeBody,
  HttpExpectBody expectBody,
) async {
  final bytes = await rust.takeLargeBody(body: largeBody).first;
  return expectBody == HttpExpectBody.text
      ? rust.HttpResponseBody.text(utf8.decoder.convert(bytes))
      : rust.HttpResponseBody.bytes(bytes);
}

/// Returns the settings Rust creates a client from, or null if [request] has a
/// client, which already has its settings: converting them again is expensive.
rust_client.ClientSettings? _rustSettings(HttpRequest request) {
  final settings = request.settings;
  if (request.client == null) {
    return settings?.toRustType();
  }
  if (settings?.logger case final logger?) {
    // Applies level changes of parent loggers, which do not notify [logger].
    loggerId(logger);
  }
  return null;
}

/// Creates the Rust token passed to the request, cancelled once [abortTrigger]
/// completes with a value or an error; returns null without a trigger.
rust_lib.CancellationToken? _createCancelToken(Future<void>? abortTrigger) {
  if (abortTrigger == null) {
    return null;
  }
  final token = rust.createCancelToken();
  // An error of the trigger also aborts, and must not surface as unhandled.
  abortTrigger.whenComplete(() => rust.cancelRequest(token: token)).ignore();
  return token;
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
/// progress to [sendNotifier], and returns the Rust end. An error of the body
/// stream is passed to [onError] and fails the request.
Future<rust_stream.Dart2RustStreamReceiver> _createDart2RustStream({
  required HttpBodyBytesStream body,
  required HttpHeaders? headers,
  required ProgressNotifier? sendNotifier,
  required void Function(Object error) onError,
}) async {
  final bodyLength =
      body.length ?? headers?[HttpHeaderName.contentLength]?.toInt() ?? -1;
  final (sender, receiver) = await rust_stream.createStream();
  listenToStreamWithBackpressure(
    stream: body.stream,
    onData: sendNotifier == null
        ? (data) async {
            await sender.add(data: toNativeBuffer(data));
          }
        : (data) async {
            sendNotifier.notify(data.length, bodyLength);
            await sender.add(data: toNativeBuffer(data));
          },
    onDone: () async {
      sendNotifier?.notifyDone();
      await sender.close();
    },
  ).catchError((Object e) async {
    if (e is rust_error.OxHttpError) {
      // Not the stream: the request has ended, which it reports itself.
      return;
    }
    onError(e);
    // Ending the body instead would make the server accept a truncated one.
    await sender.fail(message: '$e');
  }).ignore();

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

/// Returns the Rust body with the content [text].
rust.HttpBody _textBody(String text) => text.length > largeSize
    ? rust.HttpBody.buffer(textToNativeBuffer(text))
    : rust.HttpBody.text(text);

/// Conversion to the Rust type.
extension on HttpBody {
  /// Returns the Rust type; JSON is encoded, streams are passed separately.
  rust.HttpBody _toRustType() {
    return switch (this) {
      HttpBodyText(:final text) => _textBody(text),
      HttpBodyJson(:final json) => _textBody(jsonEncode(json)),
      HttpBodyBytes(:final bytes) when bytes.length > largeSize =>
        rust.HttpBody.buffer(toNativeBuffer(bytes)),
      HttpBodyBytes(:final bytes) => rust.HttpBody.bytes(bytes),
      HttpBodyBytesStream _ => const rust.HttpBody.bytesStream(),
      HttpBodyFile file => rust.HttpBody.file(file.path),
      HttpBodyForm form => rust.HttpBody.form([
        for (final MapEntry(:key, :value) in form.form.entries) (key, value),
      ]),
      HttpBodyMultipart multipart => rust.HttpBody.multipart(
        rust.MultipartPayload(
          parts: multipart.parts.map((e) {
            final name = e.$1;
            final item = e.$2;
            final rustItem = rust.MultipartItem(
              value: switch (item) {
                MultiPartText(:final text) when text.length > largeSize =>
                  rust.MultipartValue.buffer(textToNativeBuffer(text)),
                MultiPartBytes(:final bytes) when bytes.length > largeSize =>
                  rust.MultipartValue.buffer(toNativeBuffer(bytes)),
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

/// Sends [rustRequest] and returns the response head, which fails if there is no
/// response, and the stream of its body.
// Rust keeps the callbacks until the body ends. In the caller, they would share their
// context with the response, which could then not be garbage collected before.
(Future<rust.HttpResponse>, Stream<Uint8List>) _sendForStream({
  required HttpRequest request,
  required rust.OxHttpRequest rustRequest,
  required rust.HttpExpectBody? expectErrorBody,
  required rust_lib.CancellationToken? cancelToken,
  required rust_response_stream.ResponseStreamMonitor streamMonitor,
}) {
  final head = Completer<rust.HttpResponse>();
  final stream = rust.makeHttpRequestReceiveStream(
    client: request.client?.ref,
    settings: _rustSettings(request),
    request: rustRequest,
    expectErrorBody: expectErrorBody,
    onResponse: (r) {
      if (!head.isCompleted) {
        head.complete(r);
      }
    },
    onError: (e) {
      if (!head.isCompleted) {
        head.completeError(e);
      }
    },
    cancelToken: cancelToken,
    streamMonitor: streamMonitor,
  );
  return (head.future, stream);
}

/// The number of received bytes that are reported to Rust at once: reporting each
/// chunk is slower. Must be less than the `WINDOW` in `response_stream.rs`.
const _consumedBatch = 256 * 1024;

/// Returns the response body received through [stream] from Rust, with its errors
/// mapped to [OxHttpException]s.
///
/// Calls [onEnd] once when the stream ends: with null if the whole body is received,
/// otherwise with the error, an [OxHttpCancelException] if the subscription is cancelled.
///
/// Reports received chunks to [handle], so Rust stops reading while the listener
/// is paused.
///
/// Releases [handle] when the subscription ends or is cancelled. The returned
/// stream also keeps it alive: once the response is garbage collected without
/// being listened to, Rust ends the request.
Stream<Uint8List> _createBodyStream({
  required HttpRequest request,
  required Stream<Uint8List> stream,
  required rust_response_stream.ResponseStreamHandle handle,
  void Function(Uint8List chunk)? onData,
  required void Function(OxHttpException? error) onEnd,
}) {
  final controller = StreamController<Uint8List>(sync: true);
  controller.onListen = () {
    var consumed = 0;
    var ended = false;

    /// Calls [onEnd] unless it was called before.
    void end(OxHttpException? error) {
      if (!ended) {
        ended = true;
        onEnd(error);
      }
    }

    final subscription = stream.listen(
      (chunk) {
        consumed += chunk.length;
        if (consumed >= _consumedBatch) {
          // Before passing the chunk on, which can cancel and release the handle.
          rust_response_stream.responseStreamConsumed(
            handle: handle,
            bytes: consumed,
          );
          consumed = 0;
        }
        onData?.call(chunk);
        controller.add(chunk);
      },
      onError: (Object error) {
        final exception = _mapStreamError(request, error);
        end(exception);
        controller.addError(exception);
      },
      onDone: () {
        end(null);
        controller.close();
      },
    );
    controller
      ..onPause = subscription.pause
      ..onResume = subscription.resume
      // Also called after the stream is done.
      ..onCancel = () {
        end(OxHttpCancelException(request));
        // Before cancelling: the subscription only ends with the next event.
        handle.dispose();
        return subscription.cancel();
      };
  };
  return controller.stream;
}

/// What separates the message of a Rust error from its backtrace.
const _backtrace = '\n\nStack backtrace:';

/// The prefix of the message with which a stream fails if the connection is lost,
/// `STREAM_CONNECTION_ERROR` in Rust.
const _streamConnectionError = 'STREAM_CONNECTION_ERROR: ';

/// Converts an [error] of the Rust response stream into an [OxHttpException].
OxHttpException _mapStreamError(HttpRequest request, Object error) =>
    switch (error) {
      // Flutter Rust Bridge currently always throws AnyhowException
      // with a native backtrace.
      AnyhowException _ => switch (error.message.split(_backtrace).first) {
        'STREAM_CANCEL_ERROR' => OxHttpCancelException(request),
        'STREAM_TIMEOUT_ERROR' => OxHttpTimeoutException(request),
        final message when message.startsWith(_streamConnectionError) =>
          OxHttpConnectionException(
            request,
            message.substring(_streamConnectionError.length),
          ),
        final message => OxHttpUnknownException(request, message),
      },
      rust_error.OxHttpError e => parseError(request, e),
      _ => OxHttpUnknownException(request, error.toString()),
    };
