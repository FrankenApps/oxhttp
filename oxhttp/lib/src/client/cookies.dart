import 'package:meta/meta.dart';
import 'package:oxhttp/src/model/cookie.dart';
import 'package:oxhttp/src/rust/api/cookie.dart' as rust;

/// Converts a cookie of the Rust cookie jar.
@internal
OxHttpCookie toOxHttpCookie(rust.StoredCookie stored) {
  final expires = stored.expires;
  return OxHttpCookie(
    name: stored.name,
    value: stored.value,
    domain: stored.domain,
    hostOnly: stored.hostOnly,
    path: stored.path,
    secure: stored.secure,
    httpOnly: stored.httpOnly,
    sameSite: switch (stored.sameSite) {
      rust.CookieSameSite.strict => CookieSameSite.strict,
      rust.CookieSameSite.lax => CookieSameSite.lax,
      rust.CookieSameSite.none => CookieSameSite.none,
      null => null,
    },
    expires: expires == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(expires, isUtc: true),
  );
}

/// Semicolons and control characters cannot be sent in a `Cookie` header.
final _invalidChars = RegExp(r'[;\x00-\x1f\x7f]');

/// Converts [cookie] for the Rust cookie jar; throws an [ArgumentError] for
/// cookies that a server could not have set. The Rust side checks the same.
@internal
rust.StoredCookie toStoredCookie(OxHttpCookie cookie) {
  /// Throws an [ArgumentError] with [message] unless [valid].
  void check(bool valid, String message) {
    if (!valid) {
      throw ArgumentError.value(cookie, 'cookie', message);
    }
  }

  final name = cookie.name;
  check(
    name.isNotEmpty &&
        name.trim() == name &&
        !name.contains('=') &&
        !name.contains(_invalidChars),
    'Invalid name',
  );
  check(!cookie.value.contains(_invalidChars), 'Invalid value');
  final domain = cookie.domain;
  check(
    domain.isNotEmpty &&
        !domain.startsWith('.') &&
        Uri.tryParse('http://$domain/')?.host == domain.toLowerCase(),
    'The domain must be a host or domain without a leading dot, '
    'e.g. "example.com". Set hostOnly to false to include subdomains.',
  );
  check(
    cookie.path.startsWith('/') && !cookie.path.contains(_invalidChars),
    'The path must start with "/"',
  );
  return rust.StoredCookie(
    name: cookie.name,
    value: cookie.value,
    domain: cookie.domain,
    hostOnly: cookie.hostOnly,
    path: cookie.path,
    secure: cookie.secure,
    httpOnly: cookie.httpOnly,
    sameSite: switch (cookie.sameSite) {
      CookieSameSite.strict => rust.CookieSameSite.strict,
      CookieSameSite.lax => rust.CookieSameSite.lax,
      CookieSameSite.none => rust.CookieSameSite.none,
      null => null,
    },
    expires: cookie.expires?.millisecondsSinceEpoch,
  );
}
