import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart'
    show
        BaseHttpRequest,
        ClientSettings,
        HttpBody,
        HttpBytesResponse,
        HttpExpectBody,
        HttpMethod,
        HttpStreamResponse,
        OxHttp,
        OxHttpClient,
        OxHttpStatusCodeException,
        OxHttpTimeoutException,
        ProxySettings,
        TimeoutSettings;
import 'package:test/test.dart';

/// A timeout that expires during the tests.
const short = Duration(milliseconds: 300);

/// Matches the exception of an expired timeout.
final throwsTimeout = throwsA(isA<OxHttpTimeoutException>());

void main() {
  setUpAll(OxHttp.init);

  late HttpServer server;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final response = request.response;
      switch (request.uri.path) {
        case '/hang':
          // Never answers.
          break;
        case '/late':
          await Future<void>.delayed(short * 2);
          response.write('done');
          await response.close();
        case '/upload':
          final body = await request.fold(
            0,
            (sum, chunk) => sum + chunk.length,
          );
          response.write('$body');
          await response.close();
        case '/steady':
          // Takes longer than [short] in total, but never for one chunk.
          response
            ..bufferOutput = false
            ..headers.contentType = ContentType.parse(
              'text/plain; charset=latin1',
            )
            ..headers.set('x-test', 'value');
          for (var i = 0; i < 6; i++) {
            response.add(latin1.encode('ü'));
            await response.flush();
            await Future<void>.delayed(short ~/ 3);
          }
          await response.close();
        case '/stall' || '/stall-error':
          response
            ..statusCode = request.uri.path == '/stall' ? 200 : 500
            ..bufferOutput = false
            ..write('start');
          await response.flush();
        case '/large':
          response.add(Uint8List(16 * 1024 * 1024));
          await response.close();
      }
    });
  });

  /// Returns the URL of [path] on the server.
  String url(String path) => 'http://127.0.0.1:${server.port}$path';

  /// Creates a client with [timeouts] that is disposed after the test.
  Future<OxHttpClient> client([TimeoutSettings? timeouts]) async {
    final client = await OxHttpClient.create(
      settings: ClientSettings(
        proxySettings: const ProxySettings.noProxy(),
        timeoutSettings: timeouts,
      ),
    );
    addTearDown(() => client.dispose(cancelRunningRequests: true));
    return client;
  }

  group('Total timeout of a request', () {
    test('Should apply without a timeout of the client', () async {
      final c = await client();
      await expectLater(c.get(url('/hang'), timeout: short), throwsTimeout);
    });

    test('Should replace the timeout of the client', () async {
      final c = await client(const TimeoutSettings(timeout: short));
      await expectLater(c.get(url('/late')), throwsTimeout);
      final longer = await c.get(url('/late'), timeout: short * 20);
      expect(longer.body, 'done');
      final lifted = await c.get(
        url('/late'),
        timeout: TimeoutSettings.noTimeout,
      );
      expect(lifted.body, 'done');
    });

    test('Should apply to a request object', () async {
      final request = BaseHttpRequest(url: url('/hang'), timeout: short);
      await expectLater((await client()).send(request), throwsTimeout);
    });

    test('Should limit reading a streamed body', () async {
      final response = await (await client()).getStream(
        url('/stall'),
        timeout: short,
      );
      await expectLater(response.body.drain<void>(), throwsTimeout);
    });
  });

  group('Read timeout', () {
    test('Should limit the time until the response begins', () async {
      final c = await client(const TimeoutSettings(readTimeout: short));
      await expectLater(c.get(url('/hang')), throwsTimeout);
      await expectLater(c.getStream(url('/hang')), throwsTimeout);
      await expectLater(
        c.post(url('/hang'), body: const HttpBody.text('small')),
        throwsTimeout,
      );
    });

    test('Should end a body that stalls', () async {
      final c = await client(const TimeoutSettings(readTimeout: short));
      await expectLater(c.getText(url('/stall')), throwsTimeout);
      await expectLater(c.getBytes(url('/stall')), throwsTimeout);
      await expectLater(
        c.getBytes(url('/stall'), onReceiveProgress: (_, _) {}),
        throwsTimeout,
      );
      final response = await c.getStream(url('/stall'));
      final received = <int>[];
      await expectLater(response.body.forEach(received.addAll), throwsTimeout);
      expect(utf8.decode(received), 'start');
    });

    test('Should end the stalled body of an error status', () async {
      final c = await client(const TimeoutSettings(readTimeout: short));
      await expectLater(c.get(url('/stall-error')), throwsTimeout);
      await expectLater(
        c.getStream(url('/stall-error')),
        throwsA(isA<OxHttpStatusCodeException>()),
      );
    });

    test('Should not limit the total time of a body', () async {
      final c = await client(const TimeoutSettings(readTimeout: short));
      final response = await c.get(url('/steady'));
      expect(response.body, 'üüüüüü');
      expect(response.statusCode, 200);
      expect(response.headerMap['x-test'], 'value');
      expect(response.remoteIp, '127.0.0.1');
      expect(response.url, url('/steady'));
    });

    test('Should be replaced by the one of a request', () async {
      final c = await client(const TimeoutSettings(readTimeout: short));
      for (final longer in [short * 20, TimeoutSettings.noTimeout]) {
        final response = await c.get(url('/late'), readTimeout: longer);
        expect(response.body, 'done');
      }
      await expectLater(
        (await client()).get(url('/stall'), readTimeout: short),
        throwsTimeout,
      );
    });

    test('Should not limit sending a request body', () async {
      final c = await client(const TimeoutSettings(readTimeout: short));
      final body = Stream.periodic(short ~/ 3, (_) => Uint8List(10)).take(6);
      final response = await c.post(
        url('/upload'),
        body: HttpBody.stream(body),
      );
      expect(response.body, '60');
    });

    test('Should not count the time a subscription is paused', () async {
      final c = await client(const TimeoutSettings(readTimeout: short));
      final response = await c.getStream(url('/large'));
      var received = 0;
      final done = Completer<void>();
      final subscription = response.body.listen(
        (chunk) => received += chunk.length,
        onError: done.completeError,
        onDone: done.complete,
      )..pause();
      await Future<void>.delayed(short * 3);
      subscription.resume();
      await done.future;
      expect(received, 16 * 1024 * 1024);
    });
  });

  test('Should keep the timeouts when copying a request', () async {
    final c = await client(const TimeoutSettings(timeout: short));
    final response = await c.request(
      method: HttpMethod.get,
      url: url('/late'),
      expectBody: HttpExpectBody.bytes,
      timeout: short * 20,
      readTimeout: short * 10,
    );
    final copy = response.request.copyWith(expectBody: HttpExpectBody.stream);
    expect(copy.timeout, short * 20);
    expect(copy.readTimeout, short * 10);
    expect(response, isA<HttpBytesResponse>());
    expect(await copy.send(), isA<HttpStreamResponse>());
  });
}
