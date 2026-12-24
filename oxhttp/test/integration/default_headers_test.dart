import 'dart:io' hide HttpResponse;

import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

void main() {
  late String url;

  /// The headers of the received requests.
  final received = <HttpHeaders>[];

  setUpAll(OxHttp.init);

  setUp(() async {
    received.clear();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    url = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final headers = <(String, String)>[];
      request.headers.forEach((name, values) {
        headers.addAll(values.map((value) => (name, value)));
      });
      received.add(HttpHeaders.list(headers));
      if (request.uri.path == '/redirect') {
        // The same server under another host name.
        await request.response.redirect(
          Uri.parse('http://localhost:${server.port}'),
        );
      } else if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.close();
      } else {
        await request.drain<void>();
        await request.response.close();
      }
    });
  });

  /// Returns settings with [headers] as the default headers.
  ClientSettings settings(HttpHeaders headers, {String? userAgent}) =>
      ClientSettings(
        proxySettings: const ProxySettings.noProxy(),
        defaultHeaders: headers,
        userAgent: userAgent,
      );

  /// Creates a client with [headers] that is disposed after the test.
  Future<OxHttpClient> createClient(
    HttpHeaders headers, {
    String? userAgent,
  }) async {
    final client = await OxHttpClient.create(
      settings: settings(headers, userAgent: userAgent),
    );
    addTearDown(client.dispose);
    return client;
  }

  /// Returns the values of [name] in the last request.
  List<String>? last(String name) => received.last.toMapList()[name];

  test('Should send the default headers with every request', () async {
    final client = await createClient(
      const HttpHeaders.map({
        HttpHeaderName.acceptLanguage: 'de',
        HttpHeaderName.accept: 'text/plain',
      }),
    );
    for (var i = 0; i < 2; i++) {
      await client.get(url);
      expect(last('accept-language'), ['de']);
      expect(last('accept'), ['text/plain']);
    }
  });

  test(
    'Should send the default headers of requests without a client',
    () async {
      await OxHttp.get(
        url,
        settings: settings(const HttpHeaders.rawMap({'X-Key': '1'})),
      );
      expect(last('x-key'), ['1']);
    },
  );

  test('Should send all values of a repeated name', () async {
    final client = await createClient(
      const HttpHeaders.list([('X-Multi', 'a'), ('x-multi', 'b')]),
    );
    await client.get(url);
    expect(last('x-multi'), ['a', 'b']);
  });

  test('Should prefer the headers of the request', () async {
    final client = await createClient(
      const HttpHeaders.list([('x-a', '1'), ('x-a', '2'), ('x-b', '3')]),
    );
    await client.get(url, headers: const HttpHeaders.rawMap({'X-A': 'own'}));
    expect(last('x-a'), ['own']);
    expect(last('x-b'), ['3']);
  });

  for (final (name, body, contentType) in [
    ('a JSON', const HttpBody.json({'a': 1}), 'application/json'),
    ('a form', const HttpBody.form({'a': 'b'}), 'application/x-www-form'),
    (
      'a multipart',
      HttpBody.multipart({'a': const MultipartItem.text(text: 'b')}),
      'multipart/form-data',
    ),
    ('another', const HttpBody.text('a'), 'text/x-default'),
  ]) {
    test('Should send the content type of $name body', () async {
      final client = await createClient(
        const HttpHeaders.rawMap({'Content-Type': 'text/x-default'}),
      );
      await client.post(url, body: body);
      expect(last('content-type'), [startsWith(contentType)]);
    });
  }

  test('Should prefer the userAgent setting', () async {
    const headers = HttpHeaders.rawMap({'User-Agent': 'default'});
    await (await createClient(headers)).get(url);
    expect(last('user-agent'), ['default']);
    await (await createClient(headers, userAgent: 'setting')).get(url);
    expect(last('user-agent'), ['setting']);
  });

  test('Should not send credentials to another host', () async {
    final client = await createClient(
      const HttpHeaders.rawMap({'Authorization': 'secret', 'x-a': '1'}),
    );
    await client.get('$url/redirect');
    expect(received, hasLength(2));
    expect(received.first.toMapList()['authorization'], ['secret']);
    expect(last('authorization'), isNull);
    expect(last('x-a'), ['1']);
  });

  test('Should send the default headers when opening a WebSocket', () async {
    final client = await createClient(
      const HttpHeaders.rawMap({'x-a': 'default', 'x-b': 'default'}),
    );
    final connection = await client.connectWebSocket(
      url.replaceFirst('http', 'ws'),
      headers: const HttpHeaders.rawMap({'X-A': 'own'}),
    );
    addTearDown(connection.close);
    expect(last('x-a'), ['own']);
    expect(last('x-b'), ['default']);
  });

  test('Should reject invalid default headers', () async {
    for (final headers in [
      const HttpHeaders.rawMap({'in valid': '1'}),
      const HttpHeaders.rawMap({'x-a': 'line\nbreak'}),
    ]) {
      await expectLater(
        OxHttpClient.create(settings: settings(headers)),
        throwsA(isA<OxHttpClientCreationException>()),
      );
    }
  });
}
