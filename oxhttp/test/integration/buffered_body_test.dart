import 'dart:async';
import 'dart:convert';
import 'dart:io' hide HttpHeaders;
import 'dart:isolate';

import 'package:oxhttp/oxhttp.dart' hide HttpRequest;
import 'package:test/test.dart';

/// Bodies above this size are fetched from Rust with a second call.
const _largeBody = 64 * 1024;

/// Settings that bypass any proxy.
const _settings = ClientSettings(proxySettings: ProxySettings.noProxy());

/// Sends the outcomes of a successful, a failing and a cancelled request for a
/// large body in a new isolate: the length of the body or the type of the error.
Future<void> _requestInIsolate((String, SendPort) arguments) async {
  final (url, sendPort) = arguments;
  await OxHttp.init();
  final client = await OxHttpClient.create(settings: _settings);
  final outcomes = <Object>[];
  for (final (path, abortTrigger) in [
    ('/', null),
    ('/truncated', null),
    ('/stalled', _abortSoon()),
  ]) {
    try {
      final response = await client.getBytes(
        '$url$path',
        abortTrigger: abortTrigger,
      );
      outcomes.add(response.body.length);
    } on OxHttpException catch (e) {
      outcomes.add('${e.runtimeType}');
    }
  }
  sendPort.send(outcomes);
}

/// Completes while the client reads the body.
Future<void> _abortSoon() =>
    Future<void>.delayed(const Duration(milliseconds: 100));

void main() {
  setUpAll(OxHttp.init);

  /// Answers with [body], sent as [contentType].
  late HttpServer server;
  late List<int> body;
  late String contentType;

  /// The URL of the server without a path.
  late String url;

  setUp(() async {
    body = List.generate(_largeBody + 1, (i) => i * 7 % 251);
    contentType = 'application/octet-stream';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    url = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final response = request.response;
      response.headers.set('content-type', contentType);
      final path = request.uri.path;
      if (path == '/truncated' || path == '/stalled') {
        // Announces more than it sends.
        response.contentLength = body.length + 1;
        final socket = await response.detachSocket();
        try {
          socket.add(body);
          await socket.flush();
          if (path == '/stalled') {
            await socket.drain<void>();
          }
        } on SocketException {
          // The client closed the connection first.
        }
        socket.destroy();
        return;
      }
      if (path == '/error') {
        response.statusCode = HttpStatus.internalServerError;
      }
      response.add(body);
      await response.close();
    });
    addTearDown(() => server.close(force: true));
  });

  /// Creates a client that is disposed after the test.
  Future<OxHttpClient> createClient({
    ClientSettings settings = _settings,
    List<Interceptor>? interceptors,
  }) async {
    final client = await OxHttpClient.create(
      settings: settings,
      interceptors: interceptors,
    );
    addTearDown(client.dispose);
    return client;
  }

  for (final size in [0, 1, _largeBody, _largeBody + 1, 3000000]) {
    test('Should receive $size bytes unchanged', () async {
      final client = await createClient();
      body = List.generate(size, (i) => i * 7 % 251);

      final response = await client.getBytes(url);

      expect(response.body, body);
      if (size > 0) {
        // The body belongs to the caller, who may modify it.
        expect(() => response.body[0] = 1, returnsNormally);
      }
    });
  }

  for (final length in [10, 100000]) {
    test('Should decode a text of $length characters', () async {
      final client = await createClient();
      final text = 'ü€' * (length ~/ 2);

      contentType = 'text/plain; charset=utf-8';
      body = utf8.encode(text);
      expect((await client.getText(url)).body, text);

      // The byte order mark is not part of the text.
      body = [0xEF, 0xBB, 0xBF, ...utf8.encode(text)];
      expect((await client.getText(url)).body, text);

      contentType = 'text/plain; charset=iso-8859-1';
      body = latin1.encode('ü' * length);
      expect((await client.getText(url)).body, 'ü' * length);
    });
  }

  test('Should pass a large body to interceptors', () async {
    final lengths = <int>[];
    final client = await createClient(
      interceptors: [
        SimpleInterceptor(
          afterResponse: (response) async {
            lengths.add((response as HttpBytesResponse).body.length);
            return Interceptor.next();
          },
        ),
      ],
    );

    await client.getBytes(url);

    expect(lengths, [body.length]);
  });

  test('Should receive the large body of an error status', () async {
    final client = await createClient();
    await expectLater(
      client.getBytes('$url/error'),
      throwsA(
        isA<OxHttpStatusCodeException>().having((e) => e.body, 'body', body),
      ),
    );

    final lenient = await createClient(
      settings: _settings.copyWith(throwOnStatusCode: false),
    );
    expect((await lenient.getBytes('$url/error')).body, body);
  });

  test('Should fail while reading a large body', () async {
    final client = await createClient(
      settings: _settings.copyWith(
        timeoutSettings: const TimeoutSettings(
          timeout: Duration(milliseconds: 500),
        ),
      ),
    );

    for (final get in [client.getBytes, client.getText]) {
      await expectLater(
        get('$url/truncated'),
        throwsA(isA<OxHttpConnectionException>()),
      );
      await expectLater(
        get('$url/stalled'),
        throwsA(isA<OxHttpTimeoutException>()),
      );
      await expectLater(
        get('$url/stalled', abortTrigger: _abortSoon()),
        throwsA(isA<OxHttpCancelException>()),
      );
    }
  });

  test('Should receive large bodies in parallel', () async {
    final client = await createClient();

    final responses = await Future.wait([
      for (var i = 0; i < 200; i++) client.getBytes(url),
    ]);

    expect(responses.every((r) => r.body.length == body.length), isTrue);
  });

  // An open port would keep the isolate alive.
  test('Should not keep an isolate alive', () async {
    final result = ReceivePort();
    final exit = ReceivePort();
    addTearDown(result.close);
    addTearDown(exit.close);

    await Isolate.spawn(_requestInIsolate, (
      url,
      result.sendPort,
    ), onExit: exit.sendPort);

    expect(await result.first, [
      body.length,
      'OxHttpConnectionException',
      'OxHttpCancelException',
    ]);
    await exit.first.timeout(const Duration(seconds: 10));
  });
}
