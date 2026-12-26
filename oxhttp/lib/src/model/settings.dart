import 'dart:convert';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'package:oxhttp/src/client/cookies.dart';
import 'package:oxhttp/src/logging.dart';
import 'package:oxhttp/src/model/cookie.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/rust/api/client.dart' as rust_client;
import 'package:oxhttp/src/rust/api/http.dart' as rust;

export 'package:oxhttp/src/rust/api/client.dart' show TlsVersion;

/// Sentinel defaults that let [ClientSettings.copyWith] tell "keep" from an explicit null.
const _keepBaseUrl = '__oxhttp_keep__';

///
/// The settings sentinels are instances of private subclasses: a public
/// constant such as `const TlsSettings()` is canonicalized, so it would be
/// identical to the sentinel and an explicit argument would be ignored.
const _keepCookieSettings = _KeepCookieSettings();
const _keepProxySettings = _KeepProxySettings();
const _keepRedirectSettings = _KeepRedirectSettings();
const _keepTlsSettings = _KeepTlsSettings();
const _keepDnsSettings = _KeepDnsSettings();
const _keepTimeoutSettings = _KeepTimeoutSettings();
const _keepPoolSettings = _KeepPoolSettings();
const _keepDefaultHeaders = HttpHeaders.list([('__oxhttp_keep__', '')]);
const _keepUserAgent = '__oxhttp_keep__';

/// The type of the [ClientSettings.copyWith] sentinel for cookie settings.
class _KeepCookieSettings extends CookieSettings {
  const _KeepCookieSettings();
}

/// The type of the [ClientSettings.copyWith] sentinel for proxy settings.
///
/// Extends a leaf, not the sealed [ProxySettings], to keep switches exhaustive.
class _KeepProxySettings extends NoProxy {
  const _KeepProxySettings() : super._();
}

/// The type of the [ClientSettings.copyWith] sentinel for redirect settings.
class _KeepRedirectSettings extends LimitedRedirects {
  const _KeepRedirectSettings() : super._(-1);
}

/// The type of the [ClientSettings.copyWith] sentinel for TLS settings.
class _KeepTlsSettings extends TlsSettings {
  const _KeepTlsSettings();
}

/// The type of the [ClientSettings.copyWith] sentinel for DNS settings.
class _KeepDnsSettings extends StaticDnsSettings {
  const _KeepDnsSettings() : super._();
}

/// The type of the [ClientSettings.copyWith] sentinel for timeout settings.
class _KeepTimeoutSettings extends TimeoutSettings {
  const _KeepTimeoutSettings();
}

/// The type of the [ClientSettings.copyWith] sentinel for pool settings.
class _KeepPoolSettings extends PoolSettings {
  const _KeepPoolSettings();
}

/// The configuration of a client.
class ClientSettings {
  /// Base URL to be prefixed to all requests.
  final String? baseUrl;

  /// Configuration options for cookie handling.
  final CookieSettings? cookieSettings;

  /// The preferred HTTP version to use.
  final HttpVersionPref httpVersionPref;

  /// Timeout and keep alive settings.
  final TimeoutSettings? timeoutSettings;

  /// Throws an exception if the status code is 4xx or 5xx.
  final bool throwOnStatusCode;

  /// Proxy settings.
  /// By default, the proxies in the environment variables `HTTP_PROXY`,
  /// `HTTPS_PROXY`, `ALL_PROXY` and `NO_PROXY` are used. Use
  /// [ProxySettings.system] for those in the settings of the operating system.
  /// [HttpVersionPref.http3] does not support proxies and ignores them.
  final ProxySettings? proxySettings;

  /// Redirect settings.
  /// By default, the client will follow maximum 10 redirects.
  /// See: https://docs.rs/reqwest/latest/reqwest/redirect/struct.Policy.html
  final RedirectSettings? redirectSettings;

  /// TLS settings.
  final TlsSettings? tlsSettings;

  /// DNS settings and resolver overrides.
  final DnsSettings? dnsSettings;

  /// Which idle connections are kept for later requests.
  /// By default, all of them for 90 seconds.
  final PoolSettings? poolSettings;

