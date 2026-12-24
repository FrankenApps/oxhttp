import 'dart:convert';
import 'dart:io';

import 'package:http/io_client.dart';
import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

void main() {
  final compressed = gzip.encode(utf8.encode('some compressed text'));
  late String url;

  /// The `Accept-Encoding` headers of the received requests.
  final accepted = <String?>[];

  setUpAll(OxHttp.init);

  setUp(() async {
    accepted.clear();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    url = 'http://127.0.0.1:${server.port}';
    server.listen((request) {
      accepted.add(request.headers.value('accept-encoding'));
      request.response
        ..headers.set('content-encoding', 'gzip')
        ..contentLength = compressed.length
        ..add(compressed)
        ..close();
    });
  });

  /// Returns settings with [decompress].
  ClientSettings settings({required bool decompress}) => ClientSettings(
    proxySettings: const ProxySettings.noProxy(),
    decompress: decompress,
  );

  test('Should decompress bodies by default', () async {
    final response = await OxHttp.get(
      url,
      settings: const ClientSettings(proxySettings: ProxySettings.noProxy()),
    );
    expect(response.body, 'some compressed text');
    expect(response.headerMap, isNot(contains('content-encoding')));
    for (final encoding in ['gzip', 'br', 'zstd', 'deflate']) {
      expect(accepted.single, contains(encoding));
    }
  });

  test('Should return bodies as sent without decompression', () async {
    final client = await OxHttpClient.create(
      settings: settings(decompress: false),
    );
    addTearDown(client.dispose);

    final response = await client.getBytes(url);
    expect(response.body, compressed);
    expect(response.headerMap['content-encoding'], 'gzip');
    expect(response.headerMap['content-length'], '${compressed.length}');

    final streamed = await client.getStream(
      url,
      headers: const HttpHeaders.rawMap({'Accept-Encoding': 'gzip'}),
    );
    expect(await streamed.body.expand((chunk) => chunk).toList(), compressed);
    expect(accepted, [null, 'gzip']);
  });

  test('Should save the compressed body without decompression', () async {
    final directory = Directory.systemTemp.createTempSync('oxhttp');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/file.gz';
    await OxHttp.downloadFile(url, path, settings: settings(decompress: false));
    expect(File(path).readAsBytesSync(), compressed);
  });

  for (final decompress in [true, false]) {
    test(
      'Should report the compression to dart:io with decompress: $decompress',
      () async {
        final client = await IoCompatibleClient.create(
          settings: settings(decompress: decompress),
        );
        addTearDown(client.close);
        expect(client.autoUncompress, decompress);

        final request = await client.getUrl(Uri.parse(url));
        final response = await request.close();
        expect(
          response.compressionState,
          decompress
              ? HttpClientResponseCompressionState.notCompressed
              : HttpClientResponseCompressionState.compressed,
        );
        expect(
          await response.expand((chunk) => chunk).toList(),
          decompress ? utf8.encode('some compressed text') : compressed,
        );

        final viaHttp = await IOClient(client).get(Uri.parse(url));
        expect(
          viaHttp.bodyBytes,
          decompress ? utf8.encode('some compressed text') : compressed,
        );
      },
    );
  }

  test('Should report the idle timeout of the pool to dart:io', () async {
    for (final (pool, expected) in [
      (null, const Duration(seconds: 90)),
      (
        const PoolSettings(idleTimeout: Duration(seconds: 5)),
        const Duration(seconds: 5),
      ),
      (const PoolSettings(idleTimeout: null), const Duration(days: 365)),
    ]) {
      final client = await IoCompatibleClient.create(
        settings: ClientSettings(poolSettings: pool),
      );
      addTearDown(client.close);
      expect(client.idleTimeout, expected);
    }
  });
}
