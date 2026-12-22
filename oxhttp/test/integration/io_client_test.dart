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

  /// The client under test.
  late IoCompatibleClient client;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      final segments = request.uri.pathSegments;
      try {
        if (segments case ['status', final code]) {
          response.statusCode = int.parse(code);
        }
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
}