  /// Headers sent with every request, e.g. `Accept-Language` or an API key.
  ///
  /// A header of the request replaces the default values with the same name. So do the
  /// content type of a JSON, form or multipart body, and [userAgent].
  ///
  /// The headers are sent to every server that the client is used for. As with the
  /// headers of a request, only credentials such as `Authorization` are removed if a
  /// redirect leads to another host. Interceptors do not see them.
  final HttpHeaders? defaultHeaders;

  /// Whether to request compressed responses (gzip, brotli, zstd, deflate) and to
  /// decompress their bodies, which removes the `Content-Encoding` header.
  ///
  /// If false, no `Accept-Encoding` header is sent unless the request has one, and
  /// bodies are returned as the server sends them.
  final bool decompress;

  /// A convenient way to set the User-Agent header.
  /// By default, there is no User-Agent header.
  final String? userAgent;

  /// Receives the log records of the client, both of the Dart side and of the
  /// Rust side (oxhttp, reqwest, hyper, rustls, ...). Nothing is logged if null.
  ///
  /// Requests and responses are logged at [Level.FINE], failures at
  /// [Level.INFO], and the internals of the Rust libraries down to
  /// [Level.FINE], or [Level.FINEST] if the native library is built in debug
  /// mode. Rust records are only forwarded up to the effective level
  /// of the logger and carry their Rust module in brackets, e.g.
  /// `[reqwest::connect]`. Records of shared connection tasks that cannot be
  /// attributed to one client go to the loggers of all clients.
  final Logger? logger;

  /// Creates settings; omitted values use the defaults of the Rust client.
  const ClientSettings({
    this.baseUrl,
    this.cookieSettings,
    this.httpVersionPref = HttpVersionPref.all,
    this.timeoutSettings,
    this.throwOnStatusCode = true,
    this.proxySettings,
    this.redirectSettings,
    this.tlsSettings,
    this.dnsSettings,
    this.poolSettings,
    this.defaultHeaders,
    this.decompress = true,
    this.userAgent,
    this.logger,
  });

  /// Returns a copy with the given fields replaced; nullable settings can be set
  /// to null explicitly, except [logger], which is kept if null.
  ClientSettings copyWith({
    String? baseUrl = _keepBaseUrl,
    CookieSettings? cookieSettings = _keepCookieSettings,
    HttpVersionPref? httpVersionPref,
    TimeoutSettings? timeoutSettings = _keepTimeoutSettings,
    bool? throwOnStatusCode,
    ProxySettings? proxySettings = _keepProxySettings,
    RedirectSettings? redirectSettings = _keepRedirectSettings,
    TlsSettings? tlsSettings = _keepTlsSettings,
    DnsSettings? dnsSettings = _keepDnsSettings,
    PoolSettings? poolSettings = _keepPoolSettings,
    HttpHeaders? defaultHeaders = _keepDefaultHeaders,
    bool? decompress,
    String? userAgent = _keepUserAgent,
    Logger? logger,
  }) {
    return ClientSettings(
      baseUrl: identical(baseUrl, _keepBaseUrl) ? this.baseUrl : baseUrl,
      cookieSettings: identical(cookieSettings, _keepCookieSettings)
          ? this.cookieSettings
          : cookieSettings,
      httpVersionPref: httpVersionPref ?? this.httpVersionPref,
      timeoutSettings: identical(timeoutSettings, _keepTimeoutSettings)
          ? this.timeoutSettings
          : timeoutSettings,
      throwOnStatusCode: throwOnStatusCode ?? this.throwOnStatusCode,
      proxySettings: identical(proxySettings, _keepProxySettings)
          ? this.proxySettings
          : proxySettings,
      redirectSettings: identical(redirectSettings, _keepRedirectSettings)
          ? this.redirectSettings
          : redirectSettings,
      tlsSettings: identical(tlsSettings, _keepTlsSettings)
          ? this.tlsSettings
          : tlsSettings,
      dnsSettings: identical(dnsSettings, _keepDnsSettings)
          ? this.dnsSettings
          : dnsSettings,
      poolSettings: identical(poolSettings, _keepPoolSettings)
          ? this.poolSettings
          : poolSettings,
      defaultHeaders: identical(defaultHeaders, _keepDefaultHeaders)
          ? this.defaultHeaders
          : defaultHeaders,
      decompress: decompress ?? this.decompress,
      userAgent: identical(userAgent, _keepUserAgent)
          ? this.userAgent
          : userAgent,
      logger: logger ?? this.logger,
    );
  }
}

