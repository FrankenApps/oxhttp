import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:oxhttp/oxhttp.dart' hide HttpHeaders, HttpRequest, HttpResponse;
import 'package:oxhttp/oxhttp.dart' as ox show HttpHeaders;
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('oxhttp_file_transfer');
    addTearDown(() => directory.deleteSync(recursive: true));
  });

  /// Starts a server that answers with [handler] and returns its URL.
  Future<String> serve(
    FutureOr<void> Function(HttpRequest request, HttpResponse response) handler,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await handler(request, request.response);
      await request.response.close();
    });
    return 'http://127.0.0.1:${server.port}';
  }

  /// Creates a client without a proxy that is disposed after the test.
  Future<OxHttpClient> createClient({
    bool throwOnStatusCode = true,
    List<Interceptor>? interceptors,
  }) async {
    final client = await OxHttpClient.create(
      settings: ClientSettings(
        proxySettings: const ProxySettings.noProxy(),
        throwOnStatusCode: throwOnStatusCode,
      ),
      interceptors: interceptors,
    );
    addTearDown(client.dispose);
    return client;
  }

  /// Returns the path of [name] in the directory of the test.
  String pathOf(String name) => '${directory.path}/$name';

  /// Returns the names and contents of the files in the directory of the test.
  Map<String, String> files() => {
    for (final file in directory.listSync().cast<File>())
      file.uri.pathSegments.last: file.readAsStringSync(),
  };

  group('uploadFile', () {
    test('Should send the file with its length', () async {
      late HttpRequest received;
      late List<int> body;
      final url = await serve((request, response) async {
        received = request;
        body = await request.expand((chunk) => chunk).toList();
        response.write('ok');
      });
      // Longer than one chunk read by Rust.
      final content = List.generate(300000, (i) => i % 251);
      File(pathOf('file')).writeAsBytesSync(content);
      final progress = <(int, int)>[];

      final client = await createClient();
      final response = await client.uploadFile(
        url,
        pathOf('file'),
        headers: const ox.HttpHeaders.rawMap({
          'content-type': 'image/png',
          'content-length': '1',
        }),
        onSendProgress: (sent, total) => progress.add((sent, total)),
      );

      expect(response.body, 'ok');
      expect(received.method, 'PUT');
      expect(received.headers['content-length'], ['300000']);
      expect(received.headers['content-type'], ['image/png']);
      expect(received.headers['transfer-encoding'], isNull);
      expect(body, content);
      expect(progress.last, (300000, 300000));
      expect(progress.map((e) => e.$2).toSet(), {300000});
    });

    test('Should send an empty file and other methods', () async {
      late HttpRequest received;
      final url = await serve((request, _) => received = request);
      File(pathOf('file')).createSync();
      final progress = <(int, int)>[];

      await OxHttp.uploadFile(
        url,
        pathOf('file'),
        method: HttpMethod.post,
        onSendProgress: (sent, total) => progress.add((sent, total)),
      );

      expect(received.method, 'POST');
      expect(received.contentLength, 0);
      expect(progress, [(0, 0)]);
    });

    test('Should throw if the file cannot be opened', () async {
      final client = await createClient();
      for (final path in [pathOf('missing'), directory.path]) {
        await expectLater(
          client.uploadFile('http://127.0.0.1:1', path),
          throwsA(
            isA<OxHttpFileException>().having(
              (e) => e.message,
              'message',
              contains('Failed to open file'),
            ),
          ),
        );
      }
    });

    test('Should send the whole file again on a retry', () async {
      final bodies = <String>[];
      final url = await serve((request, response) async {
        bodies.add(await utf8.decodeStream(request));
        response.statusCode = bodies.length == 1 ? 503 : 200;
      });
      File(pathOf('file')).writeAsStringSync('content');
      final progress = <(int, int)>[];

      final client = await createClient(interceptors: [RetryInterceptor()]);
      await client.uploadFile(
        url,
        pathOf('file'),
        onSendProgress: (sent, total) => progress.add((sent, total)),
      );

      expect(bodies, ['content', 'content']);
      expect(progress.last, (7, 7));
    });

    test('Should not follow a redirect that repeats the body', () async {
      final url = await serve((request, response) async {
        await request.drain<void>();
        response
          ..statusCode = 307
          ..headers.set('location', '/other');
      });
      File(pathOf('file')).writeAsStringSync('content');

      final client = await createClient();
      final response = await client.uploadFile(url, pathOf('file'));
      expect(response.statusCode, 307);
    });
  });

  group('downloadFile', () {
    test('Should save the body and replace an existing file', () async {
      final content = 'content' * 50000;
      final url = await serve((_, response) {
        response
          ..contentLength = content.length
          ..write(content);
      });
      File(pathOf('file')).writeAsStringSync('old');
      final progress = <(int, int)>[];

      final client = await createClient();
      final response = await client.downloadFile(
        url,
        pathOf('file'),
        onReceiveProgress: (count, total) => progress.add((count, total)),
      );

      expect(response.path, pathOf('file'));
      expect(response.statusCode, 200);
      expect(response.headerMap['content-length'], '${content.length}');
      expect(files(), {'file': content});
      expect(progress.last, (content.length, content.length));
    });

    test('Should save the decompressed body of a new file', () async {
      final url = await serve((_, response) {
        response
          ..headers.set('content-encoding', 'gzip')
          ..add(gzip.encode(utf8.encode('content')));
      });
      final progress = <(int, int)>[];
      await OxHttp.downloadFile(
        url,
        pathOf('file'),
        overwrite: false,
        onReceiveProgress: (count, total) => progress.add((count, total)),
      );
      expect(files(), {'file': 'content'});
      expect(progress.last, (7, 7));
    });

    test(
      'Should not send a request if the file must not be replaced',
      () async {
        var requests = 0;
        final url = await serve((_, _) => requests++);
        File(pathOf('file')).writeAsStringSync('old');

        final client = await createClient();
        await expectLater(
          client.downloadFile(url, pathOf('file'), overwrite: false),
          throwsA(
            isA<OxHttpFileExistsException>().having(
              (e) => e.path,
              'path',
              pathOf('file'),
            ),
          ),
        );
        expect(requests, 0);
        expect(files(), {'file': 'old'});
      },
    );

    test('Should keep a file that appears during the download', () async {
      final url = await serve((_, response) {
        File(pathOf('file')).writeAsStringSync('other');
        response.write('content');
      });
      final client = await createClient();
      await expectLater(
        client.downloadFile(url, pathOf('file'), overwrite: false),
        throwsA(isA<OxHttpFileExistsException>()),
      );
      expect(files(), {'file': 'other'});
    });

    test('Should keep the file on every status but 2xx', () async {
      final url = await serve((request, response) {
        response.statusCode = int.parse(request.uri.queryParameters['code']!);
        if (response.statusCode != 304) {
          response.write('error page');
        }
      });
      File(pathOf('file')).writeAsStringSync('old');

      for (final throwOnStatusCode in [true, false]) {
        final client = await createClient(throwOnStatusCode: throwOnStatusCode);
        for (final code in [304, 404, 500]) {
          await expectLater(
            client.downloadFile(url, pathOf('file'), query: {'code': '$code'}),
            throwsA(
              isA<OxHttpStatusCodeException>()
                  .having((e) => e.statusCode, 'statusCode', code)
                  .having(
                    (e) => e.body,
                    'body',
                    code == 304 ? '' : 'error page',
                  ),
            ),
          );
        }
      }
      expect(files(), {'file': 'old'});
    });

    test('Should throw if the file cannot be written', () async {
      var requests = 0;
      final url = await serve((_, _) => requests++);
      final client = await createClient();
      for (final path in [pathOf('missing/file'), directory.path, '']) {
        await expectLater(
          client.downloadFile(url, path),
          throwsA(
            isA<OxHttpFileException>().having(
              (e) => e.message,
              'message',
              contains('Failed to save file'),
            ),
          ),
        );
      }
      expect(requests, 0);
    });

    test('Should pass interceptors and be retried', () async {
      var requests = 0;
      final url = await serve((request, response) {
        response.statusCode = ++requests == 1 ? 503 : 200;
        response.write(request.headers.value('x-test'));
      });
      final responses = <Object>[];
      final client = await createClient(
        interceptors: [
          SimpleInterceptor(
            beforeRequest: (request) async => Interceptor.next(
              request.copyWith(
                headers: const ox.HttpHeaders.rawMap({'x-test': 'value'}),
              ),
            ),
            afterResponse: (response) async {
              responses.add(response);
              return Interceptor.next();
            },
          ),
          RetryInterceptor(),
        ],
      );
      await client.downloadFile(url, pathOf('file'));
      expect(requests, 2);
      expect(responses, everyElement(isA<HttpFileResponse>()));
      expect(responses, isNotEmpty);
      expect(files(), {'file': 'value'});
    });

    test('Should save concurrent downloads to their own files', () async {
      final url = await serve(
        (request, response) => response.write(request.uri.path),
      );
      final client = await createClient();
      await Future.wait([
        for (var i = 0; i < 50; i++)
          client.downloadFile('$url/$i', pathOf('$i')),
      ]);
      expect(files(), {for (var i = 0; i < 50; i++) '$i': '/$i'});
    });

    test('Should require a target', () {
      expect(
        () => BaseHttpRequest(url: '', expectBody: HttpExpectBody.file),
        throwsArgumentError,
      );
    });
  });
}
