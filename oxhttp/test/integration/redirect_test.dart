import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:oxhttp/oxhttp.dart'
    show
        BaseHttpRequest,
        ClientSettings,
        DownloadTarget,
        HttpBody,
        HttpExpectBody,
        HttpMethod,
        HttpRequest,
        HttpTextResponse,
        HttpVersion,
        IoCompatibleClient,
        OxHttp,
        OxHttpClient,
        OxHttpCompatibleClient,
        OxHttpRedirectException,
        ProxySettings,
        RedirectSettings,
        RetryInterceptor;
import 'package:oxhttp/src/client/compatible_client.dart';
import 'package:test/test.dart';

/// The outcome of a request: the status code, whether it is a redirect, and the body.
/// The status code is 0 if there were too many redirects.
typedef Outcome = (int, bool, String);

/// The outcome of following all redirects.
const followed = (200, false, 'done');

/// The outcome of following none.
const notFollowed = (302, true, '');

/// The outcome of exceeding the limit.
const tooMany = (0, false, '');

void main() {
  setUpAll(OxHttp.init);

  late HttpServer server;

  /// The number of requests received.
  late int received;

  setUp(() async {
    received = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      received++;
      final remaining = int.parse(request.uri.pathSegments.single);
      if (remaining > 0) {
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set('location', '/${remaining - 1}');
      } else {
        request.response.write('done');
      }
      request.response.close();
    });
  });

  /// Returns a URL that redirects [count] times.
  Uri url(int count) => Uri.parse('http://127.0.0.1:${server.port}/$count');

  /// Returns client settings with [redirects] that bypass any system proxy.
  ClientSettings settings(RedirectSettings? redirects) => ClientSettings(
    proxySettings: const ProxySettings.noProxy(),
    redirectSettings: redirects,
  );

  /// Sends a request through [OxHttpCompatibleClient].
  Future<Outcome> sendHttp(
    int count, {
    RedirectSettings? redirects,
    bool? follow,
    int? max,
  }) async {
    final client = await OxHttpCompatibleClient.create(
      settings: settings(redirects),
    );
    addTearDown(client.close);
    final request = http.Request('GET', url(count));
    if (follow != null) request.followRedirects = follow;
    if (max != null) request.maxRedirects = max;
    try {
      final response = await http.Response.fromStream(
        await client.send(request),
      );
      return (response.statusCode, response.isRedirect, response.body);
    } on OxHttpWrappedClientException catch (e) {
      expect(e.oxHttpException, isA<OxHttpRedirectException>());
      return tooMany;
    }
  }

  /// Sends a request through [IoCompatibleClient].
  Future<Outcome> sendIo(
    int count, {
    RedirectSettings? redirects,
    bool? follow,
    int? max,
  }) async {
    final client = await IoCompatibleClient.create(
      settings: settings(redirects),
    );
    addTearDown(client.close);
    final request = await client.getUrl(url(count));
    if (follow != null) request.followRedirects = follow;
    if (max != null) request.maxRedirects = max;
    try {
      final response = await request.close();
      return (
        response.statusCode,
        response.isRedirect,
        await utf8.decodeStream(response),
      );
    } on OxHttpRedirectException {
      return tooMany;
    }
  }

  for (final (name, send) in [
    ('OxHttpCompatibleClient', sendHttp),
    ('IoCompatibleClient', sendIo),
  ]) {
    group(name, () {
      test('Should not follow redirects if disabled', () async {
        expect(await send(1, follow: false), notFollowed);
        expect(received, 1);
      });

      test('Should follow up to 5 redirects by default', () async {
        expect(await send(5), followed);
        expect(await send(6), tooMany);
      });

      test('Should respect the maximum of the request', () async {
        expect(await send(2, max: 2), followed);
        expect(await send(3, max: 2), tooMany);
        expect(await send(8, max: 8), followed);
        expect(await send(1, max: 0), tooMany);
        expect(await send(1, max: -1), tooMany);
      });

      test('Should prefer client settings to the default maximum', () async {
        final redirects = RedirectSettings.limited(7);
        expect(await send(7, redirects: redirects), followed);
        expect(await send(8, redirects: redirects), tooMany);
        expect(await send(3, redirects: redirects, max: 2), tooMany);
        expect(await send(1, redirects: redirects, follow: false), notFollowed);
      });

      test('Should not follow redirects disabled for the client', () async {
        const redirects = RedirectSettings.none();
        expect(await send(1, redirects: redirects), notFollowed);
        expect(await send(1, redirects: redirects, max: 3), notFollowed);
      });
    });
  }

  group('OxHttpClient', () {
    test('Should override redirects for one request only', () async {
      final client = await OxHttpClient.create(settings: settings(null));
      addTearDown(client.dispose);

      /// Requests a URL that redirects [count] times and returns the status code.
      Future<int> get(int count, [RedirectSettings? redirects]) async {
        final response = await client.requestText(
          method: HttpMethod.get,
          url: '${url(count)}',
          redirectSettings: redirects,
        );
        return response.statusCode;
      }

      final results = await Future.wait([
        get(1, const RedirectSettings.none()),
        get(10),
        get(12, const RedirectSettings.unlimited()),
        get(1),
      ]);
      expect(results, [302, 200, 200, 200]);
      await expectLater(get(11), throwsA(isA<OxHttpRedirectException>()));
      await expectLater(
        get(2, RedirectSettings.limited(1)),
        throwsA(isA<OxHttpRedirectException>()),
      );
    });

    test('Should enable redirects that the client disables', () async {
      final client = await OxHttpClient.create(
        settings: settings(const RedirectSettings.none()),
      );
      addTearDown(client.dispose);

      final response = await client.send(
        BaseHttpRequest(
          url: '${url(2)}',
          expectBody: HttpExpectBody.text,
          redirectSettings: RedirectSettings.limited(2),
        ),
      );

      expect((response as HttpTextResponse).body, 'done');
    });

    test('Should keep the redirect settings of a request in retries', () async {
      final client = await OxHttpClient.create(
        settings: settings(null),
        interceptors: [
          RetryInterceptor(
            shouldRetry: (response, _) => response?.statusCode == 302,
          ),
        ],
      );
      addTearDown(client.dispose);

      final response = await client.requestText(
        method: HttpMethod.get,
        url: '${url(1)}',
        redirectSettings: const RedirectSettings.none(),
      );

      expect(response.statusCode, 302);
      expect(received, 2);
    });
  });

  group('Followed redirects', () {
    /// The status codes with which the server answers in turn before it answers with the
    /// method of the request.
    late List<int> statuses;

    /// The URL of the server.
    late String target;

    setUp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      target = 'http://127.0.0.1:${server.port}';
      server.listen((request) {
        final step = int.parse(request.uri.pathSegments.single);
        final response = request.response;
        if (step < statuses.length) {
          response
            ..statusCode = statuses[step]
            // Alternates between absolute and relative locations.
            ..headers.set(
              'location',
              step.isEven ? '$target/${step + 1}' : '/${step + 1}',
            );
        } else {
          response
            ..headers.set('x-method', request.method)
            ..write(request.method);
        }
        response.close();
      });
    });

    /// Returns the status code, method and location path of [redirects].
    List<(int, String, String)> describe(List<RedirectInfo> redirects) => [
      for (final redirect in redirects)
        (redirect.statusCode, redirect.method, '${redirect.location}'),
    ];

    for (final (method, codes, methods) in [
      ('GET', [301, 302, 303, 307, 308], List.filled(5, 'GET')),
      ('POST', [307, 308, 302, 307], ['POST', 'POST', 'GET', 'GET']),
      ('POST', [301], ['GET']),
      ('PUT', [302, 303], ['PUT', 'GET']),
      ('HEAD', [303, 302], ['HEAD', 'HEAD']),
    ]) {
      test('Should be returned for $method with $codes', () async {
        statuses = codes;
        final client = await OxHttpClient.create(settings: settings(null));
        addTearDown(client.dispose);

        final response = await client.requestStream(
          method: HttpMethod(method),
          url: '$target/0',
          body: method == 'POST' || method == 'PUT'
              ? const HttpBody.text('body')
              : null,
        );
        await response.body.drain<void>();

        expect(describe(response.redirects), [
          for (final (i, code) in codes.indexed)
            (code, methods[i], '$target/${i + 1}'),
        ]);
        expect(response.headerMap['x-method'], methods.last);
      });
    }

    test('Should be empty without any, or if they are disabled', () async {
      final client = await OxHttpClient.create(settings: settings(null));
      addTearDown(client.dispose);

      statuses = [];
      expect((await client.get('$target/0')).redirects, isEmpty);
      statuses = [302];
      final disabled = await client.requestText(
        method: HttpMethod.get,
        url: '$target/0',
        redirectSettings: const RedirectSettings.none(),
      );
      expect(disabled.redirects, isEmpty);
    });

    test('Should not contain one whose body cannot be sent again', () async {
      statuses = [307];
      final client = await OxHttpClient.create(settings: settings(null));
      addTearDown(client.dispose);

      final response = await client.post(
        '$target/0',
        body: HttpBody.stream(Stream.value([1, 2, 3])),
      );

      expect(response.statusCode, 307);
      expect(response.redirects, isEmpty);
    });

    test('Should not be mixed up between concurrent requests', () async {
      statuses = [302, 302, 302];
      final client = await OxHttpClient.create(settings: settings(null));
      addTearDown(client.dispose);

      final responses = await Future.wait([
        for (var i = 0; i < 30; i++) client.get('$target/${i % 4}'),
      ]);

      for (final (i, response) in responses.indexed) {
        expect(response.redirects, hasLength(3 - i % 4));
      }
    });

    test('Should be part of the exception if there are too many', () async {
      statuses = [302, 303, 307];
      final client = await OxHttpClient.create(
        settings: settings(RedirectSettings.limited(2)),
      );
      addTearDown(client.dispose);

      try {
        await client.get('$target/0');
        fail('Should throw');
      } on OxHttpRedirectException catch (e) {
        expect(describe(e.redirects), [
          (302, 'GET', '$target/1'),
          (303, 'GET', '$target/2'),
        ]);
      }
    });
  });

  group('Response URL', () {
    test('Should be the URL that sent the response', () async {
      final client = await OxHttpClient.create(
        settings: settings(null)
            .copyWith(baseUrl: 'http://127.0.0.1:${server.port}'),
      );
      addTearDown(client.dispose);
      final directory = Directory.systemTemp.createTempSync('oxhttp_redirect');
      addTearDown(() => directory.deleteSync(recursive: true));
      final downloadTarget = DownloadTarget('${directory.path}/file');

      for (final expectBody in HttpExpectBody.values) {
        if (expectBody == HttpExpectBody.webSocket) continue;
        final redirected = await client.send(
          BaseHttpRequest(
            url: '/2',
            expectBody: expectBody,
            downloadTarget: downloadTarget,
          ),
        );
        expect(redirected.url, '${url(0)}');
        final direct = await client.send(
          BaseHttpRequest(
            url: '/0#part',
            query: {'a': 'b c'},
            expectBody: expectBody,
            downloadTarget: downloadTarget,
          ),
        );
        expect(direct.url, '${url(0)}?a=b+c');
      }
      final withProgress = await client.getBytes(
        '/1',
        onReceiveProgress: (_, _) {},
      );
      expect(withProgress.url, '${url(0)}');
    });

    test('Should be available from OxHttpCompatibleClient', () async {
      final client = await OxHttpCompatibleClient.create(
        settings: settings(null),
      );
      addTearDown(client.close);

      final response = await client.send(http.Request('GET', url(1)));

      expect(response, isA<http.BaseResponseWithUrl>());
      expect((response as http.BaseResponseWithUrl).url, url(0));
      await response.stream.drain<void>();
    });

    test('Should default to the URL of the request', () {
      final response = HttpTextResponse(
        remoteIp: null,
        request: HttpRequest(url: 'https://example.com/'),
        version: HttpVersion.http1_1,
        statusCode: 200,
        headers: const [],
        body: '',
      );

      expect(response.url, 'https://example.com/');
    });
  });
}