/// Which idle connections a client keeps for later requests to the same server.
///
/// It does not limit the number of simultaneous requests or connections, and has no
/// effect on HTTP/3, whose connections are closed after 30 seconds without traffic.
class PoolSettings {
  /// How long an idle connection is kept. [Duration.zero] closes every connection
  /// after its request, null keeps it until the server closes it.
  final Duration? idleTimeout;

  /// The number of idle connections kept per host, or null for no limit. 0 closes
  /// every connection after its request.
  ///
  /// Numbers above 0 have no effect on HTTP/2, which uses a single connection per host.
  final int? maxIdlePerHost;

  /// Creates pool settings; by default, every idle connection is kept for 90 seconds.
  const PoolSettings({
    this.idleTimeout = const Duration(seconds: 90),
    this.maxIdlePerHost,
  }) : assert(maxIdlePerHost == null || maxIdlePerHost >= 0);
}

/// Cookie settings for the client.
/// Used to configure Cookie handling.
class CookieSettings {
  /// Automatically store cookies sent with a
  /// [Set-Cookie](https://mdn.io/docs/en-US/Headers/Set-Cookie) header
  /// and send them with later requests.
  ///
  /// The cookies are kept in memory for the lifetime of the client.
  /// Use `OxHttpClient.getCookies` to read them, e.g. to persist them,
  /// and [cookies] to supply them to a new client. `addCookie`, `removeCookie`
  /// and `removeAllCookies` of `OxHttpClient` change them later.
  final bool storeCookies;

  /// The cookies the client starts with, e.g. cookies returned by
  /// `OxHttpClient.getCookies` of a previous client.
  ///
  /// Expired cookies are ignored. Only used if [storeCookies] is true.
  /// Creating the client throws an [ArgumentError] for a cookie with an
  /// invalid name, value, domain or path.
  final List<OxHttpCookie> cookies;

  /// Creates cookie settings that store cookies by default.
  const CookieSettings({this.storeCookies = true, this.cookies = const []});

  /// Creates settings that do not store cookies.
  const CookieSettings._none() : storeCookies = false, cookies = const [];

  /// Disables any Cookie store and completly ignores Cookies.
  const factory CookieSettings.none() = CookieSettings._none;

  /// Returns a copy with the given fields replaced.
  CookieSettings copyWith({bool? storeCookies, List<OxHttpCookie>? cookies}) {
    return CookieSettings(
      storeCookies: storeCookies ?? this.storeCookies,
      cookies: cookies ?? this.cookies,
    );
  }
}

/// The proxy configuration of a client.
sealed class ProxySettings {
  /// Base constructor for the proxy variants.
  const ProxySettings();

  /// Disables all proxies, including those of the environment variables.
  const factory ProxySettings.noProxy() = NoProxy._;

  /// Uses the proxy configured in the settings of the operating system, e.g. of the
  /// current Wi-Fi network. Changed settings apply to new connections.
  ///
  /// - Android: requires the `oxhttp_flutter` package. Creating the client fails
  ///   without it.
  /// - iOS and macOS: a proxy that is configured automatically with a script (PAC) is
  ///   not supported; requests are sent directly then.
  /// - Windows and Linux: uses the environment variables, as by default.
  ///
  /// Does not support proxies that require authentication.
  const factory ProxySettings.system() = SystemProxy._;

  /// Use a single proxy for all requests.
  /// Example: `ProxySettings.proxy('http://localhost:8080')`
  ///
  /// Requests to hosts in [noProxy] bypass the proxy, see [StaticProxy.noProxy].
  const factory ProxySettings.proxy(String url, {List<String> noProxy}) =
      StaticProxy.all;

