import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart'
    show
        ClientSettings,
        HttpBody,
        OxHttp,
        OxHttpClient,
        OxHttpConnectionException,
        ProxySettings;
import 'package:test/test.dart';

/// A response body sent in two parts, the second within the time in which progress is
/// not reported again.
const _parts = ['con', 'tent'];

void main() {
  late HttpServer server;
  late OxHttpClient client;
  late String url;
  late List<(int, int)> progress;

  /// Records the progress of the request.
  void onProgress(int count, int total) => progress.add((count, total));

  setUpAll(() async {
    await OxHttp.init();
    client = await OxHttpClient.create(
      settings: const ClientSettings(proxySettings: ProxySettings.noProxy()),
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    url = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      await request.drain<void>();
      final response = request.response..bufferOutput = false;
      final length = request.uri.queryParameters['length'];
      if (length != null) {
        response.contentLength = int.parse(length);
      }
      for (final part in _parts) {
        response.write(part);
        await response.flush();
      }
      await response.close();
    });
  });

  tearDownAll(() async {
    client.dispose();
    await server.close(force: true);
  });

  setUp(() => progress = []);

  group('Receive progress', () {
    for (final (name, query, total) in [
      ('an unknown', <String, String>{}, -1),
      ('a known', {'length': '7'}, 7),
    ]) {
      test('Should end with all bytes for $name length', () async {
        final bytes = await client.getBytes(
          url,
          query: query,
          onReceiveProgress: onProgress,
        );
        expect(utf8.decode(bytes.body), 'content');
        expect(progress.first.$2, total);
        expect(progress.last, (7, 7));

        progress.clear();
        final response = await client.getStream(
          url,
          query: query,
          onReceiveProgress: onProgress,
        );
        await response.body.drain<void>();
        expect(progress.first.$2, total);
        expect(progress.last, (7, 7));
      });
    }

    test('Should not report a failed download as complete', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((socket) async {
        await socket.first;
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\ncon');
        await socket.flush();
        await socket.close();
      });

      final response = await client.getStream(
        'http://127.0.0.1:${server.port}',
        onReceiveProgress: onProgress,
      );
      final errors = <Object>[];
      final ended = Completer<void>();
      response.body.listen(null, onError: errors.add, onDone: ended.complete);
      await ended.future;
      expect(errors, [isA<OxHttpConnectionException>()]);
      expect(progress, [(3, 7)]);
    });
  });

  group('Send progress', () {
    for (final (name, length) in [('an unknown', null), ('a known', 7)]) {
      test('Should end with all bytes for $name length', () async {
        await client.put(
          url,
          body: HttpBody.stream(
            Stream.fromIterable(_parts.map(utf8.encode)),
            length: length,
          ),
          onSendProgress: onProgress,
        );
        expect(progress.first.$2, length ?? -1);
        expect(progress.last, (7, 7));
      });
    }

    test('Should end with zero for an empty body', () async {
      await client.put(
        url,
        body: HttpBody.bytes(Uint8List(0)),
        onSendProgress: onProgress,
      );
      expect(progress, [(0, 0)]);
    });
  });
}
