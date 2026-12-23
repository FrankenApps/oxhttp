import 'dart:async';
import 'dart:io';

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Uploads and downloads of files over every transport.
void defineFileTransferTests(E2eContext e2e) {
  /// Creates a directory that is deleted after the test.
  Directory createDirectory() {
    final directory = Directory.systemTemp.createTempSync('oxhttp_e2e');
    e2e.harness.addTearDown(() => directory.deleteSync(recursive: true));
    return directory;
  }

  /// Checks that [directory] only contains [file] with the content `old`.
  void expectUnchanged(Directory directory, File file) {
    expect(directory.listSync().map((e) => e.path), [file.path]);
    expect(file.readAsStringSync(), 'old');
  }

  for (final transport in Transport.values) {
    e2e.group('File transfers over ${transport.label}', () {
      e2e.test('Should upload a file with a content length', () async {
        final content = '0123456789abcdef-' * 20000;
        final file = File('${createDirectory().path}/file')
          ..writeAsStringSync(content);
        final progress = <(int, int)>[];

        final client = await e2e.client(transport);
        final response = await client.uploadFile(
          e2e.url(transport, '/echo'),
          file.path,
          onSendProgress: (sent, total) => progress.add((sent, total)),
        );

        final echo = Echo.of(response);
        expect(echo.method, 'PUT');
        expect(echo.header('content-length'), ['${content.length}']);
        expect(echo.header('transfer-encoding'), isEmpty);
        expect(echo.body == content, isTrue);
        expect(progress.last, (content.length, content.length));
      });

      e2e.test('Should replace a file with a download', () async {
        final directory = createDirectory();
        final file = File('${directory.path}/file')..writeAsStringSync('old');
        final progress = <int>[];

        final client = await e2e.client(transport);
        final response = await client.downloadFile(
          e2e.url(transport, '/stream'),
          file.path,
          query: {
            'id': 'download-${transport.name}',
            'chunks': '20',
            'interval_ms': '10',
            'chunk_bytes': '50000',
          },
          onReceiveProgress: (count, _) => progress.add(count),
        );

        expect(response.version, transport.version);
        final content = [
          for (var i = 0; i < 20; i++) 'chunk $i\n'.padRight(50000),
        ].join();
        expect(file.readAsStringSync() == content, isTrue);
        expect(directory.listSync(), hasLength(1));
        expect(progress.length, greaterThan(2));
        expect(progress.last, content.length);
      });

      e2e.test('Should keep the old file when cancelled', () async {
        final directory = createDirectory();
        final file = File('${directory.path}/file')..writeAsStringSync('old');
        final abort = Completer<void>();

        final client = await e2e.client(transport);
        await expectLater(
          client.downloadFile(
            e2e.url(transport, '/stream'),
            file.path,
            query: {'id': 'cancel-${transport.name}', 'chunks': '1000'},
            abortTrigger: abort.future,
            onReceiveProgress: (_, _) {
              if (!abort.isCompleted) {
                expect(directory.listSync(), hasLength(2));
                abort.complete();
              }
            },
          ),
          throwsA(isA<OxHttpCancelException>()),
        );
        expectUnchanged(directory, file);
      });

      e2e.test('Should keep the old file if the response is lost', () async {
        final directory = createDirectory();
        final file = File('${directory.path}/file')..writeAsStringSync('old');

        final client = await e2e.client(transport);
        await expectLater(
          client.downloadFile(e2e.url(transport, '/abort'), file.path),
          throwsA(isA<OxHttpConnectionException>()),
        );
        expectUnchanged(directory, file);
      });
    });
  }

  e2e.group('File transfers over HTTP/3', () {
    // The libraries of the other versions check this themselves.
    e2e.test('Should reject a body shorter than its length', () async {
      final directory = createDirectory();
      final file = File('${directory.path}/file')..writeAsStringSync('old');

      final client = await e2e.client(Transport.http3);
      await expectLater(
        client.downloadFile(
          e2e.url(Transport.http3, '/response-headers'),
          file.path,
          query: {'content-length': '1000'},
        ),
        throwsA(
          isA<OxHttpConnectionException>().having(
            (e) => e.message,
            'message',
            contains('2 of 1000 bytes'),
          ),
        ),
      );
      expectUnchanged(directory, file);
    });
  });
}
