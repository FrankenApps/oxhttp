import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

void main() {
  final custom = ClientSettings(
    baseUrl: 'https://example.com',
    cookieSettings: const CookieSettings(storeCookies: true),
    timeoutSettings: const TimeoutSettings(timeout: Duration(seconds: 3)),
    proxySettings: const ProxySettings.proxy('http://proxy.test:8080'),
    redirectSettings: RedirectSettings.limited(5),
    tlsSettings: const TlsSettings(rootCertSource: RootCertSource.none),
    dnsSettings: DnsSettings.static(fallback: '127.0.0.1'),
    poolSettings: const PoolSettings(maxIdlePerHost: 1),
    defaultHeaders: const HttpHeaders.rawMap({'x-default': '1'}),
    decompress: false,
    userAgent: 'agent',
  );

  test('Should keep every setting that is not passed to copyWith', () {
    final copy = custom.copyWith();
    expect(copy.baseUrl, custom.baseUrl);
    expect(copy.cookieSettings, same(custom.cookieSettings));
    expect(copy.timeoutSettings, same(custom.timeoutSettings));
    expect(copy.proxySettings, same(custom.proxySettings));
    expect(copy.redirectSettings, same(custom.redirectSettings));
    expect(copy.tlsSettings, same(custom.tlsSettings));
    expect(copy.dnsSettings, same(custom.dnsSettings));
    expect(copy.poolSettings, same(custom.poolSettings));
    expect(copy.defaultHeaders, same(custom.defaultHeaders));
    expect(copy.decompress, custom.decompress);
    expect(copy.userAgent, custom.userAgent);
  });

  test('Should limit the TLS versions with the public API', () {
    const tls = TlsSettings(
      minTlsVersion: TlsVersion.tls12,
      maxTlsVersion: TlsVersion.tls13,
    );
    expect(tls.minTlsVersion, TlsVersion.tls12);
    expect(tls.maxTlsVersion, TlsVersion.tls13);
  });

  test('Should replace settings with explicit default constants', () {
    const cookies = CookieSettings.none();
    const timeouts = TimeoutSettings();
    const proxy = ProxySettings.noProxy();
    const redirects = RedirectSettings.none();
    const tls = TlsSettings();
    const dns = DnsSettings.static();
    const pool = PoolSettings();
    const headers = HttpHeaders.empty;
    final copy = custom.copyWith(
      cookieSettings: cookies,
      timeoutSettings: timeouts,
      proxySettings: proxy,
      redirectSettings: redirects,
      tlsSettings: tls,
      dnsSettings: dns,
      poolSettings: pool,
      defaultHeaders: headers,
      decompress: true,
    );
    expect(copy.cookieSettings, same(cookies));
    expect(copy.timeoutSettings, same(timeouts));
    expect(copy.proxySettings, same(proxy));
    expect(copy.redirectSettings, same(redirects));
    expect(copy.tlsSettings, same(tls));
    expect(copy.dnsSettings, same(dns));
    expect(copy.poolSettings, same(pool));
    expect(copy.defaultHeaders, same(headers));
    expect(copy.decompress, isTrue);
  });

  test('Should throw on an invalid number of redirects', () {
    for (final maxRedirects in [-1, 1 << 32]) {
      expect(() => RedirectSettings.limited(maxRedirects), throwsArgumentError);
    }
  });

  test('Should replace settings with null', () {
    final copy = custom.copyWith(
      baseUrl: null,
      cookieSettings: null,
      timeoutSettings: null,
      proxySettings: null,
      redirectSettings: null,
      tlsSettings: null,
      dnsSettings: null,
      poolSettings: null,
      defaultHeaders: null,
      userAgent: null,
    );
    expect(copy.baseUrl, isNull);
    expect(copy.cookieSettings, isNull);
    expect(copy.timeoutSettings, isNull);
    expect(copy.proxySettings, isNull);
    expect(copy.redirectSettings, isNull);
    expect(copy.tlsSettings, isNull);
    expect(copy.dnsSettings, isNull);
    expect(copy.poolSettings, isNull);
    expect(copy.defaultHeaders, isNull);
    expect(copy.userAgent, isNull);
  });
}