  /// Use a single static proxy for specific requests.
  ///
  /// Requests to hosts in [noProxy] bypass the proxy, see [StaticProxy.noProxy].
  const factory ProxySettings.static({
    required String url,
    required ProxyCondition condition,
    List<String> noProxy,
  }) = StaticProxy;

  /// Use a list of custom proxies.
  const factory ProxySettings.list(List<CustomProxy> proxies) = CustomProxyList;
}

/// Disables all proxies, including those of the environment variables.
class NoProxy extends ProxySettings {
  const NoProxy._();
}

/// Uses the proxy configured in the settings of the operating system.
class SystemProxy extends ProxySettings {
  const SystemProxy._();
}

/// A single proxy, also usable as an entry of [ProxySettings.list].
sealed class CustomProxy extends ProxySettings {
  /// Base constructor for the custom proxy variants.
  const CustomProxy._();
}

/// A proxy for the requests matching [condition].
class StaticProxy extends CustomProxy {
  /// The URL of the proxy server.
  final String url;

  /// Which requests to proxy.
  final ProxyCondition condition;

  /// Hosts that bypass this proxy, e.g. local or LAN hosts that a remote
  /// proxy cannot reach.
  ///
  /// Each entry has the format of a `NO_PROXY` environment variable entry:
  /// - an IP address (`127.0.0.1`) or a network in CIDR notation
  ///   (`192.168.0.0/16`),
  /// - a domain, which also matches its subdomains (`example.com` and
  ///   `.example.com` both match `www.example.com`),
  /// - `*` to bypass the proxy for all hosts.
  final List<String> noProxy;

  /// Creates a proxy for the requests matching [condition].
  const StaticProxy({
    required this.url,
    required this.condition,
    this.noProxy = const [],
  }) : super._();

  /// Creates a proxy for HTTP requests only.
  const StaticProxy.http(String url, {List<String> noProxy = const []})
    : this(url: url, condition: ProxyCondition.onlyHttp, noProxy: noProxy);

  /// Creates a proxy for HTTPS requests only.
  const StaticProxy.https(String url, {List<String> noProxy = const []})
    : this(url: url, condition: ProxyCondition.onlyHttps, noProxy: noProxy);

  /// Creates a proxy for all requests.
  const StaticProxy.all(String url, {List<String> noProxy = const []})
    : this(url: url, condition: ProxyCondition.all, noProxy: noProxy);
}

/// Uses the given proxies instead of those of the environment variables.
class CustomProxyList extends ProxySettings {
  /// A list of custom proxies.
  /// The first proxy that matches the request will be used.
  final List<CustomProxy> proxies;

  /// Creates settings using [proxies].
  const CustomProxyList(this.proxies);
}

/// Selects the requests a proxy is used for.
enum ProxyCondition {
  /// Proxy only HTTP requests.
  onlyHttp,

  /// Proxy only HTTPS requests.
  onlyHttps,

  /// Proxy all requests.
  all,
}

/// The redirect policy of a client or a single request.
sealed class RedirectSettings {
  /// Base constructor for the redirect variants.
  const RedirectSettings();

  /// Disables any redirects and exceptions related to redirects.
  const factory RedirectSettings.none() = NoRedirectSetting._;

  /// Limits the number of redirects.
  ///
  /// Throws an [ArgumentError] if [maxRedirects] is negative or does not fit
  /// into 32 bits. Use [RedirectSettings.unlimited] to follow every redirect.
  factory RedirectSettings.limited(int maxRedirects) => LimitedRedirects._(
    RangeError.checkValueInInterval(
      maxRedirects,
      0,
      0xFFFFFFFF,
      'maxRedirects',
    ),
  );

  /// Follows every redirect.
  ///
  /// A redirect loop only ends with [TimeoutSettings.timeout] or by cancelling
  /// the request.
  const factory RedirectSettings.unlimited() = UnlimitedRedirects._;
}

/// Disables any redirects.
class NoRedirectSetting extends RedirectSettings {
  const NoRedirectSetting._();
}

/// Limits the number of redirects.
class LimitedRedirects extends RedirectSettings {
  /// The maximum number of redirects to follow.
  final int maxRedirects;

  const LimitedRedirects._(this.maxRedirects);
}

