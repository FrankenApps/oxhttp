import 'dart:convert';
import 'dart:io';

import 'package:oxhttp/oxhttp.dart' show IoCompatibleClient, OxHttp;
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
          response.statusCode = HttpStatus.requestEntityTooLarge;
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
}
