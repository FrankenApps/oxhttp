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
    expect(copy.userAgent, custom.userAgent);
  });

  test('Should replace settings with explicit default constants', () {
    const cookies = CookieSettings.none();
    const timeouts = TimeoutSettings();
    const proxy = ProxySettings.noProxy();
    const redirects = RedirectSettings.none();
    const tls = TlsSettings();
    const dns = DnsSettings.static();
    final copy = custom.copyWith(
      cookieSettings: cookies,
      timeoutSettings: timeouts,
      proxySettings: proxy,
      redirectSettings: redirects,
      tlsSettings: tls,
      dnsSettings: dns,
    );
    expect(copy.cookieSettings, same(cookies));
    expect(copy.timeoutSettings, same(timeouts));
    expect(copy.proxySettings, same(proxy));
    expect(copy.redirectSettings, same(redirects));
    expect(copy.tlsSettings, same(tls));
    expect(copy.dnsSettings, same(dns));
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
      userAgent: null,
    );
    expect(copy.baseUrl, isNull);
    expect(copy.cookieSettings, isNull);
    expect(copy.timeoutSettings, isNull);
    expect(copy.proxySettings, isNull);
    expect(copy.redirectSettings, isNull);
    expect(copy.tlsSettings, isNull);
    expect(copy.dnsSettings, isNull);
    expect(copy.userAgent, isNull);
  });
}
