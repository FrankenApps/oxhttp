## Unreleased

- **BREAKING**: Renamed the package from `rhttp` to `oxhttp_flutter` (this project is now a fork of `rhttp`). Import `package:oxhttp_flutter/oxhttp_flutter.dart`.
- **BREAKING**: Renamed all `Rhttp*` classes to `OxHttp*` (e.g. `Rhttp` to `OxHttp`, `RhttpClient` to `OxHttpClient`, `RhttpException` to `OxHttpException`).
- **BREAKING**: Changed the Android namespace from `com.flutter_rust_bridge.rhttp` to `de.frankenapps.oxhttp_flutter`.
- **BREAKING**: Require Flutter 3.47.
- **BREAKING**: iOS, macOS: removed CocoaPods support. Apps must use Swift Package Manager, which Flutter enables by default.
- Add `hooks.user_defines.oxhttp.debug` to build the native library in debug mode (see "Build Environment" in the README).
- Add `hooks.user_defines.oxhttp.prebuilt_binaries` to download a prebuilt native library instead of building it from source, which requires no Rust (see "Prebuilt binaries" in the README).
- Android: apply the Kotlin Android plugin only if AGP's built-in Kotlin is off, which fixes builds with AGP 9.
- `OxHttpCompatibleClient` streams the bodies of `StreamedRequest`s and `MultipartRequest`s instead of buffering them.
- `IoCompatibleClient`: implement `compressionState` and `persistentConnection` on responses.
- `IoCompatibleClient`: pass the query string unchanged.
- `IoCompatibleClient`: send no body if nothing was written.
- `createSync` of `OxHttpClient`, `OxHttpCompatibleClient` and `IoCompatibleClient` now works with HTTP/3 ([rhttp#10](https://codeberg.org/Tienisto/rhttp/issues/10)).
- `IoCompatibleClient`: treat header names case-insensitively and send them in lowercase unless added with `preserveHeaderCase`, which previously did the opposite.
- `IoCompatibleClient`: return the response headers from `HttpClientResponse.headers` instead of the request headers.
- Add `noProxy` to `ProxySettings.proxy` and `StaticProxy` to bypass a custom proxy for some hosts.
- Add `OxWebSocketConnection` with typed text/binary messages, subprotocols, graceful close, and structured errors.
- Support platform and Mozilla CA roots, custom roots, and existing TLS/proxy/DNS settings for secure WebSockets.
- Add `OxCompatibleWebSocketChannel` and `OxCompatibleWebSocket`, which implement the `WebSocketChannel` of `web_socket_channel` and the `WebSocket` of `web_socket` (see "Compatibility Layer" in the README).
- `IoCompatibleClient`: end the request body on `close()`.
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
- Android: fix `RootCertSource.platform` rejecting valid certificates as revoked, e.g. those of Let's Encrypt and Google. Android no longer looks up online whether a certificate was revoked, as in all other connections of your app. Since Android 16, the revocation status that some servers send along (OCSP stapling) is checked instead.
- **BREAKING**: Android: `RootCertSource.platform` applies the network security config of your app, which it ignored before. Certificates that the user installed are therefore only trusted if this config allows it.
- Android: fix `RootCertSource.platform` never completing a connection if the user disabled a system certificate.
- Android: the Gradle build no longer calls `cargo`.
- Android: apps that use `RootCertSource.platform` no longer need a Proguard rule.
- Android: `RootCertSource.platform` with `trustedRootCertificates` now trusts the platform roots plus the custom roots instead of failing to create the client.
- Fix `OxHttp.init()` never completing if the last other isolate using the library exits at the same time, e.g. a background isolate.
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
- Fix requests that kept running after a Flutter hot restart or the exit of their isolate, which left more connections open with every restart. They are now cancelled.
- Fix a truncated upload on a hot restart or isolate exit while a `HttpBody.stream` is sent: the server received the bytes so far as a complete body. The request is now aborted.
- `OxHttp.init()` can be called repeatedly, e.g. from a `build` method on a hot reload, instead of throwing a `StateError`.
- Fix a crash of the whole app if the `resolver` of `DnsSettings.dynamic` throws. The request now throws an `OxHttpConnectionException` with the error.
- Fix connections that stayed open after cancelling the subscription of a streamed response body until the server sent more data, e.g. with server-sent events or long polling. The connection is also closed once a streamed response is garbage collected without being read.
- Fix streamed response bodies filling the memory if they are read slowly or the subscription is paused: the download now waits once about 4 MiB are unread. `TimeoutSettings.timeout` includes this waiting time, so a slow listener can now run into it.
- Add certificate pinning with `TlsSettings.certificatePins`: `CertificatePin.publicKey` pins the public key (SPKI) and `CertificatePin.certificate` the fingerprint. With `RootCertSource.none`, the pins alone are trusted, e.g. for self-signed certificates (see "Certificate Pinning" in the README).
- Fix the documentation of certificate pinning, whose example did not pin anything: `trustedRootCertificates` only adds to the certificates of the `rootCertSource`. If you followed it, use `certificatePins`, or add `rootCertSource: RootCertSource.none`.
- Fix WebSocket messages filling the memory while the stream is paused or not listened to: reading now stops once 64 MiB of messages are unread (see "WebSockets" in the README).
- Fix `RetryInterceptor` reporting the failure of the first attempt if the retries fail as well: the request now ends with the exception or response of the last retry. Cancelled requests are no longer retried. By default, every other failure is still retried, including a `POST` or a 4xx status (see "RetryInterceptor" in the README).
- **BREAKING**: `IoCompatibleClient` throws an `UnimplementedError` when setting `badCertificateCallback`, `findProxy` or `connectionFactory`, which were silently ignored. Use `ClientSettings.tlsSettings` and `ClientSettings.proxySettings` instead.
- Fix `OxHttpCompatibleClient` and `IoCompatibleClient` ignoring `followRedirects` and `maxRedirects` of a request, and `isRedirect` of their responses always being false.
- **BREAKING**: `OxHttpCompatibleClient` and `IoCompatibleClient` follow at most 5 redirects by default, like the clients they replace, instead of 10. Set `ClientSettings.redirectSettings` or `maxRedirects` to change it.
- Add `redirectSettings` to `BaseHttpRequest` and to `request`, `requestText`, `requestBytes` and `requestStream` of `OxHttpClient` to replace the redirect settings of the client for one request.
- HTTP/3: exceeding the maximum number of redirects now throws an `OxHttpRedirectException` instead of an `OxHttpUnknownException`.
- Fix multipart bodies with a `MultipartItem.file` being sent without a `Content-Length` header, which some servers reject.
- Send files with `MultipartItem.file` faster: they are read in chunks of 128 KiB instead of 4 KiB.
- The exception for a `MultipartItem.file` that cannot be opened now contains the path and the cause.
- Fix multipart requests being sent with two `Content-Type` or `Content-Length` headers if the request sets its own. As documented, the generated `Content-Type` replaces it.
- Add `TimeoutSettings.readTimeout`, which limits the time without receiving anything from the server, e.g. to detect stalled downloads (see "Timeout" in the README).
- Add `timeout` and `readTimeout` to `BaseHttpRequest` and to the request methods of `OxHttpClient` to replace the timeouts of the client for one request. `TimeoutSettings.noTimeout` lifts them.
- Add `HttpResponse.url`, the URL that sent the response after following redirects. The responses of `OxHttpCompatibleClient.send` provide it as well by implementing `BaseResponseWithUrl`.
- Fix response headers with non-ASCII values being dropped, e.g. a `content-disposition` with `filename="ü.txt"`. Values are decoded as UTF-8, or as Latin-1 if they are not valid UTF-8.
- Fix the fields of `HttpBody.form` being sent in random order. They are now sent in the order of the map.
- Fix lost connections being reported without their cause while the response body is read: they now throw an `OxHttpConnectionException` with the cause instead of an `OxHttpUnknownException`, as do connections lost before the response begins.
- `OxHttpUnknownException` contains the cause if a response body cannot be read, e.g. because its compressed data is invalid, and no longer a native backtrace if the body is streamed.
- HTTP/3: a failure to connect, e.g. a failed DNS lookup or a server that does not answer, now throws an `OxHttpConnectionException` instead of an `OxHttpUnknownException`.
- Add `pingInterval` to `connect` of `OxWebSocketConnection`, `OxCompatibleWebSocket` and `OxCompatibleWebSocketChannel`: it keeps idle connections open and detects broken ones, which end with an `OxWebSocketException` of the kind `timeout` (see "WebSockets" in the README).
- Add `uploadFile` and `downloadFile` to `OxHttpClient` and `OxHttp`: files are read and written by Rust without passing through Dart. A downloaded file only appears once it is complete and replaces an existing one unless `overwrite` is false (see "Upload and Download Files" in the README).
- Add `HttpBody.file`, `HttpExpectBody.file` with `BaseHttpRequest.downloadTarget`, and `HttpFileResponse`, on which they are based. Exhaustive `switch`es over `HttpBody`, `HttpExpectBody` or `HttpResponse` need another case.
- Add `OxHttpFileException` and its subclass `OxHttpFileExistsException`. A `MultipartItem.file` that cannot be opened throws the former instead of an `OxHttpUnknownException`.
- HTTP/3: fix response bodies that end before their announced `Content-Length` being accepted as complete. They now throw an `OxHttpConnectionException`, as with the other HTTP versions.
- Fix the final call of `onSendProgress` and `onReceiveProgress` if the length of the body is unknown: sending ended with `-1` bytes, and receiving could miss the last bytes. It now has the transferred bytes as `count` and `total`.
- Fix `onReceiveProgress` reporting a streamed response as complete if the connection is lost.
- Fix `DnsSettings` rejecting IPv6 addresses in brackets without a port, e.g. `[::1]`, and IPv6 addresses that end with an IPv4 address, e.g. `::ffff:127.0.0.1`. Invalid addresses are reported with the original text.
- Correct the documentation of `TimeoutSettings.keepAliveTimeout` and `keepAlivePing`: connections are kept open and reused by default, and these settings only detect broken ones (see "Keep-Alive" in the README).
- DevTools: fix streamed responses never finishing in the Network tab if the subscription is cancelled, and show the error of those that fail. Their status, headers and received bytes are now shown while they are still running, e.g. for server-sent events.
- Requests of `OxHttp` without `settings` (e.g. `OxHttp.get(url)`) now share one client, which makes them faster and reuses connections, instead of creating a new client each time. Pass `settings`, e.g. `const ClientSettings()`, for a separate client.
- Sending large request bodies, multipart items, streams and WebSocket messages is faster and no longer blocks the UI thread for long, e.g. for about 1 ms instead of 27 ms with 10 MB of bytes.
- HTTP/3: streamed responses and downloads with `onReceiveProgress` arrive in larger chunks, which needs less CPU time.
- Fix a site being able to set cookies for unrelated sites, e.g. with `Domain=co.uk` or `Domain=github.io`: cookies for a public suffix, including every top-level domain, are now ignored. If the server itself is at such a domain, e.g. `localhost`, they are host-only, as in browsers.
- Fix timeouts and cancellation being delayed with `RootCertSource.platform` while the operating system checks a certificate, which can take seconds if it looks up revoked certificates online. Such checks could also hold up unrelated requests.
- HTTP/3: download faster from servers that are far away. The server can now send 8 MB instead of 1.25 MB ahead, which limited a download to about 100 Mbit/s with a round trip of 100 ms.
- Add `addCookie`, `removeCookie` and `removeAllCookies` to `OxHttpClient` to change its stored cookies, e.g. on a logout (see "Cookies" in the README).
- Add `HttpResponse.reasonPhrase` and `HttpResponse.certificate`, the certificate of the server (not available over HTTP/3). `IoCompatibleClient` returns both as well, `OxHttpCompatibleClient` the reason phrase.
- `IoCompatibleClient`: support `cookies` of requests and responses, and `done` of requests, which threw an `UnimplementedError`.
- Add `HttpResponse.remotePort` and `HttpResponse.localPort`, and support `connectionInfo` in `IoCompatibleClient`, which threw an `UnimplementedError` (not available over HTTP/3).
- Add `OxHttpClient.connectWebSocket`, which opens a WebSocket with the settings, cookies and interceptors of the client; `skipInterceptors` turns the latter off. Cancelling the running requests of the client also ends its WebSockets (see "WebSockets of a Client" in the README).
- `OxCompatibleWebSocketChannel.of` also accepts a connection that is still being established, e.g. by `OxHttpClient.connectWebSocket`.
- Add `HttpExpectBody.webSocket` with `BaseHttpRequest.webSocketOptions`, and `HttpWebSocketResponse`, on which `connectWebSocket` is based. Exhaustive `switch`es over `HttpExpectBody` or `HttpResponse` need another case.
- WebSockets: accept an `http://` or `https://` URL as `ClientSettings.baseUrl`, apply `TimeoutSettings.readTimeout` to the handshake, and show the handshake in DevTools.
- Fix the `Host` header of a request being sent to another host after a redirect if the request sets it explicitly to the host of its URL.
- Accept response headers that are folded over several lines, which failed the request.
- `OxHttpCompatibleClient`: the `ClientException` for too many redirects has the message "Redirect limit exceeded", like that of other clients of the `http` package.
- `IoCompatibleClient`: fix redirects not being followed if an empty stream is added to a request with a `contentLength` of 0, as `IOClient` of the `http` package does.
- Add `RetryInterceptor.exponentialDelay`, a delay with a random part that doubles with every retry, and `RetryInterceptor.maxRetryAfter` to wait as long as the server asks for with a `Retry-After` header (see "RetryInterceptor" in the README).
- HTTP/3: fix a running download failing once another request is sent to the same server more than 90 seconds after the previous one started.
- Add `ClientSettings.defaultHeaders` to send headers with every request, `ClientSettings.poolSettings` to limit how long and how many idle connections are kept, and `ClientSettings.decompress` to receive compressed bodies as they are sent (see "Client Settings" in the README).
- `IoCompatibleClient`: `autoUncompress` and `idleTimeout` return the values of `ClientSettings.decompress` and `PoolSettings.idleTimeout`; `idleTimeout` was the keep-alive timeout before. `HttpClientResponse.compressionState` is `compressed` if the body was not decompressed.
- Add `ProxySettings.system()` to use the proxy configured in the settings of the operating system on Android, iOS and macOS (see "Proxy" in the README).
- **BREAKING**: `IoCompatibleClient` throws the exceptions of `dart:io`, so that existing error handling works: `SocketException`, `HandshakeException`, `RedirectException` and `HttpException`. Each is still the `OxHttpException` it was before, so only code that also catches the types of `dart:io` can behave differently. Opening a request after `close()` throws a `StateError`.
- `IoCompatibleClient`: `HttpClientResponse.redirects` contains the followed redirects instead of always being empty, and `HttpClientRequest.abort` respects its exception. With `IOClient` of the `http` package, `BaseResponseWithUrl.url` is therefore correct after a redirect.
- Add `HttpResponse.redirects` and `OxHttpRedirectException.redirects`, and `OxHttpConnectionException.wasConnected`, which tells whether an established connection was lost. The server may then already have processed the request.

## 0.18.0

- feat: restore previous behavior of trusting root certificates from webpki-roots broken by 0.17.0
- deps: bump Rust dependencies to latest versions
- **BREAKING**: `trustRootCertificates` changed to `rootCertSource`

## 0.17.0

- deps: bump `reqwest` to `0.13.3` (Might be breaking! See README for Android setup, no longer needed in 0.18.0) #105

## 0.16.0

- deps: bump `flutter_rust_bridge` to `2.12.0`
- deps: bump Rust dependencies to latest versions

## 0.15.1

- chore: migrate from GitHub to Codeberg: https://codeberg.org/Tienisto/rhttp

## 0.15.0

- fix: `RhttpCompatibleClient` should combine header values with the same key using comma as per `http` spec (#95)
- fix: crash on non-UTF8 headers (#92)
- deps: bump `freezed` to `^3.0.0`
- deps: bump Rust dependencies to latest versions

## 0.14.0

- feat: `RhttpCompatibleClient` supports `Abortable` added in `http` v1.5.0
- feat: support Android 16 KB memory page alignment requirement @sabin26 (#89)
- feat: add `queryRaw` parameter @nrbnlulu (#86)
- deps: bump Rust dependencies to latest versions

## 0.13.0

- feat: add `HttpResponse.remoteIp` to get the remote IP address of the server
- feat: set `forceSameCodegenVersion: false` to disable check by `flutter_rust_bridge`
- deps: bump `flutter_rust_bridge` to `2.11.1`
- deps: bump Rust dependencies to latest versions
- docs: update Android example @FrankenApps (#78)

## 0.12.0

- fix: Flutter 3.32 compatibility @MSOB7YY (#74)
- deps: bump `flutter_rust_bridge` to `2.10.0`

## 0.11.1

- feat: add basic Cookie handling @FrankenApps (#67)
- feat: automatically install the pinned Rust version @linsui (#68)
- deps: loosen `freezed_annotation` constraint to `>=2.4.4 <4.0.0`

## 0.11.0

- feat: `HttpMethod` accepts any string as method name @wgh136 (#57)
- feat: add `ClientSettings.userAgent` @FrankenApps (#63)
- fix: race condition leading to `ConcurrentModificationError` when using the same `CancelToken` for multiple requests
- docs: add internet permission to example app
- deps: bump `flutter_rust_bridge` to `2.9.0`

## 0.10.0

- feat: use `rustls-tls-webpki-roots` to avoid errors with corrupted system setting
- feat: simplify `BaseHttpRequest` and `HttpRequest` constructor @FrankenApps (#52)
- fix: `requestStream` never return if cancelled immediately using `CancelToken` @xalanq (#54)
- deps: bump `flutter_rust_bridge` to `2.7.1`

## 0.9.8

- deps: bump `freezed_annotation` constraint to `^2.4.4`

## 0.9.7

- feat: add `TlsSettings.sni` to configure Server Name Indication for TLS (default: `true`) (#43)
- deps: bump `flutter_rust_bridge` to `2.7.0`

## 0.9.6

- fix: missing response body in DevTools when using Stream response
- fix: Stream not finishing when using `onReceiveProgress`

## 0.9.5

- feat: DevTools integration (Network Tab)
- feat: `HttpBody.json` now accepts `Object?` instead of `Map<String, dynamic>` to align with JSON spec

## 0.9.4

- feat: allow specifying ports in `DnsSettings`
- fix: timeout exception when using `DnsSettings` (#39)
- fix: do not emit final `(-1, -1)` progress event when content length is unknown

## 0.9.3

- feat: `onSendProgress` should infer `total` also from `Content-Length` header
- feat: optimize compiled binary size @xalanq #40
- fix: `Unhandled Exception` when `HttpBody.stream` or `HttpBody.bytes` with `onSendProgress` is canceled

## 0.9.2

- feat: add `--remap-path-prefix=$HOME/.cargo/=/.cargo/` to `RUSTFLAGS` to be more reproducible
- feat: respect channel in `rust-toolchain.toml`
- fix: support text body compressed in `gzip` and `brotli`
- fix: `requestStream` should throw `RhttpCancelException` instead of emitting an `Unhandled Exception` when request is canceled
- deps: bump `flutter_rust_bridge` to `2.6.0`

## 0.9.1

- feat: allow reuse of same `CancelToken` for multiple requests, all requests are canceled when token is canceled

## 0.9.0

- feat: add `ProxySettings.proxy('http://localhost:8080')` and other proxy settings
- feat: improve performance when uploading a byte stream
- feat: improve performance when tracking progress during download of a large binary file
- feat: `onSendProgress` and `onReceiveProgress` now always emit the final progress event (100%)
- fix: set `idleTimeout` in `IoCompatibleClient` no longer throws an exception

## 0.8.2

- fix: possible `CloseStreamException` when using `IoCompatibleClient`
- deps: bump `flutter_rust_bridge` to `2.5.1`

## 0.8.1

- deps: bump `flutter_rust_bridge` to `2.5.0`

## 0.8.0

- feat: add `IoCompatibleClient`, a compatibility layer for dart:io's `HttpClient`
- feat: add `dnsSettings` to `ClientSettings` to provide custom DNS resolution
- **BREAKING**: `timeout` and `connectTimeout` moved to `TimeoutSettings` (deprecated in 0.7.2)

## 0.7.2

- feat: add `keepAliveTimeout`, `keepAlivePing` to new `TimeoutSettings` (@nicobritos)
- **DEPRECATED**: `timeout` and `connectTimeout` moved to `TimeoutSettings`

## 0.7.1

- fix: export `RhttpInvalidCertificateException`, `RhttpConnectionException`
- deps: remove `plugin_platform_interface` dependency
- deps: bump `flutter_rust_bridge` to `2.4.0`

## 0.7.0

- fix: creating a second client might overwrite the first client due to memory address conflict
- **BREAKING**: change `RhttpInvalidClientException` to `RhttpClientDisposedException`

## 0.6.2

- feat: add `baseUrl` setting to `ClientSettings`
- feat: add `redirectSettings` to `ClientSettings`
- feat: add `RhttpRedirectException`
- feat: `RhttpCompatibleClient.close` cancels all running requests similar to `IOClient` of `http` package

## 0.6.1

- feat: add `onSendProgress` and `onReceiveProgress`
- feat: increase performance of `HttpBody.stream`
- feat: always compile Rust in release mode

## 0.6.0

- feat: add `HttpBody.stream` to send a stream as request body
- feat: `RhttpCompatibleClient` sets `throwOnStatusCode` to `false` to conform with `http` package

## 0.5.4

- feat: wrap any exception in `RhttpCompatibleClient` into `RhttpWrappedClientException`

## 0.5.3

- feat: add `RhttpConnectionException` to catch connection errors like no internet, server not reachable, etc.
- feat: add `RhttpCompatibleClient.createSync`
- feat: add `cancelRunningRequests` parameter to `RhttpClient.dispose`
- fix: creating a client with HTTP/3 fails with `no async runtime found`

## 0.5.2

- fix: `RetryInterceptor` should throw `RhttpCancelException` if request is canceled during retry

## 0.5.1

- feat: add `RhttpClient.createSync`
- feat: add `HttpHeaders.copyWith`, `HttpHeaders.copyWithout`
- feat: add convenience method: `HttpTextResponse.bodyToJson`
- fix: reset parameters in `RetryInterceptor.shouldRetry` before retrying

## 0.5.0

- feat: interceptors (e.g. `RetryInterceptor`)
- feat: certificate pinning
- feat: client certificate / mutual TLS
- feat: add `ProxySettings`
- **BREAKING**: `requestGeneric` renamed to `request`, `request` removed

## 0.4.0

- feat: add `RhttpCompatibleClient` that is compatible with the [http](https://pub.dev/packages/http) package

## 0.3.2

- docs: update README

## 0.3.1

- docs: add benchmark

## 0.3.0

- feat: add `HttpBody.multipart`
- feat: change `TlsSettings.verifyCerts` to `TlsSettings.verifyCertificates`

## 0.2.0

- feat: add `RhttpStatusCodeException`, `RhttpInvalidCertificateException`
- feat: add `TlsSettings`

## 0.1.0

- feat: request body types
- feat: client for connection pooling / reuse
- feat: cancel requests
- feat: improve error handling with `RhttpException`

## 0.0.2

- feat: query, headers, body

## 0.0.1

- initial release
