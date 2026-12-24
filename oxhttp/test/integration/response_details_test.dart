import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:oxhttp/oxhttp.dart' hide HttpHeaders, HttpResponse;
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

  group('reasonPhrase', () {
    /// Starts a server that answers with [statusLine] and returns its URL.
    Future<String> serve(List<int> statusLine) async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((socket) async {
        await socket.first;
        socket
          ..add(statusLine)
          ..write('\r\nContent-Length: 0\r\nConnection: close\r\n\r\n');
        await socket.flush();
        await socket.close();
      });
      return 'http://127.0.0.1:${server.port}';
    }

    for (final (statusLine, phrase) in [
      ('HTTP/1.1 200 OK', 'OK'),
      ('HTTP/1.1 200 Everything Fine', 'Everything Fine'),
      ('HTTP/1.1 599 Custom', 'Custom'),
      ('HTTP/1.1 200 ', ''),
      ('HTTP/1.1 200 Schön', ''),
    ]) {
      test('Should be "$phrase" for "$statusLine"', () async {
        final url = await serve(utf8.encode(statusLine));
        const settings = ClientSettings(
          proxySettings: ProxySettings.noProxy(),
          throwOnStatusCode: false,
        );

        final text = await OxHttp.get(url, settings: settings);
        expect(text.reasonPhrase, phrase);
        final stream = await OxHttp.getStream(url, settings: settings);
        expect(stream.reasonPhrase, phrase);

        final httpClient = await OxHttpCompatibleClient.create(
          settings: settings,
        );
        addTearDown(httpClient.close);
        final http.Response response = await httpClient.get(Uri.parse(url));
        expect(response.reasonPhrase, phrase);

        final ioClient = await IoCompatibleClient.create(settings: settings);
        addTearDown(ioClient.close);
        final request = await ioClient.getUrl(Uri.parse(url));
        expect((await request.close()).reasonPhrase, phrase);
      });
    }
  });

  test('Should return the address of the proxy if one is used', () async {
    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => proxy.close(force: true));
    proxy.listen((request) => request.response.close());

    final response = await OxHttp.get(
      'http://example.test:1234/',
      settings: ClientSettings(
        proxySettings: ProxySettings.proxy('http://127.0.0.1:${proxy.port}'),
      ),
    );

    expect(response.remoteIp, '127.0.0.1');
    expect(response.remotePort, proxy.port);
  });

  group('certificate', () {
    const fixtures = 'test/fixtures/websocket';

    /// Trusts any certificate, on a client without a proxy.
    const settings = ClientSettings(
      proxySettings: ProxySettings.noProxy(),
      tlsSettings: TlsSettings(verifyCertificates: false),
    );

    /// Returns the URL of [server] with [scheme], which answers every request with
    /// `size` bytes.
    String start(HttpServer server, String scheme) {
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        final size = int.parse(request.uri.queryParameters['size'] ?? '0');
        request.response
          ..add(List.filled(size, 0x61))
          ..close();
      });
      return '$scheme://127.0.0.1:${server.port}/';
    }

    /// Starts a TLS server with the certificate of the fixtures and returns its URL.
    Future<String> startSecure() async {
      final context = SecurityContext()
        ..useCertificateChain('$fixtures/server.pem')
        ..usePrivateKey('$fixtures/server.key');
      return start(
        await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context),
        'https',
      );
    }

    /// Returns the values of all fields of [certificate].
    List<Object?> fields(X509Certificate? certificate) => [
      certificate?.der,
      certificate?.pem,
      certificate?.sha1,
      certificate?.subject,
      certificate?.issuer,
      certificate?.startValidity,
      certificate?.endValidity,
    ];

    test('Should equal the one dart:io reports', () async {
      final url = await startSecure();
      final reference = HttpClient()
        ..badCertificateCallback = (_, _, _) => true;
      addTearDown(reference.close);
      final expected = fields(
        (await (await reference.getUrl(Uri.parse(url))).close()).certificate,
      );
      expect(expected[3], '/CN=localhost');

      final client = await IoCompatibleClient.create(settings: settings);
      addTearDown(client.close);
      // The second request reuses the connection.
      for (var i = 0; i < 2; i++) {
        final response = await (await client.getUrl(Uri.parse(url))).close();
        expect(fields(response.certificate), expected);
        await response.drain<void>();
      }
    });

    test('Should be available with every kind of verification', () async {
      final url = await startSecure();
      final ca = await File('$fixtures/ca.pem').readAsString();
      final pinned = TlsSettings(
        rootCertSource: RootCertSource.none,
        trustedRootCertificates: [ca],
        certificatePins: [
          const CertificatePin.publicKey(
            'taTRY8PLLrlS1ULWFG5GNTEdwHB60FoyE+64O0sDMsI=',
          ),
        ],
      );
      final platform = TlsSettings(
        rootCertSource: RootCertSource.platform,
        trustedRootCertificates: [ca],
      );
      for (final tlsSettings in [pinned, platform]) {
        final response = await OxHttp.get(
          url,
          settings: settings.copyWith(tlsSettings: tlsSettings),
        );
        expect(response.certificate?.subject, '/CN=localhost');
      }
    });

    test('Should be available for every kind of body', () async {
      final url = await startSecure();
      final client = await OxHttpClient.create(settings: settings);
      addTearDown(client.dispose);
      final file = File(
        '${Directory.systemTemp.createTempSync('oxhttp').path}/file',
      );
      addTearDown(() => file.parent.delete(recursive: true));

      final responses = [
        for (final size in [1, 100000]) ...[
          await client.get('$url?size=$size'),
          await client.getBytes('$url?size=$size'),
          await client.getBytes(
            '$url?size=$size',
            onReceiveProgress: (_, _) {},
          ),
          await client.getStream('$url?size=$size'),
          await client.downloadFile('$url?size=$size', file.path),
        ],
      ];

      for (final response in responses) {
        expect(response.certificate?.subject, '/CN=localhost');
        expect(response.reasonPhrase, 'OK');
        expect(response.remoteIp, '127.0.0.1');
        expect(response.remotePort, Uri.parse(url).port);
        expect(response.localPort, isPositive);
      }
    });

    test('Should be null without TLS', () async {
      final url = start(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        'http',
      );
      final response = await OxHttp.get(url, settings: settings);
      expect(response.certificate, isNull);
    });
  });
}
