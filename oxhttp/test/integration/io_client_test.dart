import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:oxhttp/oxhttp.dart' show IoCompatibleClient, OxHttp;
import 'package:oxhttp/src/model/exception.dart';
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

  /// Answers with the received body; `/early` answers without reading it and
  /// `/status/<code>` with that status.
  late HttpServer server;

  /// The headers of the last request.
  late HttpHeaders received;

  /// The port from which the client sent the last request.
  late int clientPort;

  /// The client under test.
  late IoCompatibleClient client;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      received = request.headers;
      clientPort = request.connectionInfo!.remotePort;
      final response = request.response;
      final segments = request.uri.pathSegments;
      try {
        if (segments case ['status', final code]) {
          response.statusCode = int.parse(code);
        }
        request.uri.queryParametersAll['set-cookie']?.forEach(
          (cookie) => response.headers.add('set-cookie', cookie),
        );
        if (segments case ['early']) {
          response.statusCode = HttpStatus.accepted;
        } else {
          await response.addStream(request);
        }
        await response.close();
      } on HttpException {
        // The client closed the connection.
      }
    });
    addTearDown(() => server.close(force: true));
    client = await IoCompatibleClient.create();
    addTearDown(client.close);
  });

  /// Returns the URL of [path] on the local server.
  Uri url([String path = '/']) =>
      Uri.parse('http://127.0.0.1:${server.port}$path');

  /// Returns a URL whose port refuses connections.
  Future<Uri> refusedUrl() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return Uri.parse('http://127.0.0.1:$port/');
  }

  test('Should reject callbacks it cannot apply', () {
    expect(
      () => client.badCertificateCallback = (_, _, _) => true,
      throwsUnimplementedError,
    );
    expect(() => client.findProxy = (_) => 'DIRECT', throwsUnimplementedError);
    expect(
      () =>
          client.connectionFactory = (url, _, _) =>
              Socket.startConnect(url.host, url.port),
      throwsUnimplementedError,
    );
  });

  test('Should accept resetting unsupported callbacks', () {
    client
      ..badCertificateCallback = null
      ..findProxy = null
      ..connectionFactory = null;
  });

  group('flush', () {
    test('Should complete before the request is closed', () async {
      final request = await client.postUrl(url());

      request.write('hello ');
      await request.flush();
      request.write('world');
      await request.flush();
      final response = await request.close();

      expect(await utf8.decodeStream(response), 'hello world');
    });

    test('Should complete if nothing was written', () async {
      final request = await client.getUrl(url());

      await request.flush();

      expect((await request.close()).statusCode, 200);
    });

    test('Should complete after a stream was added', () async {
      final request = await client.postUrl(url());

      await request.addStream(Stream.value(utf8.encode('hello')));
      await request.flush();
      final response = await request.close();

      expect(await utf8.decodeStream(response), 'hello');
    });
  });

  group('failed or early response', () {
    /// Emits chunks slowly enough for the request to end before the stream does.
    Stream<List<int>> slowBody() => Stream.periodic(
      const Duration(milliseconds: 10),
      (_) => List.filled(100000, 1),
    ).take(50);

    test('Should throw from close if the connection is refused while a '
        'stream is added', () async {
      final request = await client.postUrl(await refusedUrl());

      await request.addStream(slowBody());

      await expectLater(
        request.close(),
        throwsA(isA<OxHttpConnectionException>()),
      );
    });

    test('Should not report a failure as unhandled before close', () async {
      final unhandled = <Object>[];
      final result = Completer<Object?>();
      await runZonedGuarded(() async {
        final request = await client.postUrl(await refusedUrl());
        request.add([1, 2, 3]);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        try {
          await request.close();
          result.complete(null);
        } catch (e) {
          result.complete(e);
        }
      }, (error, _) => unhandled.add(error));

      expect(await result.future, isA<OxHttpConnectionException>());
      expect(unhandled, isEmpty);
    });

    test('Should accept writes after an early response', () async {
      final request = await client.postUrl(url('/early'));

      request.add([1]);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      request.add([2]);
      await request.flush();

      expect((await request.close()).statusCode, 202);
    });
  });

  group('headers', () {
    test('Should send the typed headers', () async {
      final date = DateTime.utc(2026, 12, 22, 10, 30);
      final request = await client.postUrl(url());

      request.headers
        ..contentType = ContentType.json
        ..date = date
        ..expires = date
        ..ifModifiedSince = date
        ..host = 'example.test'
        ..port = 1234;
      request.contentLength = 2;
      expect(request.headers.contentLength, 2);
      request.write('{}');
      final response = await request.close();

      expect(await utf8.decodeStream(response), '{}');
      expect(received.contentType?.value, ContentType.json.value);
      expect(received.date, date);
      expect(received.expires, date);
      expect(received.ifModifiedSince, date);
      expect(received['host'], ['example.test:1234']);
      expect(received['content-length'], ['2']);
    });

    test('Should send every value of a list and format dates', () async {
      final request = await client.getUrl(url());

      request.headers.add('x-list', ['a', 'b']);
      request.headers.set('x-date', DateTime.utc(2026, 12, 22));
      request.headers.add('x-removed', ['a', 'b']);
      request.headers.remove('x-removed', ['a', 'b']);
      await request.close();

      expect(received['x-list']!.join(','), 'a,b');
      expect(received['x-date'], ['Tue, 22 Dec 2026 00:00:00 GMT']);
      expect(received['x-removed'], isNull);
    });

    test('Should reflect typed and named headers in each other', () async {
      final headers = (await client.getUrl(url())).headers;

      headers.contentType = ContentType.html;
      expect(headers.value('content-type'), ContentType.html.toString());
      headers.set('content-type', 'text/plain');
      expect(headers.contentType?.mimeType, 'text/plain');
      headers.contentType = null;
      expect(headers['content-type'], isNull);

      headers.contentLength = 5;
      expect(headers.value('content-length'), '5');
      headers.contentLength = -1;
      expect(headers['content-length'], isNull);

      headers.set('expires', '0');
      expect(headers.expires, isNull);
    });
  });

  group('cookies', () {
    test('Should send the cookies of the request in one header', () async {
      final request = await client.getUrl(url());
      request.headers.set('cookie', 'a=1');
      request.cookies.addAll([Cookie('b', '2'), Cookie('c', '3')]);

      await request.close();

      expect(received['cookie'], ['a=1; b=2; c=3']);
    });

    test('Should send no header without cookies', () async {
      await (await client.getUrl(url())).close();

      expect(received['cookie'], isNull);
    });

    test('Should send the cookies of a request with a body', () async {
      final request = await client.postUrl(url());
      request.cookies.add(Cookie('a', '1'));
      request.write('body');

      await request.close();

      expect(received['cookie'], ['a=1']);
    });

    test('Should return the cookies of the response', () async {
      final request = await client.getUrl(
        url('/').replace(
          queryParameters: {
            'set-cookie': [
              'id=1; Path=/; Secure; HttpOnly; Max-Age=60; SameSite=Lax',
              'in valid=2',
              'theme=dark',
            ],
          },
        ),
      );

      final response = await request.close();

      expect(response.cookies.map((c) => '${c.name}=${c.value}'), [
        'id=1',
        'theme=dark',
      ]);
      final cookie = response.cookies.first;
      expect(cookie.path, '/');
      expect(cookie.secure, isTrue);
      expect(cookie.httpOnly, isTrue);
      expect(cookie.maxAge, 60);
      expect(cookie.sameSite, SameSite.lax);
    });

    test('Should return no cookies if there are none', () async {
      final response = await (await client.getUrl(url())).close();

      expect(response.cookies, isEmpty);
    });
  });

  test('Should return the addresses of the connection', () async {
    final request = await client.getUrl(url());
    expect(request.connectionInfo, isNull);

    final response = await request.close();

    for (final info in [request.connectionInfo, response.connectionInfo]) {
      expect(info!.remoteAddress, InternetAddress.loopbackIPv4);
      expect(info.remotePort, server.port);
      expect(info.localPort, clientPort);
    }
  });

  test('Should return an IPv6 address of the connection', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv6, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) => request.response.close());

    final request = await client.getUrl(
      Uri.parse('http://[::1]:${server.port}/'),
    );
    final info = (await request.close()).connectionInfo!;

    expect(info.remoteAddress, InternetAddress.loopbackIPv6);
    expect(info.remotePort, server.port);
  });

  group('done', () {
    test('Should complete with the response of close', () async {
      final request = await client.getUrl(url());
      final done = request.done;

      final response = await request.close();

      expect(await done, same(response));
    });

    test('Should complete before close if the response is early', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((socket) async {
        await socket.first;
        socket.write('HTTP/1.1 202 Accepted\r\nContent-Length: 0\r\n\r\n');
        await socket.flush();
      });
      final request = await client.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}'),
      );

      request.add([1]);

      expect((await request.done).statusCode, 202);
      await request.close();
    });

    test('Should fail like close', () async {
      final request = await client.getUrl(await refusedUrl());

      final done = expectLater(
        request.done,
        throwsA(isA<OxHttpConnectionException>()),
      );
      await expectLater(
        request.close(),
        throwsA(isA<OxHttpConnectionException>()),
      );
      await done;
    });

    test('Should fail if the request is aborted before it is sent', () async {
      final unhandled = <Object>[];
      await runZonedGuarded(() async {
        final request = await client.postUrl(url());

        request.abort();

        final cancelled = throwsA(isA<OxHttpCancelException>());
        await expectLater(request.done, cancelled);
        await request.addStream(Stream.value([1]));
        await expectLater(request.close(), cancelled);
      }, (error, _) => unhandled.add(error));
      expect(unhandled, isEmpty);
    });
  });

  group('Empty body', () {
    /// Returns a request to a server that redirects it to [url].
    Future<HttpClientRequest> redirected(String method) async {
      final redirecting = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => redirecting.close(force: true));
      redirecting.listen(
        (request) => request.response.redirect(url('/status/203')),
      );
      final request = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${redirecting.port}'),
      );
      return request..contentLength = 0;
    }

    test('Should not prevent redirects if it is a stream', () async {
      // `IOClient` of `package:http` sends every request without a body like this.
      final request = await redirected('GET');
      final response = await const Stream<List<int>>.empty().pipe(
        request,
      ) as HttpClientResponse;
      expect(response.statusCode, 203);
      await response.drain<void>();
    });

    test('Should fail if it is not empty', () async {
      final request = await redirected('GET');
      request.add([1, 2, 3]);
      await expectLater(request.close(), throwsA(isA<HttpException>()));
    });
  });

  test('Should return 4xx and 5xx responses', () async {
    for (final status in [404, 500]) {
      final request = await client.postUrl(url('/status/$status'));
      request.write('details');
      final response = await request.close();

      expect(response.statusCode, status);
      expect(await utf8.decodeStream(response), 'details');
    }
  });
}
