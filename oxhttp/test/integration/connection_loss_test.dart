import 'dart:convert';
import 'dart:io';

import 'package:oxhttp/oxhttp.dart'
    show
        ClientSettings,
        OxHttp,
        OxHttpClient,
        OxHttpConnectionException,
        OxHttpUnknownException,
        ProxySettings,
        TimeoutSettings;
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

  /// Starts a server that answers every request with [body] and then closes the
  /// connection, although it announced [length] bytes. Returns its URL.
  Future<String> serve(
    List<int> body, {
    required int length,
    String? encoding,
  }) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) async {
      await socket.first;
      socket
        ..write('HTTP/1.1 200 OK\r\nContent-Length: $length\r\n')
        ..write(encoding == null ? '' : 'Content-Encoding: $encoding\r\n')
        ..write('\r\n')
        ..add(body);
      await socket.flush();
      await socket.close();
    });
    return 'http://127.0.0.1:${server.port}';
  }

  /// Creates a client with [timeouts] that is disposed after the test.
  Future<OxHttpClient> client([TimeoutSettings? timeouts]) async {
    final client = await OxHttpClient.create(
      settings: ClientSettings(
        proxySettings: const ProxySettings.noProxy(),
        timeoutSettings: timeouts,
      ),
    );
    addTearDown(client.dispose);
    return client;
  }

  /// Matches the exception of a body that ended before its announced length.
  final throwsIncompleteBody = throwsA(
    isA<OxHttpConnectionException>().having(
      (e) => e.message,
      'message',
      contains('UnexpectedEof'),
    ),
  );

  test('Should report a body shorter than its content length', () async {
    final url = await serve(utf8.encode('partial'), length: 100);
    await expectLater((await client()).get(url), throwsIncompleteBody);
    final withReadTimeout = await client(
      const TimeoutSettings(readTimeout: Duration(seconds: 20)),
    );
    await expectLater(withReadTimeout.get(url), throwsIncompleteBody);
  });

  test('Should report a lost connection with a compressed body', () async {
    final data = gzip.encode(utf8.encode('some text that is compressed'));
    final url = await serve(
      data.sublist(0, data.length - 12),
      length: data.length,
      encoding: 'gzip',
    );
    await expectLater((await client()).get(url), throwsIncompleteBody);
  });

  test(
    'Should not take invalid compressed data for a lost connection',
    () async {
      final data = gzip.encode(utf8.encode('some text that is compressed'));
      final truncated = data.sublist(0, data.length - 12);
      for (final body in [truncated, utf8.encode('not compressed at all')]) {
        final url = await serve(body, length: body.length, encoding: 'gzip');
        await expectLater(
          (await client()).get(url),
          throwsA(
            isA<OxHttpUnknownException>().having(
              (e) => e.message,
              'message',
              allOf(
                isNotEmpty,
                isNot(contains('error decoding response body')),
              ),
            ),
          ),
        );
      }
    },
  );
}
