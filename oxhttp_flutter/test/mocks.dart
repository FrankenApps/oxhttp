import 'dart:async';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:mocktail/mocktail.dart';
import 'package:oxhttp/src/client/ox_http_client.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/model/settings.dart' as oxhttp;
import 'package:oxhttp/src/rust/api/client.dart';
import 'package:oxhttp/src/rust/frb_generated.dart';
import 'package:oxhttp/src/rust/api/client.dart' as rust_client;
import 'package:oxhttp/src/rust/api/error.dart' as rust_error;
import 'package:oxhttp/src/rust/api/http.dart' as rust_http;
import 'package:oxhttp/src/rust/lib.dart' as rust_lib;

/// A mock of the generated Rust API, used with `RustLib.initMock`.
class MockRustLibApi extends Mock implements RustLibApi {
  /// Creates the mock and registers the fallback values for `any()` matchers.
  MockRustLibApi.createAndRegister() {
    registerFallbackValue(
      rust_http.OxHttpRequest(
        method: rust_http.HttpMethod(method: "GET"),
        url: '',
      ),
    );
    registerFallbackValue(rust_http.HttpExpectBody.text);
    registerFallbackValue(
      const ClientSettings(
        httpVersionPref: rust_http.HttpVersionPref.http11,
        throwOnStatusCode: true,
        decompress: true,
      ),
    );
    registerFallbackValue(FakeCancellationToken());
    when(crateApiHttpCreateCancelToken).thenAnswer(
      (_) => FakeCancellationToken(),
    );
  }

