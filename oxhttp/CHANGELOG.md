## Unreleased

- **BREAKING**: Renamed the package from `rhttp_dart` to `oxhttp` (this project is now a fork of `rhttp`). Import `package:oxhttp/oxhttp.dart`.
- **BREAKING**: Renamed all `Rhttp*` classes to `Oxhttp*` (e.g. `Rhttp` to `Oxhttp`, `RhttpClient` to `OxhttpClient`, `RhttpException` to `OxhttpException`).
- **BREAKING**: Require Dart 3.13.
- Add `hooks.user_defines.oxhttp.debug` to build the native library in debug mode (see "Build Environment" in the README).
- Add `OxhttpWebsocketConnection` with typed text/binary messages, subprotocols, graceful close, and structured errors.
- Support platform and Mozilla CA roots, custom roots, and existing TLS/proxy/DNS settings for secure WebSockets.
- `IoCompatibleClient`: end the request body on `close()`.
- `createSync` of `OxhttpClient`, `OxhttpCompatibleClient` and `IoCompatibleClient` now works with HTTP/3 ([rhttp#10](https://codeberg.org/Tienisto/rhttp/issues/10)).
- `IoCompatibleClient`: treat header names case-insensitively and send them in lowercase unless added with `preserveHeaderCase`, which previously did the opposite.
- `IoCompatibleClient`: return the response headers from `HttpClientResponse.headers` instead of the request headers.
- Add `OxhttpClient.getCookies` to read the stored cookies as `OxhttpCookie`s, and `CookieSettings.cookies` to supply cookies to a new client, e.g. to persist them as JSON ([rhttp#93](https://codeberg.org/Tienisto/rhttp/issues/93)).
- Add `ClientSettings.logger` to log the records of a client, from Dart and from Rust (reqwest, hyper, rustls, ...), to a `Logger` of the `logging` package (see "Logging" in the README).
- **BREAKING**: Rust no longer logs to the console; pass `ClientSettings.logger` instead. Progress callback warnings are logged to it instead of printed.
- **BREAKING**: Replaced `CancelToken` with `abortTrigger` (a `Future<void>`), matching `Abortable` of the `http` package. Complete the future, e.g. of a `Completer<void>`, to cancel; one trigger still cancels every request it is passed to.
- `RetryInterceptor`: completing the `abortTrigger` during the retry delay now cancels at once instead of after the delay.
- Requests with an `abortTrigger` no longer wait for a round trip to Dart before they are sent.

## 0.1.0

- Initial version.
