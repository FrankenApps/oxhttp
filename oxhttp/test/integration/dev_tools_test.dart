import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:http_profile/http_profile.dart';
import 'package:oxhttp/oxhttp.dart'
    show
        ClientSettings,
        HttpHeaders,
        OxHttp,
        OxHttpClient,
        OxHttpConnectionException,
        OxWebSocketException,
        ProxySettings;
import 'package:test/test.dart';

void main() {
  late OxHttpClient client;

  setUpAll(() async {
    await OxHttp.init();
    HttpClientRequestProfile.profilingEnabled = true;
    client = await OxHttpClient.create(
      settings: const ClientSettings(proxySettings: ProxySettings.noProxy()),
    );
  });

  tearDownAll(() {
    HttpClientRequestProfile.profilingEnabled = false;
    client.dispose();
  });

  /// Starts a server that sends `con` of the 7 bytes of the body and then waits for
  /// [then] before it closes the connection. Returns its URL.
  Future<String> serve(Future<void> Function(Socket socket) then) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) async {
      await socket.first;
      socket.write('HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\ncon');
      await socket.flush();
      await then(socket);
      await socket.close();
    });
    return 'http://127.0.0.1:${server.port}';
  }

  /// Returns the DevTools entry of the only request to [url], after pending updates.
  Future<Map<String, dynamic>> entry(String url) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    // The analyzer uses the dart:developer of Flutter's sky_engine, which lacks it.
    // ignore: undefined_function
    return getHttpClientProfilingData().singleWhere(
      (entry) => entry['requestUri'] == url,
    );
  }

  /// Returns the response data of [entry].
  Map<String, dynamic> response(Map<String, dynamic> entry) =>
      entry['responseData'] as Map<String, dynamic>;

  /// Returns the response body of [entry].
  String body(Map<String, dynamic> entry) =>
      utf8.decode(entry['responseBodyBytes'] as List<int>);

  test('Should show the default headers of the client', () async {
    final url = await serve((socket) async => socket.write('tent'));
    await OxHttp.get(
      url,
      headers: const HttpHeaders.rawMap({'X-Both': 'request'}),
      settings: const ClientSettings(
        proxySettings: ProxySettings.noProxy(),
        defaultHeaders: HttpHeaders.rawMap({
          'x-both': 'default',
          'x-default': 'default',
        }),
      ),
    );
    final request = (await entry(url))['requestData'] as Map<String, dynamic>;
    expect(request['headers'], {
      'X-Both': ['request'],
      'x-default': ['default'],
    });
  });

  test('Should show a streamed response from its beginning', () async {
    final release = Completer<void>();
    final url = await serve((socket) async {
      await release.future;
      socket.write('tent');
      await socket.flush();
    });

    final streamed = await client.getStream(url);
    final received = StreamController<List<int>>();
    final ended = streamed.body.listen(received.add).asFuture<void>();
    await received.stream.first;
    var profile = await entry(url);
    expect(profile['requestEndTimestamp'], isNotNull);
    expect(response(profile)['statusCode'], 200);
    expect(response(profile)['reasonPhrase'], 'OK');
    expect(response(profile)['endTime'], isNull);
    expect(body(profile), 'con');

    release.complete();
    await ended;
    profile = await entry(url);
    expect(response(profile)['endTime'], isNotNull);
    expect(response(profile)['error'], isNull);
    expect(body(profile), 'content');
  });

  test('Should finish the entry of a cancelled stream', () async {
    final release = Completer<void>();
    addTearDown(release.complete);
    final url = await serve((_) => release.future);

    final streamed = await client.getStream(url);
    await streamed.body.first;

    final profile = await entry(url);
    expect(response(profile)['endTime'], isNotNull);
    expect(response(profile)['error'], contains('canceled'));
    expect(body(profile), 'con');
  });

  test('Should show the error of a failed stream', () async {
    final url = await serve((_) async {});

    final streamed = await client.getStream(url);
    await expectLater(
      streamed.body.drain<void>(),
      throwsA(isA<OxHttpConnectionException>()),
    );

    final profile = await entry(url);
    expect(response(profile)['endTime'], isNotNull);
    expect(response(profile)['error'], contains('UnexpectedEof'));
    expect(body(profile), 'con');
  });

  test('Should show the handshake of a WebSocket', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.uri.path == '/rejected') {
        request.response.statusCode = 403;
        await request.response.close();
      } else {
        await WebSocketTransformer.upgrade(request);
      }
    });

    final url = 'ws://127.0.0.1:${server.port}';
    final connection = await client.connectWebSocket(url);
    addTearDown(connection.abort);
    var profile = await entry(url);
    expect(response(profile)['statusCode'], 101);
    expect(response(profile)['endTime'], isNotNull);

    await expectLater(
      client.connectWebSocket('$url/rejected'),
      throwsA(isA<OxWebSocketException>()),
    );
    profile = await entry('$url/rejected');
    expect(response(profile)['statusCode'], 403);
    expect(response(profile)['endTime'], isNotNull);
  });

  test('Should show complete and failed bytes with progress', () async {
    final complete = await serve((socket) async {
      socket.write('tent');
      await socket.flush();
    });
    await client.getBytes(complete, onReceiveProgress: (_, _) {});
    var profile = await entry(complete);
    expect(response(profile)['statusCode'], 200);
    expect(response(profile)['endTime'], isNotNull);
    expect(body(profile), 'content');

    final failed = await serve((_) async {});
    await expectLater(
      client.getBytes(failed, onReceiveProgress: (_, _) {}),
      throwsA(isA<OxHttpConnectionException>()),
    );
    profile = await entry(failed);
    expect(response(profile)['endTime'], isNotNull);
    expect(response(profile)['error'], contains('UnexpectedEof'));
  });
}
