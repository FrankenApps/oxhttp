## Unreleased

- **BREAKING**: Renamed the package from `rhttp_dart` to `oxhttp` (this project is now a fork of `rhttp`). Import `package:oxhttp/oxhttp.dart`.
- **BREAKING**: Renamed all `Rhttp*` classes to `OxHttp*` (e.g. `Rhttp` to `OxHttp`, `RhttpClient` to `OxHttpClient`, `RhttpException` to `OxHttpException`).
- **BREAKING**: Require Dart 3.13.
- Add `hooks.user_defines.oxhttp.debug` to build the native library in debug mode (see "Build Environment" in the README).
- Add `OxWebSocketConnection` with typed text/binary messages, subprotocols, graceful close, and structured errors.
- Support platform and Mozilla CA roots, custom roots, and existing TLS/proxy/DNS settings for secure WebSockets.
- Add `OxCompatibleWebSocketChannel` and `OxCompatibleWebSocket`, which implement the `WebSocketChannel` of `web_socket_channel` and the `WebSocket` of `web_socket` (see "Compatibility Layer" in the README).
- `IoCompatibleClient`: end the request body on `close()`.
- `createSync` of `OxHttpClient`, `OxHttpCompatibleClient` and `IoCompatibleClient` now works with HTTP/3 ([rhttp#10](https://codeberg.org/Tienisto/rhttp/issues/10)).
- `IoCompatibleClient`: treat header names case-insensitively and send them in lowercase unless added with `preserveHeaderCase`, which previously did the opposite.
- `IoCompatibleClient`: return the response headers from `HttpClientResponse.headers` instead of the request headers.
- Add `OxHttpClient.getCookies` to read the stored cookies as `OxHttpCookie`s, and `CookieSettings.cookies` to supply cookies to a new client, e.g. to persist them as JSON ([rhttp#93](https://codeberg.org/Tienisto/rhttp/issues/93)).
- Add `ClientSettings.logger` to log the records of a client, from Dart and from Rust (reqwest, hyper, rustls, ...), to a `Logger` of the `logging` package (see "Logging" in the README).
- **BREAKING**: Rust no longer logs to the console; pass `ClientSettings.logger` instead. Progress callback warnings are logged to it instead of printed.
- **BREAKING**: Replaced `CancelToken` with `abortTrigger` (a `Future<void>`), matching `Abortable` of the `http` package. Complete the future, e.g. of a `Completer<void>`, to cancel; one trigger still cancels every request it is passed to.
- `RetryInterceptor`: completing the `abortTrigger` during the retry delay now cancels at once instead of after the delay.
- Requests with an `abortTrigger` no longer wait for a round trip to Dart before they are sent.
- HTTP/3: certificate errors now throw `OxHttpInvalidCertificateException` instead of `OxHttpUnknownException`.
- `ClientSettings.copyWith` no longer ignores explicit default constants such as `const TlsSettings()`, `const CookieSettings.none()` or `const ProxySettings.noProxy()`.
- `OxHttpClient.create` and `createSync` throw an `OxHttpClientCreationException` with the cause for settings that cannot be applied (e.g. an invalid proxy URL, certificate or DNS override) instead of the internal Rust error type.
- Add `OxException`, the common base class of `OxHttpException`, `OxHttpClientCreationException` and `OxWebSocketException`. `OxHttpException` now implements `Exception`.
- Fix `OxHttp.init()` never completing if the last other isolate using the library exits at the same time.
- Fix a deadlock in Rust, which could block every later call, after an isolate that used `ClientSettings.logger` exits.
- Rebuild the native library after changes to its `Cargo.toml`, `Cargo.lock` or `rust-toolchain.toml`, e.g. when a new version only updates Rust dependencies.
- Fix a crash of the whole app on a request with an invalid `HttpMethod`, e.g. one containing a space. It now throws an `OxHttpUnknownException`.
- Fix a truncated upload if the stream of `HttpBody.stream` emits an error: the server received the bytes so far as a complete body, or the request never completed. The request is now aborted and throws an `OxHttpUnknownException` with the error.
- Fix `RetryInterceptor` never completing the retry of a request with a bytes body and `onSendProgress`.
- Fix requests for bytes with `onReceiveProgress`: a retry by `RetryInterceptor` threw a `TypeError`, `OxHttpStatusCodeException.body` was null, and interceptors did not see failures while reading the body in `onError`.
- `IoCompatibleClient`: fix `flush()` of a request never completing before `close()`.
- `IoCompatibleClient`: fix requests that fail or are answered before the body is complete. `close()` never completed after `addStream`, writing threw a `StateError`, and the failure was also reported as an unhandled error.
- `IoCompatibleClient`: send the request headers set through typed properties such as `headers.contentType`, which were ignored. Send each element of a list value as its own header and format dates as HTTP dates.
- **BREAKING**: `IoCompatibleClient` returns 4xx and 5xx responses like the `HttpClient` of `dart:io` instead of throwing an `OxHttpStatusCodeException`. Check `response.statusCode` instead.
- Fix a timeout while reading the response body throwing an `OxHttpUnknownException` instead of an `OxHttpTimeoutException`.
- **BREAKING**: `RedirectSettings.limited` throws an `ArgumentError` for a negative number, which previously followed redirects without a limit, and is no longer `const`. Remove `const` from settings that contain it.
- Add `RedirectSettings.unlimited()` to follow every redirect.
- Fix a malformed URL throwing a `FormatException` instead of an `OxHttpUnknownException` if the request has a `query`.
- Android: reduce the size of the native library by packing its relocations.
- Remove unused dependencies from the native library, which reduces its size and build time.
- Send requests of an `OxHttpClient` faster: its settings are no longer passed to Rust again with every request.
- Receive streamed response bodies, and bytes with `onReceiveProgress`, faster: the chunks are no longer copied byte by byte.
- Receive large response bodies faster, e.g. with `getBytes` or `getText`: bodies above 64 KiB are no longer copied byte by byte.
- Reduce the size of the native library: Rust `trace` records (`Level.FINEST`) are only logged if it is built in debug mode (`hooks.user_defines.oxhttp.debug`).
- Add `hooks.user_defines.oxhttp.http3`: set it to `false` to build the native library without HTTP/3, which makes it about 0.7 MB smaller on Android arm64 (see "Build Environment" in the README).

## 0.1.0

- Initial version.
