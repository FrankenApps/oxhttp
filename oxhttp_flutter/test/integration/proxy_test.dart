import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp/src/rust/api/client.dart' as rust_client;
import 'package:oxhttp/src/rust/frb_generated.dart';

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  setUpAll(() {
    mockApi = MockRustLibApi.createAndRegister();
    RustLib.initMock(api: mockApi);
  });

  /// Creates a client and returns the settings passed to the Rust side.
  Future<rust_client.ProxySettings?> rustSettings(
    ProxySettings proxySettings,
  ) async {
    late rust_client.ClientSettings settings;
    when<Future<rust_client.RequestClient>>(
      () => mockApi.crateApiHttpRegisterClient(
        settings: any(named: 'settings'),
      ),
    ).thenAnswer((invocation) async {
      settings = invocation.namedArguments[#settings];
      return FakeRequestClient();
    });

    await OxHttpClient.create(
      settings: ClientSettings(proxySettings: proxySettings),
    );

    return settings.proxySettings;
  }

  /// Creates a client and returns the proxies passed to the Rust side.
  Future<List<rust_client.CustomProxy>> rustProxies(
    ProxySettings proxySettings,
  ) async {
    final settings = await rustSettings(proxySettings);
    return (settings as rust_client.ProxySettings_CustomProxyList).field0;
  }

  test('Should pass the settings without a proxy list', () async {
    expect(
      await rustSettings(const ProxySettings.system()),
      const rust_client.ProxySettings.system(),
    );
    expect(
      await rustSettings(const ProxySettings.noProxy()),
      const rust_client.ProxySettings.noProxy(),
    );
  });

  test('Should pass the hosts that bypass the proxy', () async {
    final proxies = await rustProxies(
      const ProxySettings.proxy(
        'http://proxy.example.com:8080',
        noProxy: ['localhost', '192.168.0.0/16'],
      ),
    );

    expect(proxies, hasLength(1));
    expect(proxies.single.url, 'http://proxy.example.com:8080');
    expect(proxies.single.condition, rust_client.ProxyCondition.all);
    expect(proxies.single.noProxy, ['localhost', '192.168.0.0/16']);
  });

  test('Should bypass no host by default', () async {
    final proxies = await rustProxies(
      const ProxySettings.proxy('http://proxy.example.com:8080'),
    );

    expect(proxies.single.noProxy, isEmpty);
  });

  test('Should pass the bypassed hosts of each proxy in a list', () async {
    final proxies = await rustProxies(
      const ProxySettings.list([
        StaticProxy.http('http://proxy.example.com:80', noProxy: ['a.com']),
        StaticProxy.https('http://proxy.example.com:443'),
      ]),
    );

    expect(proxies.map((p) => p.condition), [
      rust_client.ProxyCondition.http,
      rust_client.ProxyCondition.https,
    ]);
    expect(proxies.map((p) => p.noProxy), [
      ['a.com'],
      isEmpty,
    ]);
  });
}
