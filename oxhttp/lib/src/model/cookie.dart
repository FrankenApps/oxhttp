import 'package:meta/meta.dart';

/// The `SameSite` attribute of a cookie, which controls whether it is sent
/// with cross-site requests.
enum CookieSameSite {
  /// Only sent with same-site requests.
  strict,

  /// Also sent with top-level cross-site navigations.
  lax,

  /// Sent with all requests; requires [OxHttpCookie.secure].
  none,
}

/// A cookie, as stored by an `OxHttpClient`.
///
/// Read the cookies of a client with `OxHttpClient.getCookies` and supply them
/// to a new client with `CookieSettings.cookies`.
/// Use [toJson] and [OxHttpCookie.fromJson] to persist them.
@immutable
class OxHttpCookie {
  /// The name of the cookie.
  final String name;

  /// The value of the cookie.
  final String value;

  /// The host (if [hostOnly]) or the domain the cookie belongs to, without a
  /// leading dot, e.g. `example.com`.
  final String domain;

  /// Whether the cookie is only sent to [domain] itself.
  ///
  /// If false, it is also sent to subdomains of [domain], like a cookie set
  /// with a `Domain` attribute. A client treats it as true if [domain] is a
  /// public suffix, e.g. `co.uk`.
  final bool hostOnly;

  /// The path the cookie is sent to, including its subpaths.
  /// Must start with `/`.
  final String path;

  /// Whether the cookie is only sent over secure connections (HTTPS).
  final bool secure;

  /// Whether the cookie is hidden from scripts. The HTTP client always sends it.
  final bool httpOnly;

  /// The `SameSite` attribute, or null if not set.
  final CookieSameSite? sameSite;

  /// When the cookie expires, or null for a session cookie.
  ///
  /// The client keeps it to the millisecond, which is also the precision
  /// of [==].
  final DateTime? expires;

  /// Creates a host-only session cookie for the path `/` unless specified otherwise.
  const OxHttpCookie({
    required this.name,
    required this.value,
    required this.domain,
    this.hostOnly = true,
    this.path = '/',
    this.secure = false,
    this.httpOnly = false,
    this.sameSite,
    this.expires,
  });

  /// Creates a cookie from the result of [toJson].
  factory OxHttpCookie.fromJson(Map<String, Object?> json) {
    final expires = json['expires'] as String?;
    final sameSite = json['sameSite'] as String?;
    return OxHttpCookie(
      name: json['name'] as String,
      value: json['value'] as String,
      domain: json['domain'] as String,
      hostOnly: json['hostOnly'] as bool? ?? true,
      path: json['path'] as String? ?? '/',
      secure: json['secure'] as bool? ?? false,
      httpOnly: json['httpOnly'] as bool? ?? false,
      sameSite: sameSite == null
          ? null
          : CookieSameSite.values.byName(sameSite),
      expires: expires == null ? null : DateTime.parse(expires),
    );
  }

  /// Whether the cookie expires at the end of the session.
  bool get isSessionCookie => expires == null;

  /// Converts the cookie to JSON, e.g. to persist it.
  /// [OxHttpCookie.fromJson] restores it.
  Map<String, Object?> toJson() => {
    'name': name,
    'value': value,
    'domain': domain,
    'hostOnly': hostOnly,
    'path': path,
    'secure': secure,
    'httpOnly': httpOnly,
    'sameSite': sameSite?.name,
    'expires': expires?.toUtc().toIso8601String(),
  };

  /// Compares all attributes, [expires] to the millisecond.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OxHttpCookie &&
          name == other.name &&
          value == other.value &&
          domain == other.domain &&
          hostOnly == other.hostOnly &&
          path == other.path &&
          secure == other.secure &&
          httpOnly == other.httpOnly &&
          sameSite == other.sameSite &&
          expires?.millisecondsSinceEpoch ==
              other.expires?.millisecondsSinceEpoch;

  @override
  int get hashCode => Object.hash(
    name,
    value,
    domain,
    hostOnly,
    path,
    secure,
    httpOnly,
    sameSite,
    expires?.millisecondsSinceEpoch,
  );

  /// Omits the [value], which often is a credential, to keep it out of logs.
  @override
  String toString() =>
      'OxHttpCookie($name, domain: $domain, hostOnly: $hostOnly, path: $path'
      '${expires == null ? '' : ', expires: ${expires!.toIso8601String()}'})';
}
