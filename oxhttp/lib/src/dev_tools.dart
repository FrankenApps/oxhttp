import 'dart:convert';
import 'dart:typed_data';

import 'package:http_profile/http_profile.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/model/response.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/util/http_header.dart';

/// Starts a DevTools network profile for [request] with its headers and body,
/// or returns null when profiling is disabled.
HttpClientRequestProfile? createDevToolsProfile({
  required HttpRequest request,
  required String url,
  required HttpHeaders? headers,
}) {
  final profile = HttpClientRequestProfile.profile(
    requestStartTime: DateTime.now(),
    requestMethod: request.method.value,
    requestUri: switch (request.query?.isNotEmpty ?? false) {
      // Rust reports a malformed URL once the request is sent.
      true =>
        Uri.tryParse(url)?.replace(queryParameters: request.query).toString() ??
            url,
      false => url,
    },
  );

  if (profile == null) {
    return null;
  }

  profile.connectionInfo = {'package': 'package:oxhttp'};

  profile.requestData
    ..headersListValues = _withDefaultHeaders(
      headers?.toMapList(),
      request.settings?.defaultHeaders?.toMapList(),
    )
    ..maxRedirects = switch (request.redirectSettings ??
        request.settings?.redirectSettings) {
      LimitedRedirects limited => limited.maxRedirects,
      NoRedirectSetting _ => 0,
      UnlimitedRedirects _ || null => null,
    };

  final Uint8List? body = switch (request.body) {
    HttpBodyText text => utf8.encode(text.text),
    HttpBodyJson json => utf8.encode(jsonEncode(json.json)),
    HttpBodyBytes bytes => bytes.bytes,
    HttpBodyBytesStream _ => utf8.encode('<stream>'),
    HttpBodyFile file => utf8.encode('<file ${file.path}>'),
    HttpBodyForm form => utf8.encode(
      form.form.entries.map((e) => '${e.key}=${e.value}').join('&'),
    ),
    HttpBodyMultipart multipart => utf8.encode(
      multipart.parts.map((e) => '${e.$1}=<...>').join('&'),
    ),
    null => null,
  };

  if (body != null) {
    profile.requestData.bodySink.add(body);
    profile.requestData.bodySink.close();
  }

  return profile;
}

/// Returns [headers] with the [defaults] that Rust adds to them.
Map<String, List<String>>? _withDefaultHeaders(
  Map<String, List<String>>? headers,
  Map<String, List<String>>? defaults,
) {
  if (headers == null || defaults == null) {
    return headers ?? defaults;
  }
  final names = {for (final name in headers.keys) name.toLowerCase()};
  return {
    ...headers,
    for (final MapEntry(:key, :value) in defaults.entries)
      if (!names.contains(key.toLowerCase())) key: value,
  };
}

/// Reports the outcome of a request to DevTools.
extension HttpClientRequestProfileExt on HttpClientRequestProfile {
  /// Reports a response with a complete body.
  void trackResponse(HttpResponse response) {
    assert(response is! HttpStreamResponse);

    trackCustomResponse(
      statusCode: response.statusCode,
      reasonPhrase: response.reasonPhrase,
      headers: response.headers,
      body: switch (response) {
        HttpTextResponse() => utf8.encode(response.body),
        HttpBytesResponse() => response.body,
        HttpFileResponse() => utf8.encode('<saved to ${response.path}>'),
        HttpWebSocketResponse() => null,
        HttpStreamResponse() => throw 'Should not happen. Report this issue.',
      },
    );
  }

  /// Reports the head of a streamed response, followed by [trackStreamChunk] and
  /// [trackStreamEnd].
  void trackStreamHead({
    required int statusCode,
    required String? reasonPhrase,
    required List<(String, String)> headers,
  }) {
    requestData.close();

    responseData
      ..statusCode = statusCode
      ..reasonPhrase = reasonPhrase
      ..headersListValues = headers.asHeaderMapList;
  }

  /// Reports a received [chunk] of a streamed response.
  void trackStreamChunk(Uint8List chunk) => responseData.bodySink.add(chunk);

  /// Reports the end of a streamed response, which is incomplete if there is an [error].
  void trackStreamEnd(Object? error) {
    if (error == null) {
      responseData.close();
    } else {
      responseData.closeWithError(error.toString());
    }
  }

  /// Reports a response with the given status, headers and text or binary body.
  void trackCustomResponse({
    required int statusCode,
    String? reasonPhrase,
    required List<(String, String)> headers,
    required Object? body,
  }) {
    final profile = this;

    profile.requestData.close();

    profile.responseData
      ..statusCode = statusCode
      ..reasonPhrase = reasonPhrase
      ..headersListValues = headers.asHeaderMapList;

    final bodyBytes = switch (body) {
      String() => utf8.encode(body),
      Uint8List() => body,
      _ => null,
    };

    if (bodyBytes != null) {
      profile.responseData.bodySink.add(bodyBytes);
      profile.responseData.bodySink.close();
    }

    profile.responseData.close();
  }

  /// Reports a failed request.
  void trackError({required String error}) {
    final profile = this;

    profile.requestData.closeWithError(error);
    profile.responseData.closeWithError(error);
  }
}