/// Follows every redirect.
class UnlimitedRedirects extends RedirectSettings {
  const UnlimitedRedirects._();
}

/// TLS settings for the client.
/// Used to configure HTTPS connections.
class TlsSettings {
  /// Policy for trusting root certificates.
  /// Defaults to [RootCertSource.webpki].
  final RootCertSource rootCertSource;

  /// The trusted root certificates in PEM format.
  /// Either specify the root certificate or the full
  /// certificate chain. They are trusted in addition to [rootCertSource].
  /// To trust a single server certificate, use [certificatePins].
  /// Hint: PEM format starts with `-----BEGIN CERTIFICATE-----`.
  /// Creating the client throws an exception if one of the texts contains no
  /// certificate.
  final List<String> trustedRootCertificates;

  /// Verify the server's certificate.
  /// If set to `false`, the client will accept any certificate.
  /// This is insecure and should only be used for testing. Cannot be combined
  /// with [certificatePins].
  final bool verifyCertificates;

  /// If not empty, the certificate of the server must match one of these pins,
  /// in addition to the usual verification with the root certificates.
  ///
  /// With [RootCertSource.none] and no [trustedRootCertificates], a matching pin
  /// alone is sufficient, e.g. for a self-signed certificate. The host name and
  /// the validity period of the certificate are not checked then.
  ///
  /// The pins apply to every server of the client, including redirect targets
  /// and `https` proxies. Creating the client throws an [ArgumentError] for a
  /// malformed pin.
  final List<CertificatePin> certificatePins;

  /// The client certificate to use.
  /// This is used for client authentication / mutual TLS.
  final ClientCertificate? clientCertificate;

  /// The minimum TLS version to use.
  final rust_client.TlsVersion? minTlsVersion;

  /// The maximum TLS version to use.
  final rust_client.TlsVersion? maxTlsVersion;

  /// Enable TLS Server Name Indication (SNI).
  final bool sni;

  /// Creates TLS settings; by default the Mozilla roots are trusted.
  const TlsSettings({
    this.rootCertSource = RootCertSource.webpki,
    this.trustedRootCertificates = const [],
    this.verifyCertificates = true,
    this.certificatePins = const [],
    this.clientCertificate,
    this.minTlsVersion,
    this.maxTlsVersion,
    this.sni = true,
  });
}

/// Identifies an accepted server certificate by a SHA-256 hash.
///
/// The hash is either base64, optionally prefixed with `sha256/`, or hexadecimal,
/// optionally with colons between the bytes.
///
/// Only the certificate of the server itself is compared, not those of its
/// issuers. To pin a certificate authority, trust only its certificate with
/// [RootCertSource.none] and [TlsSettings.trustedRootCertificates].
class CertificatePin {
  /// The hash as given.
  final String sha256;

  /// Whether the public key is hashed instead of the whole certificate.
  final bool _isPublicKey;

  /// Pins the public key (`SubjectPublicKeyInfo`) of the certificate. The pin
  /// stays valid if the certificate is renewed with the same key.
  const CertificatePin.publicKey(this.sha256) : _isPublicKey = true;

  /// Pins the certificate by its fingerprint, which changes with every renewal.
  const CertificatePin.certificate(this.sha256) : _isPublicKey = false;

  @override
  String toString() =>
      'CertificatePin.${_isPublicKey ? 'publicKey' : 'certificate'}($sha256)';
}

/// The source of the trusted root certificates.
enum RootCertSource {
  /// Use the root certificates provided by the operating system.
  ///
  /// On Android, this requires the [`oxhttp_flutter`](https://pub.dev/packages/oxhttp_flutter)
  /// **Flutter** package, whose plugin provides access to the APIs of Android. Without it, creating
  /// the client fails. The network security config of the app applies. As in all other connections of
  /// the app, Android does not look up online whether a certificate was revoked. Since Android 16, it
  /// checks the revocation status that some servers send along (OCSP stapling).
  platform,

  /// Use the root certificates provided by Mozilla.
  webpki,

  /// Don't trust any root certificates.
  /// Should be used in combination with [TlsSettings.trustedRootCertificates]
  /// to specify custom root certificates, or with [TlsSettings.certificatePins]
  /// to trust only the pinned certificates. Otherwise, every server is rejected.
  none,
}

