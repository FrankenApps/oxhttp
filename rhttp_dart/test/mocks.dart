import 'dart:typed_data';

import 'package:mocktail/mocktail.dart';
import 'package:rhttp_dart/src/model/response.dart';
import 'package:rhttp_dart/src/rust/api/client.dart' as rust_client;
import 'package:rhttp_dart/src/rust/api/error.dart' as rust_error;
import 'package:rhttp_dart/src/rust/api/http.dart' as rust_http;
import 'package:rhttp_dart/src/rust/frb_generated.dart';
import 'package:rhttp_dart/src/rust/lib.dart' as rust_lib;

/// Typed access to the named arguments of a captured
/// [RustLibApi.crateApiHttpMakeHttpRequest] invocation.
extension RequestInvocation on Invocation {
  String get url => namedArguments[#url] as String;

  List<(String, String)>? get query =>
      namedArguments[#query] as List<(String, String)>?;

  rust_http.HttpHeaders? get headers =>
      namedArguments[#headers] as rust_http.HttpHeaders?;

  rust_http.HttpBody? get body => namedArguments[#body] as rust_http.HttpBody?;
}

class MockRustLibApi extends Mock implements RustLibApi {
  MockRustLibApi.createAndRegister() {
    registerFallbackValue(rust_http.HttpMethod(method: "GET"));
    registerFallbackValue(rust_http.HttpExpectBody.text);
    registerFallbackValue(
      const rust_client.ClientSettings(
        httpVersionPref: rust_http.HttpVersionPref.http11,
        throwOnStatusCode: true,
      ),
    );
    registerFallbackValue(FakeCancellationToken());
    registerFallbackValue(<(String, String)>[]);
    registerFallbackValue(const rust_http.HttpHeaders.map({}));
    registerFallbackValue(const rust_http.HttpBody.text(''));
  }

  void mockCustomResponse({
    List<(String, String)>? headers,
    HttpVersion? version,
    int? statusCode,
    Object? body,
    void Function(Invocation)? onAnswer,
  }) {
    when<Future<rust_http.HttpResponse>>(
      () => crateApiHttpMakeHttpRequest(
        client: any(named: 'client'),
        settings: any(named: 'settings'),
        method: any(named: 'method'),
        url: any(named: 'url'),
        query: any(named: 'query'),
        headers: any(named: 'headers'),
        body: any(named: 'body'),
        expectBody: any(named: 'expectBody'),
        onCancelToken: any(named: 'onCancelToken'),
        cancelable: any(named: 'cancelable'),
      ),
    ).thenAnswer((invocation) async {
      onAnswer?.call(invocation);
      return rust_http.HttpResponse(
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
          null => const rust_http.HttpResponseBody_Text('Fake body'),
          _ => throw 'Invalid body type',
        },
      );
    });
  }

  void mockDefaultResponse({void Function(Invocation)? onAnswer}) {
    mockCustomResponse(onAnswer: onAnswer);
  }

  void mockErrorResponse({
    Object? exception,
    void Function(Invocation)? onAnswer,
  }) {
    when<Future<rust_http.HttpResponse>>(
      () => crateApiHttpMakeHttpRequest(
        client: any(named: 'client'),
        settings: any(named: 'settings'),
        method: any(named: 'method'),
        url: any(named: 'url'),
        query: any(named: 'query'),
        headers: any(named: 'headers'),
        body: any(named: 'body'),
        expectBody: any(named: 'expectBody'),
        onCancelToken: any(named: 'onCancelToken'),
        cancelable: any(named: 'cancelable'),
      ),
    ).thenAnswer((invocation) async {
      onAnswer?.call(invocation);
      throw exception ?? 'Fake error';
    });
  }

  void mockCreateClient() {
    when<Future<rust_client.RequestClient>>(
      () => crateApiHttpRegisterClient(settings: any(named: 'settings')),
    ).thenAnswer((invocation) async {
      return FakeRequestClient();
    });
  }
}

class FakeRequestClient extends Fake implements rust_client.RequestClient {
  @override
  bool get isDisposed => false;
}

class FakeCancellationToken extends Fake
    implements rust_lib.CancellationToken {}

rust_error.RhttpError fakeRhttpError(String message) {
  return rust_error.RhttpError.rhttpUnknownError(message);
}
