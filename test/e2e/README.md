# End-to-end tests

These tests run oxhttp against a real server over real sockets: no mocks. They
cover cookies, custom CAs, WebSockets, HTTP/2, HTTP/3, request cancellation,
headers, and query encoding. The same suite runs on desktop (Linux, macOS,
Windows) and with `oxhttp_flutter` on Android and iOS. CI runs all five: the
mobile jobs call `run_mobile.sh` on an Android emulator (started by
`reactivecircus/android-emulator-runner` on Linux) and an iOS simulator (booted
by the script on macOS).

| Path | Purpose |
|---|---|
| `server/` | Rust test server: HTTP/1.1, h2c, HTTP/1.1 and HTTP/2 over TLS, HTTP/3 (QUIC), and WebSockets. |
| `oxhttp_e2e/` | The test suite (`lib/`) and its desktop runner (`test/e2e_test.dart`), a pure Dart package. |
| `oxhttp_flutter_e2e/` | Flutter app that runs the same suite as an integration test on Android and iOS. |
| `run_mobile.sh` | Starts the server, boots an emulator or simulator if needed, and runs the Flutter app's tests. |

## Running

Desktop. This builds the server with cargo, starts it on the loopback interface,
and stops it afterwards:

```shell
cd test/e2e/oxhttp_e2e && dart test
```

This also runs the [conformance tests](https://github.com/dart-lang/http/tree/master/pkgs/http_client_conformance_tests)
of the Dart team for clients of `package:http` (`test/conformance_test.dart`), which start servers of their own.

Android emulator or iOS simulator (macOS only for iOS):

```shell
test/e2e/run_mobile.sh android
test/e2e/run_mobile.sh ios
test/e2e/run_mobile.sh android --plain-name 'Cookies'   # extra args go to flutter test
```

The script uses a running emulator or simulator. If none is running, it boots
one (`ANDROID_AVD`, `IOS_SIMULATOR`) and shuts it down afterwards. The Android
emulator reaches the server at `10.0.2.2`, and the iOS simulator at `127.0.0.1`.

The app shows the progress on the screen of the device: how many tests passed and failed, the current test, and the
names of the failed ones.

If the tests fail on Android, the script prints the relevant part of the device
log. It retries only if flutter loses the connection to the app before any test
ran.

For a physical device, set `OXHTTP_E2E_HOST` to this machine's LAN IP address.
The server then listens on all interfaces, and its certificate covers that
address. The device must be able to reach the address over TCP and UDP (UDP for
HTTP/3), so `adb reverse` is not enough:

```shell
OXHTTP_E2E_HOST=192.168.1.20 OXHTTP_E2E_DEVICE=<flutter device id> test/e2e/run_mobile.sh android
```

To debug against a server you started yourself, run
`cargo run -- --verbose --http-port 8080` in `server/`. Then point either runner
at it: set `OXHTTP_E2E_HOST` and `OXHTTP_E2E_HTTP_PORT` as environment
variables for `dart test`, or pass them as `--dart-define`s to
`flutter test integration_test`.

## The server

On every start, the server generates a CA and a server certificate valid for one
week. The certificate covers `localhost`, `127.0.0.1`, `::1`, `example.test`,
`*.example.test`, and each `--san`. No platform trusts the CA, so every TLS test
depends on oxhttp's custom-root handling. The server also generates an unrelated
CA that signs nothing, which the negative tests use.

It prints one JSON line with `httpPort`, `httpsPort`, `h3Port`, `ca`,
`unrelatedCa`, and `publicKeySha256`, and serves the same data at `GET /info`. Devices only need the
host and the plain HTTP port, and fetch the rest from there. All transports
serve the same routes. `server/src/routes.rs` has the full list:

- `/echo`: the request as JSON, including the method, the raw and decoded query,
  the headers in order, the body, the HTTP version, TLS, and the number of the
  connection, which shows whether requests shared one.
- `/delay?ms=N`, `/status?code=N`, `/response-headers?name=value...`
- `/cookies?set=<Set-Cookie>...&redirect=<path>`
- `/gzip`: the text `compressed`, compressed with gzip.
- `/stream?id=X&chunks=N&interval_ms=M` and `/stream-stats?id=X`: a slow response.
  The server records whether the client aborted it, so cancellation is checked
  on the server, not only in the client.
- `/abort?chunks=N&scope=S`: breaks off the `response` or the whole `connection` after N chunks.
- `/ws`: a WebSocket echo. It first sends the handshake request as JSON. Send
  `close:<code>:<reason>` to make the server close the connection, or `hang` to make it stop
  reading and sending.

The plain HTTP port also works as an HTTP proxy: requests to other hosts are answered as if they were for the server,
and `CONNECT` opens a tunnel to its TLS port. `run_mobile.sh` sets it as the system proxy of an Android emulator during
the tests, and restores the previous proxy afterwards.

## Writing tests

The suite in `oxhttp_e2e/lib/src/tests/` imports neither `package:test` nor
`flutter_test`. It declares tests through `TestHarness`, which each runner fills
with its framework's functions, and it asserts with `package:matcher`. Use
`E2eContext` for clients: `e2e.client(transport)` trusts the server's CA, maps
the `*.test` host names to the server, bypasses system proxies, and disposes the
client after the test. Most groups loop over `Transport.values`, so a new test
runs over HTTP/1.1, h2c, HTTP/1.1 over TLS, HTTP/2, and HTTP/3.