/// A client certificate for client authentication / mutual TLS.
class ClientCertificate {
  /// The certificate in PEM format.
  final String certificate;

  /// The private key in PEM format.
  final String privateKey;

  /// Creates a client certificate from PEM strings.
  const ClientCertificate({
    required this.certificate,
    required this.privateKey,
  });
}

/// General timeout settings for the client.
class TimeoutSettings {
  /// The timeout for the request including the time to establish a connection
  /// and to read the response body.
  final Duration? timeout;

  /// The timeout for establishing a connection. HTTP/3 ignores it.
  /// See [timeout] for the total timeout.
  final Duration? connectTimeout;

  /// The longest time without receiving anything from the server: until the response
  /// begins, and then for each part of its body.
  ///
  /// Unlike [timeout], it does not limit how long a download takes in total, and
  /// the time in which the subscription of a streamed response is paused does not
  /// count. Waiting for the response to begin includes connecting and following
  /// redirects. It is only limited by [timeout] if the request has a body that is
  /// streamed, multipart or larger than 64 KiB, as sending it can take long.
  ///
  /// Does not apply to WebSockets.
  final Duration? readTimeout;

  /// Detects idle connections that broke unnoticed: with HTTP/2, [keepAlivePing] is also
  /// sent while a connection is idle, and the connection is closed if a ping is not
  /// answered within this time. It also replaces the idle time, by default 15 seconds,
  /// after which the operating system sends TCP keep-alive probes.
  ///
  /// Connections are kept open and reused even if it is not set. HTTP/3 ignores it.
  final Duration? keepAliveTimeout;

  /// The interval of HTTP/2 pings. Without [keepAliveTimeout], they are only sent while a
  /// request is running.
  final Duration keepAlivePing;

  /// A duration that never ends in practice. As the timeout of a request, it lifts
  /// the one of the client.
  static const Duration noTimeout = Duration(days: 36500);

  /// Creates timeout settings; [timeout], [connectTimeout] and [readTimeout] are
  /// unlimited if omitted.
  const TimeoutSettings({
    this.timeout,
    this.connectTimeout,
    this.readTimeout,
    this.keepAliveTimeout,
    this.keepAlivePing = const Duration(seconds: 30),
  });

  /// Returns a copy with the given fields replaced.
  TimeoutSettings copyWith({
    Duration? timeout,
    Duration? connectTimeout,
    Duration? readTimeout,
    Duration? keepAliveTimeout,
    Duration? keepAlivePing,
  }) {
    return TimeoutSettings(
      timeout: timeout ?? this.timeout,
      connectTimeout: connectTimeout ?? this.connectTimeout,
      readTimeout: readTimeout ?? this.readTimeout,
      keepAliveTimeout: keepAliveTimeout ?? this.keepAliveTimeout,
      keepAlivePing: keepAlivePing ?? this.keepAlivePing,
    );
  }
}

/// Custom DNS resolution of a client.
sealed class DnsSettings {
  /// Base constructor for the DNS variants.
  const DnsSettings();

  /// Static DNS settings and resolver overrides
  /// for simple use cases.
  const factory DnsSettings.static({
    Map<String, List<String>> overrides,
    String? fallback,
  }) = StaticDnsSettings._;

  /// Dynamic DNS settings and resolver for more complex use cases.
  const factory DnsSettings.dynamic({
    required Future<List<String>> Function(String host) resolver,
  }) = DynamicDnsSettings._;
}

/// Static DNS settings and resolver overrides.
class StaticDnsSettings extends DnsSettings {
  /// Overrides the DNS resolver for specific hosts.
  /// The key is the host and the value is a list of IP addresses, optionally with a
  /// port, e.g. `127.0.0.1`, `127.0.0.1:8080`, `::1` or `[::1]:8080`.
  final Map<String, List<String>> overrides;

  /// If set, the client will use this IP address for
  /// all requests that don't match any override.
  final String? fallback;

  const StaticDnsSettings._({this.overrides = const {}, this.fallback});
}

