# AGENTS.md

Guidance for coding agents working in this repository.

## What this is

An HTTP client for Dart and Flutter backed by Rust ([reqwest](https://crates.io/crates/reqwest)) through FFI with
[flutter_rust_bridge](https://pub.dev/packages/flutter_rust_bridge) (frb) 2.13. It is a fork of
[rhttp](https://codeberg.org/Tienisto/rhttp) by Tienisto, renamed to `oxhttp` / `oxhttp_flutter`
(`Rhttp*` classes became `OxHttp*`). Features: HTTP/1–3, WebSockets, interceptors and retry,
cancellation, cookies, TLS options and certificate pinning, proxies, custom DNS, DevTools
profiling, and adapters for `package:http`, `dart:io`, dio and `package:web_socket_channel`. Web is not supported.

## Repository layout

A Dart pub workspace (root `pubspec.yaml`, SDK `^3.13.0`) with these members:

| Path | Purpose |
|---|---|
| `oxhttp/` | Pure Dart package. All Dart logic and the Rust crate live here. |
| `oxhttp/rust/` | Rust crate `oxhttp` (`cdylib` + `staticlib`), toolchain pinned in `rust-toolchain.toml`. |
| `oxhttp/hook/build.dart` | Native-assets build hook: compiles the crate with `native_toolchain_rust`. |
| `oxhttp_flutter/` | Thin Flutter plugin: re-exports `package:oxhttp` and adds platform glue (Android Kotlin plugin, Swift packages for iOS and macOS, CMake). |
| `oxhttp_flutter/example/` | Flutter example app, one file per feature in `lib/`. |
| `benchmark/` | Flutter benchmark app plus a Node.js server (`benchmark/nodejs/server.js`). |
| `test/e2e/` | End-to-end tests against a Rust test server (`server/`): the suite and desktop runner (`oxhttp_e2e/`), and a Flutter app running the same suite on Android and iOS (`oxhttp_flutter_e2e/`). See its README. |

The root `README.md` is a symlink to `oxhttp_flutter/README.md`, the user-facing documentation.

## Architecture

### Rust crate (`oxhttp/rust/src`)

frb generates bindings for everything public in `crate::api` (`flutter_rust_bridge.yaml`).

- `api/client.rs`: `ClientSettings` and its sub-settings (cookies, proxy, redirect, timeouts,
  TLS, DNS, pool), `create_client` which turns them into a `reqwest::Client`, and the opaque
  `RequestClient` (reqwest client, version preference, client-wide `CancellationToken`, optional
  cookie jar). Requests without a client and settings share one `RequestClient` per process
  (`shared_default`). Static and Dart-callback DNS resolvers. The redirect policy of a client reads a task-local,
  through which `with_redirect_settings` replaces it for one request and returns the followed redirects. Default
  headers are added by `add_default_headers` in `api/http.rs`, because reqwest keeps only one value per name.
- `api/http.rs`: request entry points, which take the request as one `OxHttpRequest` (method, URL,
  query, headers, body, body stream). `make_http_request` returns the full body as text or
  bytes, or as a `LargeBody` handle for `take_large_body`, because frb copies return values byte by
  byte; `make_http_request_receive_stream` streams the body through a `StreamSink` and reports
  the head via `on_response` / `on_error` callbacks. Both race the request against the request
  and client cancel tokens with `tokio::select!`. `make_http_request_helper` builds and executes
  the reqwest request and maps reqwest errors to `OxHttpError`.
- `api/download.rs`: `download_file`, which saves the response body to a file (`utils/new_file.rs`). It rejects every
  status but 2xx.
- `api/progress.rs`: `TransferProgress`, the progress of transfers whose bytes do not pass through Dart. Dart polls
  it (`src/util/transfer_progress_poller.dart`).
- `api/error.rs`: `OxHttpError` (cancel, timeout, redirect, status code, invalid certificate,
  connection, connection lost, file, unknown). `STREAM_CANCEL_ERROR` is a sentinel string because stream errors can
  only travel as `anyhow` errors.
- `api/stream.rs`: Dart→Rust byte stream (bounded `mpsc` channel) for streamed request bodies.
- `api/native_buffer.rs`: `NativeBuffer`, Rust memory that Dart fills directly (`src/util/native_buffer.dart`). Large
  request bodies, multipart items, stream chunks and WebSocket messages are passed in it, because frb copies arguments
  byte by byte on the Dart thread.
- `api/response_stream.rs`: `create_response_stream`, which connects the Dart listener of a streamed
  response with its request. Dropping the `ResponseStreamHandle` (cancelled subscription or garbage
  collected response) ends the request, which observes it through its `ResponseStreamMonitor`.
  Dart also reports the bytes it received there: the request stops reading while more than `WINDOW` bytes are
  unread, because a `StreamSink` has no backpressure.
- `api/cookie.rs`: `StoredCookie` and the functions that read, add and remove a client's cookies. Cookies can also be
  supplied with `CookieSettings::cookies` when the client is created; persisting them is up to the user.
- `api/web_socket.rs`: WebSockets implemented manually as an HTTP/1.1 `Upgrade` through
  reqwest (so TLS, proxy and DNS settings apply), then `tokio-tungstenite` on the upgraded
  connection. `OxWebSocketHandle` owns a session task (`run_session`) that receives commands over a
  channel and emits `OxWebSocketEvent`s. Dart reports consumed messages with `web_socket_consumed`: the
  session stops reading while more than `MAX_UNREAD` bytes are unread. `Heartbeat` schedules the optional pings;
  any received byte counts as an answer (`utils/last_read.rs`). Redirects are forced off and HTTP/1.1 is forced.
  Each connection has its own reqwest client (`RequestClient::for_web_socket`), which shares the cookie jar and the
  cancel token of the client from Dart, if there is one.
- `api/isolate.rs`: `IsolateHandle`, kept by each Dart isolate until it exits and passed with every
  request. Its native finalizer cancels the requests of the isolate, e.g. on a hot restart.
- `api/log.rs`: `LogLevel`, `LogRecord` and the registration of Dart loggers (`create_logger_id`,
  `register_logger`, `set_logger_level`).
- `api/init.rs`: frb init (installs the Dart log bridge, backtraces) and, on Android, the JNI entry point
  `init_android`, called by `OxHttpFlutterPlugin.kt` to give the crate access to the Java VM.
- `utils/android_verifier.rs`: `AndroidVerifier`, the verifier of `RootCertSource::Platform` on Android, which calls the
  `X509TrustManagerExtensions` of the app through JNI. Other platforms use `rustls-platform-verifier`.
- `utils/blocking.rs`: keeps the platform's certificate check, which blocks its thread, from delaying timeouts,
  cancellation and other requests. TCP connections are opened in a task of their own (`ConnectInTask`), HTTP/3
  requests are dropped on another thread (`drop_in_background`).
- `utils/connection_error.rs`: recognizes failed and lost connections by the error types of hyper, h2 and
  h3, whose versions must therefore match those of reqwest.
- `utils/cookie_jar.rs`: `CookieJar`, a `cookie_store::CookieStore` (the store behind reqwest's
  `Jar`, already in the tree through reqwest's `cookies` feature) that implements reqwest's
  `CookieStore` trait and can be read and filled from Dart. Validates supplied cookies.
- `utils/public_suffix.rs`: `is_public_suffix`, which keeps servers from setting cookies for e.g. `co.uk`. It searches
  the embedded `public_suffixes.txt`, generated by `oxhttp/tool/update_public_suffixes.dart`.
- `utils/file_body.rs`: streams a file as a request body or multipart part with a known length, so that the request
  has a `Content-Length`.
- `utils/new_file.rs`: `NewFile`, a file written under a temporary name, which it keeps until it is complete and which
  is deleted otherwise.
- `utils/logger.rs`: the global `log::Log` that forwards records to the registered Dart loggers.
  Client work runs in `logger::scope` (a tokio task-local holding `ClientSettings::logger_id`);
  records outside any scope (spawned connection tasks) go to every logger. `tracing` events of
  h2/h3/quinn arrive through `tracing`'s `log` feature.
- `utils/system_proxy.rs`: `system_proxy`, which looks up the proxy of the operating system for every connection, on
  Android with `java.net.ProxySelector` through JNI, on iOS and macOS with CFNetwork.
- `utils/tls.rs`: certificate verifiers that reqwest does not offer. `pinned_config` and `platform_config` build the
  whole rustls configuration for `TlsSettings::certificate_pins` and `RootCertSource::Platform`, because reqwest
  ignores its own TLS options with a preconfigured one: new TLS settings must be added in both places.
- `utils/response_body.rs`: replaces the body of a response with one that observes the read timeout, or that must be
  as long as announced (HTTP/3). The read timeout of reqwest is not used, because it also limits uploads and a request
  cannot replace it. Also joins the chunks of a streamed response that have already arrived (`join_ready_chunks`).
- `utils/socket_addr.rs`: parses the IP addresses of DNS settings, whose port defaults to `0`.

### Dart package (`oxhttp/lib`)

- `oxhttp.dart`: the public export list. New public types must be added here explicitly.
- `src/ox_http.dart`: `OxHttp.init()` (loads the native asset, then `RustLib.init`) and static
  one-off request methods.
- `src/client/ox_http_client.dart`: `OxHttpClient`, the reusable client wrapping a Rust
  `RequestClient`; also gives access to its cookies.
- `src/request.dart`: `requestInternalGeneric`, the single request pipeline used by every
  client: interceptors (`beforeRequest` / `afterResponse` / `onError`), progress callbacks,
  header digestion, Dart→Rust body streams, cancel-token wiring, DevTools profiling, and Rust
  error to `OxHttpException` conversion.
- `src/model/`: public data types (settings, request, response, headers, exceptions, cancel
  token, cookie, websocket). Each has an `@internal` `toRustType()` / parse function mapping
  to and from the generated Rust types.
- `src/interceptor/`: `Interceptor`, `SimpleInterceptor`, `SequentialInterceptor`, `RetryInterceptor`.
- `src/client/compatible_client.dart` (`package:http` `BaseClient`) and `src/client/io/`
  (`dart:io` `HttpClient`): adapters on top of `OxHttpClient`.
  `io_exceptions.dart` has a subclass of each `OxHttpException` that also implements the exception of `dart:io`.
- `src/client/ox_web_socket_connection.dart`: Dart side of WebSockets. The handshake is an `HttpRequest` with
  `HttpExpectBody.webSocket` that passes through `requestInternalGeneric`, so that interceptors and retries work.
  They see `OxHttpException`s, which `connectWebSocketInternal` replaces by the original `OxWebSocketException`.
- `src/client/compatible_web_socket.dart`: adapters on top of `OxWebSocketConnection` for `package:web_socket`
  (`WebSocket`) and, through its `AdapterWebSocketChannel`, `package:web_socket_channel`.
- `src/logging.dart`: registers each `ClientSettings.logger` with Rust once per isolate, keeps its
  Rust level in sync and maps Rust records to `Level`s.
- `src/isolate.dart`: the `IsolateHandle` of this isolate, created by `OxHttp.init`.
- `src/dev_tools.dart`: `http_profile` integration for the DevTools Network tab.
- `src/util/`: small helpers (stream conversion, progress notification, collection extensions).
- `src/rust/`: **generated by frb, never edit by hand** (includes `*.freezed.dart`).

### Native build

`oxhttp/hook/build.dart` builds the crate for the target OS and registers it as the code asset
`package:oxhttp/src/rust/frb_generated.dart`. It always sets `RUSTFLAGS='--cfg reqwest_unstable'`
(required for HTTP/3), plus deployment targets on Apple platforms and a SONAME on Linux.
An app can download the library from the GitHub release `v<version of oxhttp>` instead, with
`hooks.user_defines.oxhttp.prebuilt_binaries` (`prebuilt_binaries_hook`).
Release mode is the default; an app opts into a debug build with
`hooks.user_defines.oxhttp.debug: true` in its pubspec, and out of HTTP/3 (cargo feature `http3`)
with `hooks.user_defines.oxhttp.http3: false`. On iOS/macOS the library is resolved via
`ExternalLibrary.process`, elsewhere frb dlopens it by name (see `OxHttp.init`).

## Commands

Run from the repository root unless noted. `RUSTFLAGS='--cfg reqwest_unstable'` is needed for
any direct `cargo` invocation.

```shell
flutter pub get                                                   # workspace dependencies
dart format --set-exit-if-changed oxhttp_flutter/lib oxhttp_flutter/test oxhttp
flutter analyze oxhttp_flutter oxhttp
(cd oxhttp/rust && RUSTFLAGS='--cfg reqwest_unstable' cargo test --locked)
(cd oxhttp/rust && RUSTFLAGS='--cfg reqwest_unstable' cargo test --locked --no-default-features)   # without HTTP/3
(cd oxhttp && dart test)                                          # builds the crate via the hook
(cd oxhttp_flutter && flutter test)
(cd test/e2e/oxhttp_e2e && dart test)                             # end-to-end, builds and starts the test server
test/e2e/run_mobile.sh android                                    # or ios: end-to-end on an emulator or simulator
```

After changing anything public in `oxhttp/rust/src/api`, regenerate the bindings from `oxhttp/`
(the codegen version must match the pinned frb version `2.13.0`, see `oxhttp/CONTRIBUTE.md`):

```shell
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked   # once
RUSTFLAGS='--cfg reqwest_unstable' flutter_rust_bridge_codegen generate
```

Commit the regenerated `oxhttp/lib/src/rust/**` and `oxhttp/rust/src/frb_generated.rs`
together with the Rust change.

CI (`.github/workflows/ci.yml`) runs the commands above on the newest supported Flutter, and the
tests again after `flutter pub downgrade` on the oldest one (Flutter 3.47.0 / Dart 3.13). Keep
dependency lower bounds honest.

`.github/workflows/prebuilt-binaries.yml` is started manually and builds the library for every target, for
`prebuilt_binaries_hook`. It calls cargo directly: keep its flags in sync with `oxhttp/hook/build.dart` and its targets
with `rust-toolchain.toml`.

## Tests

- Rust unit tests sit in `#[cfg(test)] mod tests` at the bottom of each module (WebSocket
  protocol and lifecycle, cookies, socket addresses). `utils/test_server.rs` has TLS and QUIC servers for them.
- `oxhttp/test/integration/`: most tests mock the Rust API with `MockRustLibApi` from
  `test/mocks.dart` and `RustLib.initMock`, then assert on the arguments passed to Rust.
  `cookie_test.dart` and `websocket_test.dart` call `OxHttp.init` and hit real local servers
  (TLS fixtures in `test/fixtures/websocket/`, see its README for regeneration).
- `oxhttp_flutter/test/integration/`: mocked tests for clients, interceptors, retry, cancellation,
  proxy and base URL, with their own `mocks.dart`.
- `test/e2e/`: end-to-end tests against the Rust server in `test/e2e/server` over HTTP/1.1, h2c,
  TLS, HTTP/2, HTTP/3, and WebSockets. CI runs them on Linux, macOS, and Windows, and through
  `run_mobile.sh` on an Android emulator and an iOS simulator. The suite in
  `oxhttp_e2e/lib/src/tests/` declares tests through `TestHarness`, never `package:test` or
  `flutter_test` directly, so that `oxhttp_flutter_e2e` can run it on Android and iOS.
- `test/e2e/oxhttp_e2e/test/conformance_test.dart`: runs the `http_client_conformance_tests` of the Dart team, which are
  only available from git, against `OxHttpCompatibleClient`. Update the pinned commit from time to time.
- Test names read as sentences: `test('Should ...', ...)`.

## Conventions

### Documentation (required)

- **Every function and method gets a short, descriptive doc comment**, including private ones
  (`_foo` in Dart, non-`pub` and `pub(crate)` in Rust), test helpers, extension methods, and
  trait impls whose behaviour is not obvious. Types, fields and enum variants that are not
  self-explanatory are documented too.
- Doc comments use `///` in both languages; Rust modules start with a `//!` line describing
  the module. Keep them to one or two sentences that say what it does and anything a caller
  must know (preconditions, errors, side effects). Do not restate the signature.
- Reference identifiers with `[name]` in Dart and backticks in Rust.
- Doc comments on public items in `rust/src/api` are copied into the generated Dart bindings, so
  regenerate after changing them.
- Overrides inherit the documentation of what they override; document them only when they
  behave differently, e.g. unsupported or ignored members of the `dart:io` adapter.
- Test cases are described by their name and need no doc comment; test helpers do.
- Private constructors that only assign fields need no doc comment.
- Check Rust coverage with `RUSTFLAGS='--cfg reqwest_unstable -W missing_docs' cargo test`.
- Good examples: `oxhttp/rust/src/api/cookie.rs`, `OxHttpClient.getCookies`,
  `_userDefine` in `oxhttp/hook/build.dart`.

### Source comments (sparse)

- Comment only what the code cannot say: a non-obvious reason, an invariant, a protocol rule,
  a workaround with its upstream issue link. One short, precise line is the norm.
- No comments that narrate what the next line does, no commented-out code, no changelog-style
  remarks.
- Good examples: `// Redirecting an upgrade can forward credentials or downgrade wss to ws.` and
  `// Install the sink before polling the socket: early server messages cannot be lost.` in
  `web_socket.rs`.

### Code style

- Dart: `dart format` (the Flutter package preserves trailing commas), `package:lints`
  recommended set for `oxhttp`, core set for `oxhttp_flutter`. Use `package:oxhttp/src/...`
  imports inside the package and alias generated imports (`as rust`, `as rust_client`, ...).
  Mark cross-file helpers that are not public API with `@internal`.
- Rust: `rustfmt` defaults, edition 2021. Map errors to `OxHttpError` (HTTP) or
  `OxWebSocketError` (WebSocket) instead of panicking; prefer the `Debug` form of underlying
  errors in messages because it carries the root cause.
- Dart public API changes go through `oxhttp/lib/oxhttp.dart` and are documented in the
  README of `oxhttp_flutter` when user-facing.

### Changes and commits

- Add an entry under `## Unreleased` in `oxhttp/CHANGELOG.md` and, if it affects Flutter users,
  `oxhttp_flutter/CHANGELOG.md`. Prefix breaking changes with `**BREAKING**:`.
- `oxhttp` and `oxhttp_flutter` always have the same version: change it in both `pubspec.yaml` files together, even if
  only one of the packages changed. `RELEASING.md` lists all steps of a release.
- Commit messages follow Conventional Commits: `feat:`, `fix(io):`, `chore:`, `test:`, `ci:`.

## Gotchas

- Do not edit generated files (`oxhttp/lib/src/rust/**`, `oxhttp/rust/src/frb_generated.rs`).
- Synchronous Rust calls (`#[frb(sync)]`) run on the Dart thread without a Tokio runtime; enter
  `FLUTTER_RUST_BRIDGE_HANDLER.async_runtime()` when the code needs one (see `register_client_sync`).
- Certificate pins are compared only with the server's own certificate: the peer chooses the others it sends,
  so matching them would make the pins useless.
- Do not use `rustls-platform-verifier` on Android: it always looks up revoked certificates online and rejects a
  certificate if that fails, e.g. because Android blocks HTTP. reqwest still depends on it, but does not call it as
  long as every client sets its roots or its TLS configuration.
- Without `TlsSettings`, the client trusts only the bundled webpki roots, not the platform store.
- Android init must stay idempotent: several Flutter engines can attach the plugin in one process.
- The Android package `de.frankenapps.oxhttp_flutter` appears both in `OxHttpFlutterPlugin.kt`
  and the `#[jni_mangle]` attributes in `init.rs`; change them together.
- A Dart callback awaited in Rust never completes once its isolate has exited (hot restart): race it
  against `isolate::exit_token`, and do not hold an `IsolateHandle` across an `await`.
- A Dart callback that can throw must return `DartFnFuture<anyhow::Result<T>>`: without the `Result`, frb
  panics when it throws, which aborts the app in release builds.
- Do not use `std::pin::pin!` in the crate outside of tests: frb's code generator cannot parse its expansion. Use
  `Box::pin`.
- frb keeps the arguments and callbacks of a call alive until it returns: do not pass an object whose garbage
  collection should end the call, nor create the callbacks in a function whose closures capture it
  (see `_sendForStream` in `request.dart`).
- Spawned tasks do not inherit the logger scope: wrap work spawned for a client in
  `logger::scope(logger_id, ...)` (see `web_socket_listen`), and sync entry points in `logger::sync_scope`.
- `forceSameCodegenVersion: false` in `OxHttp.init` is deliberate so apps can use another frb version.
