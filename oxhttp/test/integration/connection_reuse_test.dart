import 'dart:io';

import 'package:oxhttp/oxhttp.dart'
    show ClientSettings, OxHttp, OxHttpClient, ProxySettings, TimeoutSettings;
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

  for (final (name, timeouts) in [
    ('by default', null),
    ('with timeouts', const TimeoutSettings(timeout: Duration(seconds: 30))),
    (
      'with a keep-alive timeout',
      const TimeoutSettings(keepAliveTimeout: Duration(seconds: 1)),
    ),
  ]) {
    test('Should reuse an idle connection $name', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final ports = <int>[];
      server.listen((request) {
        ports.add(request.connectionInfo!.remotePort);
        request.response.close();
      });
      final client = await OxHttpClient.create(
        settings: ClientSettings(
          proxySettings: const ProxySettings.noProxy(),
          timeoutSettings: timeouts,
        ),
      );
      addTearDown(client.dispose);

      for (var i = 0; i < 2; i++) {
        await client.get('http://127.0.0.1:${server.port}');
        // Longer than the keep-alive timeout, which must not close the connection.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
      expect(ports, hasLength(2));
      expect(ports.toSet(), hasLength(1));
    });
  }
}