/// Dynamic DNS settings and resolver.
class DynamicDnsSettings extends DnsSettings {
  /// The function to resolve the IP address for a host. If it throws, the
  /// request fails with an `OxHttpConnectionException` containing the error.
  final Future<List<String>> Function(String host) resolver;

  const DynamicDnsSettings._({required this.resolver});
}

/// Conversion to the Rust type.
@internal
extension ClientSettingsExt on ClientSettings {
  /// Returns the settings passed to Rust, registering [ClientSettings.logger]
  /// with Rust; [ClientSettings.baseUrl] stays in Dart.
  rust_client.ClientSettings toRustType() {
    return rust_client.ClientSettings(
      cookieSettings: cookieSettings?._toRustType(),
      httpVersionPref: httpVersionPref._toRustType(),
      timeoutSettings: timeoutSettings?._toRustType(),
      throwOnStatusCode: throwOnStatusCode,
      proxySettings: proxySettings?._toRustType(),
      redirectSettings: redirectSettings?.toRustType(),
      tlsSettings: tlsSettings?._toRustType(),
      dnsSettings: dnsSettings?._toRustType(),
      poolSettings: poolSettings?._toRustType(),
      defaultHeaders: defaultHeaders?.toRustType(),
      decompress: decompress,
      userAgent: userAgent,
      loggerId: switch (logger) {
        final logger? => loggerId(logger),
        null => null,
      },
    );
  }
}

/// Conversion to the Rust type.
extension on CookieSettings {
  /// Returns the Rust type; throws an [ArgumentError] for an invalid cookie.
  rust_client.CookieSettings _toRustType() {
    return rust_client.CookieSettings(
      storeCookies: storeCookies,
      cookies: storeCookies ? cookies.map(toStoredCookie).toList() : const [],
    );
  }
}

/// Conversion to the Rust type.
extension on ProxySettings {
  /// Returns the Rust type; a single proxy becomes a list of one.
  rust_client.ProxySettings _toRustType() {
    return switch (this) {
      NoProxy() => const rust_client.ProxySettings.noProxy(),
      SystemProxy() => const rust_client.ProxySettings.system(),
      CustomProxy proxy => rust_client.ProxySettings.customProxyList([
        proxy._toRustType(),
      ]),
      CustomProxyList list => rust_client.ProxySettings.customProxyList(
        list.proxies.map((e) => e._toRustType()).toList(),
      ),
    };
  }
}

/// Conversion to the Rust type.
extension on CustomProxy {
  /// Returns the Rust type.
  rust_client.CustomProxy _toRustType() {
    return switch (this) {
      StaticProxy s => rust_client.CustomProxy(
        url: s.url,
        condition: switch (s.condition) {
          ProxyCondition.onlyHttp => rust_client.ProxyCondition.http,
          ProxyCondition.onlyHttps => rust_client.ProxyCondition.https,
          ProxyCondition.all => rust_client.ProxyCondition.all,
        },
        noProxy: s.noProxy,
      ),
    };
  }
}

/// Conversion to the Rust type.
@internal
extension RedirectSettingsExt on RedirectSettings {
  /// Returns the Rust type.
  rust_client.RedirectSettings toRustType() {
    return switch (this) {
      NoRedirectSetting() => const rust_client.RedirectSettings.noRedirect(),
      UnlimitedRedirects() =>
        const rust_client.RedirectSettings.unlimitedRedirects(),
      LimitedRedirects r => rust_client.RedirectSettings.limitedRedirects(
        r.maxRedirects,
      ),
    };
  }
}

/// Conversion to the Rust type.
extension on TimeoutSettings {
  /// Returns the Rust type.
  rust_client.TimeoutSettings _toRustType() {
    return rust_client.TimeoutSettings(
      timeout: timeout,
      connectTimeout: connectTimeout,
      readTimeout: readTimeout,
      keepAliveTimeout: keepAliveTimeout,
      keepAlivePing: keepAlivePing,
    );
  }
}

/// Conversion to the Rust type.
extension on PoolSettings {
  /// Returns the Rust type.
  rust_client.PoolSettings _toRustType() {
    return rust_client.PoolSettings(
      idleTimeout: idleTimeout,
      maxIdlePerHost: maxIdlePerHost,
    );
  }
}