  /// Answers every request with the given response once the future returned by
  /// [waitFor] for its cancellation token completes; [onAnswer] sees the URL.
  void mockCustomResponse({
    List<(String, String)>? headers,
    HttpVersion? version,
    int? statusCode,
    Object? body,
    Future<void>? Function(FakeCancellationToken?)? waitFor,
    void Function(String)? onAnswer,
  }) {
    when<Future<rust_http.HttpResponse>>(
      () => crateApiHttpMakeHttpRequest(
        request: any(named: 'request'),
        expectBody: any(named: 'expectBody'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((invocation) async {
      await waitFor?.call(
        invocation.namedArguments[#cancelToken] as FakeCancellationToken?,
      );
      onAnswer?.call(_url(invocation));
      return Future.value(
        rust_http.HttpResponse(
          url: 'https://example.com/',
          redirects: const [],
          remoteIp: null,
          headers: headers ?? [],
          version: switch (version ?? HttpVersion.http1_1) {
            HttpVersion.http09 => rust_http.HttpVersion.http09,
            HttpVersion.http1_0 => rust_http.HttpVersion.http10,
            HttpVersion.http1_1 => rust_http.HttpVersion.http11,
            HttpVersion.http2 => rust_http.HttpVersion.http2,
            HttpVersion.http3 => rust_http.HttpVersion.http3,
            HttpVersion.other => rust_http.HttpVersion.other,
          },
          statusCode: statusCode ?? 200,
          body: switch (body) {
            String() => rust_http.HttpResponseBody_Text(body),
            Uint8List() => rust_http.HttpResponseBody_Bytes(body),
            _ => throw 'Invalid body type',
          },
        ),
      );
    });
  }

  /// Answers every request with a 200 text response; [onAnswer] sees the URL.
  void mockDefaultResponse({void Function(String) onAnswer = _noop}) {
    when<Future<rust_http.HttpResponse>>(
      () => crateApiHttpMakeHttpRequest(
        client: any(named: 'client'),
        settings: any(named: 'settings'),
        request: any(named: 'request'),
        expectBody: any(named: 'expectBody'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((invocation) async {
      onAnswer(_url(invocation));
      return const rust_http.HttpResponse(
        url: 'https://example.com/',
        redirects: [],
        remoteIp: null,
        headers: [],
        version: rust_http.HttpVersion.http11,
        statusCode: 200,
        body: rust_http.HttpResponseBody_Text('Fake body'),
      );
    });
  }

  /// Answers every request by throwing [exception], or a string if null.
  void mockErrorResponse({
    void Function(String) onAnswer = _noop,
    Object? exception,
  }) {
    when<Future<rust_http.HttpResponse>>(
      () => crateApiHttpMakeHttpRequest(
        request: any(named: 'request'),
        expectBody: any(named: 'expectBody'),
        cancelToken: any(named: 'cancelToken'),
      ),
    ).thenAnswer((invocation) async {
      onAnswer(_url(invocation));
      throw exception ?? 'Fake error';
    });
  }

  /// Answers cancellation requests; [onAnswer] sees the token.
  void mockCancelRequest({
    void Function(FakeCancellationToken) onAnswer = _noopCancel,
  }) {
    when<Future<void>>(
      () => crateApiHttpCancelRequest(
        token: any(named: 'token'),
      ),
    ).thenAnswer((invocation) async {
      return onAnswer(invocation.namedArguments[#token]);
    });
  }

  /// Answers client creation with a [FakeRequestClient].
  void mockCreateClient() {
    when<Future<rust_client.RequestClient>>(
      () => crateApiHttpRegisterClient(
        settings: any(named: 'settings'),
      ),
    ).thenAnswer((invocation) async {
      return FakeRequestClient();
    });
  }
}

/// A mock of [OxHttpClient], e.g. for the compatible clients.
class MockOxHttpClient extends Mock implements OxHttpClient {
  @override
  final oxhttp.ClientSettings settings = const oxhttp.ClientSettings();

  /// Creates the mock and registers the fallback values for `any()` matchers.
  MockOxHttpClient.createAndRegister() {
    registerFallbackValue(HttpMethod.get);
  }

  /// Answers streamed requests with the given response; with [readRequestBody]
  /// only after reading the request body.
  void mockStreamResponse({
    List<(String, String)>? headers,
    int? statusCode,
    Stream<Uint8List>? bodyStream,
    bool readRequestBody = false,
  }) {
    when<Future<HttpStreamResponse>>(
      () => requestStream(
        method: any(named: 'method'),
        url: any(named: 'url'),
        query: any(named: 'query'),
        queryRaw: any(named: 'queryRaw'),
        headers: any(named: 'headers'),
        body: any(named: 'body'),
        abortTrigger: any(named: 'abortTrigger'),
        redirectSettings: any(named: 'redirectSettings'),
        onSendProgress: any(named: 'onSendProgress'),
        onReceiveProgress: any(named: 'onReceiveProgress'),
      ),
    ).thenAnswer((invocation) async {
      // Like a server that responds only after the whole request body.
      final requestBody = invocation.namedArguments[#body];
      if (readRequestBody && requestBody is HttpBodyBytesStream) {
        await requestBody.stream.drain<void>();
      }
      return HttpStreamResponse(
        url: 'https://example.com/',
        redirects: const [],
        remoteIp: null,
        request: FakeRequest(),
        version: HttpVersion.http1_1,
        statusCode: statusCode ?? 200,
        headers: headers ?? [],
        body:
            bodyStream ??
            Stream<Uint8List>.fromIterable(
              [Uint8List.fromList('Fake stream body'.codeUnits)],
            ),
      );
    });
  }
}

/// A request without behaviour.
class FakeRequest extends Fake implements HttpRequest {}

/// A text response with only a [body].
class FakeHttpResponse extends Fake implements HttpTextResponse {
  @override
  final String body;

  /// Creates a response with [body].
  FakeHttpResponse(this.body);
}

/// A Rust client that is never disposed.
class FakeRequestClient extends Fake implements rust_client.RequestClient {
  @override
  bool get isDisposed => false;
}

/// A Rust cancellation token without behaviour.
class FakeCancellationToken extends Fake
    implements rust_lib.CancellationToken {}

/// Requests held back by a test, which decides when each one is answered.
class PendingRequests {
  final _arrivals = StreamController<Completer<void>>();
  late final _queue = StreamIterator(_arrivals.stream);

  /// Adds a request and returns the future that completes when the test answers
  /// it; pass this as `waitFor` of [MockRustLibApi.mockCustomResponse].
  Future<void> add(FakeCancellationToken? token) {
    final answer = Completer<void>();
    _arrivals.add(answer);
    return answer.future;
  }

  /// Waits for the next request and returns the completer that answers it.
  Future<Completer<void>> next() async {
    await _queue.moveNext();
    return _queue.current;
  }
}

/// Returns an unknown Rust error with [message].
rust_error.OxHttpError fakeOxHttpError(String message) {
  return rust_error.OxHttpError.oxHttpUnknownError(message);
}

/// Returns the Rust cancellation error.
rust_error.OxHttpError fakeCancelError() {
  return const rust_error.OxHttpError.oxHttpCancelError();
}

/// Returns the URL of a captured [RustLibApi.crateApiHttpMakeHttpRequest] invocation.
String _url(Invocation invocation) =>
    (invocation.namedArguments[#request] as rust_http.OxHttpRequest).url;

/// Ignores [url].
void _noop(String url) {}

/// Ignores the token.
bool _noopCancel(FakeCancellationToken i) => true;
