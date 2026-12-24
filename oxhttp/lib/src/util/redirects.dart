import 'dart:io';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/model/settings.dart';
import 'package:oxhttp/src/rust/api/client.dart' as rust;

/// The default of `maxRedirects` in `dart:io` and `package:http`.
@internal
const defaultMaxRedirects = 5;

/// Returns the redirect settings of a request made through a `dart:io` or
/// `package:http` adapter, or null if those of the client apply.
///
/// [clientSettings] are only overridden by explicit choices of the request: a
/// [maxRedirects] of [defaultMaxRedirects] cannot be told apart from an unset one.
/// If redirects are disabled for the client, a request cannot enable them.
@internal
RedirectSettings? adapterRedirectSettings({
  required bool followRedirects,
  required int maxRedirects,
  required RedirectSettings? clientSettings,
}) {
  if (!followRedirects) {
    return const RedirectSettings.none();
  }
  if (clientSettings is NoRedirectSetting ||
      clientSettings != null && maxRedirects == defaultMaxRedirects) {
    return null;
  }
  // `dart:io` accepts every value and treats a negative one like 0.
  return RedirectSettings.limited(maxRedirects.clamp(0, 0xffffffff));
}

/// Converts the [redirects] that Rust followed.
@internal
List<RedirectInfo> parseRedirects(List<rust.Redirect> redirects) => [
  for (final redirect in redirects) _FollowedRedirect(redirect),
];

/// A redirect that was followed.
class _FollowedRedirect implements RedirectInfo {
  @override
  final int statusCode;

  @override
  final String method;

  @override
  final Uri location;

  /// Converts [redirect].
  _FollowedRedirect(rust.Redirect redirect)
    : statusCode = redirect.statusCode,
      method = redirect.method,
      location = Uri.parse(redirect.location);
}

/// Whether [statusCode] is a redirect for a request with [method], by the rules of
/// `HttpClientResponse.isRedirect`.
@internal
bool isRedirectResponse(String method, int statusCode) =>
    switch (method.toUpperCase()) {
      'GET' || 'HEAD' => const {
        HttpStatus.movedPermanently,
        HttpStatus.found,
        HttpStatus.seeOther,
        HttpStatus.temporaryRedirect,
        HttpStatus.permanentRedirect,
      }.contains(statusCode),
      'POST' => statusCode == HttpStatus.seeOther,
      _ => false,
    };