/// Conversion to the Rust type.
extension on TlsSettings {
  /// Returns the Rust type with the PEM certificates as bytes.
  rust_client.TlsSettings _toRustType() {
    return rust_client.TlsSettings(
      rootCertSource: rootCertSource._toRustType(),
      trustedRootCertificates: trustedRootCertificates
          .map((e) => Uint8List.fromList(e.codeUnits))
          .toList(),
      verifyCertificates: verifyCertificates,
      certificatePins: certificatePins.map((e) => e._toRustType()).toList(),
      clientCertificate: clientCertificate?._toRustType(),
      minTlsVersion: minTlsVersion,
      maxTlsVersion: maxTlsVersion,
      sni: sni,
    );
  }
}

/// A SHA-256 hash in hexadecimal, optionally with colons between the bytes.
final _hexHash = RegExp(r'^[0-9a-fA-F]{2}(:?[0-9a-fA-F]{2}){31}$');

/// Conversion to the Rust type.
extension on CertificatePin {
  /// Returns the Rust type; throws an [ArgumentError] for a malformed hash.
  rust_client.CertificatePin _toRustType() {
    return rust_client.CertificatePin(
      kind: _isPublicKey
          ? rust_client.CertificatePinKind.publicKey
          : rust_client.CertificatePinKind.certificate,
      sha256: _decodeHash(),
    );
  }

  /// Decodes [sha256]; throws an [ArgumentError] unless it is a SHA-256 hash.
  Uint8List _decodeHash() {
    if (_hexHash.hasMatch(sha256)) {
      final digits = sha256.replaceAll(':', '');
      return Uint8List.fromList([
        for (var i = 0; i < digits.length; i += 2)
          int.parse(digits.substring(i, i + 2), radix: 16),
      ]);
    }
    try {
      final bytes = base64.decode(
        sha256.startsWith('sha256/') ? sha256.substring(7) : sha256,
      );
      if (bytes.length == 32) return bytes;
    } on FormatException {
      // Reported below.
    }
    throw ArgumentError.value(
      sha256,
      'sha256',
      'Must be a SHA-256 hash in base64 or hexadecimal',
    );
  }
}

/// Conversion to the Rust type.
extension on RootCertSource {
  /// Returns the Rust type.
  rust_client.RootCertSource _toRustType() {
    return switch (this) {
      RootCertSource.platform => rust_client.RootCertSource.platform,
      RootCertSource.webpki => rust_client.RootCertSource.webpki,
      RootCertSource.none => rust_client.RootCertSource.none,
    };
  }
}

/// Conversion to the Rust type.
extension on HttpVersionPref {
  /// Returns the Rust type.
  rust.HttpVersionPref _toRustType() {
    return switch (this) {
      HttpVersionPref.http1_0 => rust.HttpVersionPref.http10,
      HttpVersionPref.http1_1 => rust.HttpVersionPref.http11,
      HttpVersionPref.http2 => rust.HttpVersionPref.http2,
      HttpVersionPref.http3 => rust.HttpVersionPref.http3,
      HttpVersionPref.all => rust.HttpVersionPref.all,
    };
  }
}

/// Conversion to the Rust type.
extension on ClientCertificate {
  /// Returns the Rust type with the PEM strings as bytes.
  rust_client.ClientCertificate _toRustType() {
    return rust_client.ClientCertificate(
      certificate: Uint8List.fromList(certificate.codeUnits),
      privateKey: Uint8List.fromList(privateKey.codeUnits),
    );
  }
}

/// Conversion to the Rust type.
extension on DnsSettings {
  /// Returns the Rust type, created synchronously on the Rust side.
  rust_client.DnsSettings _toRustType() {
    return switch (this) {
      StaticDnsSettings s => rust_client.createStaticResolverSync(
        settings: rust_client.StaticDnsSettings(
          overrides: s.overrides,
          fallback: s.fallback,
        ),
      ),
      DynamicDnsSettings d => rust_client.createDynamicResolverSync(
        resolver: d.resolver,
      ),
    };
  }
}
