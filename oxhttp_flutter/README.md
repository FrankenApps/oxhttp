# oxhttp_flutter

[![pub package](https://img.shields.io/pub/v/oxhttp_flutter.svg)](https://pub.dev/packages/oxhttp_flutter)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

Make HTTP requests using Rust for Flutter developers.

> **Fork notice:** [`oxhttp_flutter`](https://pub.dev/packages/oxhttp_flutter) is a fork of [rhttp](https://pub.dev/packages/rhttp) by Tienisto, used under the MIT license.
> The Dart-only part is published as [oxhttp](https://pub.dev/packages/oxhttp).

## About

The [oxhttp_flutter](https://pub.dev/packages/oxhttp_flutter) package is a Flutter wrapper around the [oxhttp](https://pub.dev/packages/oxhttp) package which in turn is a Dart FFI wrapper around [reqwest](https://crates.io/crates/reqwest) crate, which is a fast and reliable HTTP client for Rust.
It has the same API as `oxhttp` and adds the setup that [`RootCertSource.platform`](#-root-certificate-source) and the [proxy of the operating system](#-proxy) need on Android.
On the other platforms, both packages work the same.
For optimal performance, we use FFI with [flutter_rust_bridge](https://pub.dev/packages/flutter_rust_bridge) to call Rust code.

The default HTTP client in Dart is part of `dart:io`, which lacks configurability and performance compared to other HTTP clients.
Furthermore, HTTP/2 and HTTP/3 are either missing or not supported by default.

Compared to [cronet_http](https://pub.dev/packages/cronet_http) and [cupertino_http](https://pub.dev/packages/cupertino_http), this package offers a unified, feature-rich API
that also works on Windows and Linux.

The APK size will increase by about 6.2 MB on arm64 (3.1 MB compressed for the download) and 18 MB if compiled for all architectures (x64, arm32, arm64).
[Disabling HTTP/3](#-disable-http3) reduces this to 5.5 MB on arm64 (2.8 MB compressed).

Web is currently not supported.

The project is a fork of [rhttp](https://codeberg.org/Tienisto/rhttp) migrated to [dart hooks](https://dart.dev/tools/hooks) and with [WebSocket](https://developer.mozilla.org/en-US/docs/Web/API/WebSockets_API) support and lots of other fixes and improvements added on top.

## Features

- ✅ HTTP/1, HTTP/1.1, HTTP/2, and HTTP/3 support
- ✅ WebSockets with typed text and binary messages
- ✅ TLS 1.2 and 1.3 support
- ✅ Connection pooling
- ✅ Interceptors
- ✅ Retry (optional)
- ✅ Certificate pinning
- ✅ Proxy support
- ✅ Custom DNS resolution
- ✅ Cookies
- ✅ Strong type safety
- ✅ DevTools support ([Network tab](https://docs.flutter.dev/tools/devtools/network))
- ✅ Compatible with [dart:io](https://api.dart.dev/stable/dart-io/HttpClient-class.html), [http](https://pub.dev/packages/http), [dio](https://pub.dev/packages/dio), and [web_socket_channel](https://pub.dev/packages/web_socket_channel)

## Benchmark

[oxhttp_flutter](https://pub.dev/packages/oxhttp_flutter) is much faster at downloading large files and faster at downloading small files compared to the default HTTP client in Dart.

| Small Files (1 KB)                                                                                       | Large Files (10 MB)                                                                                      |
|----------------------------------------------------------------------------------------------------------|----------------------------------------------------------------------------------------------------------|
| ![benchmark-small](https://raw.githubusercontent.com/FrankenApps/oxhttp/main/benchmark/result-small.png) | ![benchmark-large](https://raw.githubusercontent.com/FrankenApps/oxhttp/main/benchmark/result-large.png) |

Referred packages: [dio](https://pub.dev/packages/dio) (5.11.1), [http](https://pub.dev/packages/http) (1.6.0), oxhttp_flutter (0.1.0)

Median of 3 runs of a macOS release build against a local HTTPS server, on an Intel Core i5-1038NG7.

Checkout the benchmark code [here](https://github.com/FrankenApps/oxhttp/tree/main/benchmark).

## Table of Contents

- [Getting Started](#getting-started)
- [Build Environment](#build-environment)
  - [Prebuilt binaries](#-prebuilt-binaries)
  - [Debug build of the native library](#-debug-build-of-the-native-library)
  - [Disable HTTP/3](#-disable-http3)
- [Request Basics](#request-basics)
  - [HTTP methods](#-http-methods)
  - [Request query parameters](#-request-query-parameters)
  - [Request Headers](#-request-headers)
  - [Request Body](#-request-body)
  - [Response Body](#-response-body)
  - [Upload and Download Files](#-upload-and-download-files)
- [Request Lifecycle](#request-lifecycle)
  - [Cancel Requests](#-cancel-requests)
  - [Progress](#-progress)
- [WebSockets](#websockets)
  - [WebSockets of a Client](#-websockets-of-a-client)
- [Client Settings](#client-settings)
  - [Connection Reuse](#-connection-reuse)
  - [Keep-Alive](#-keep-alive)
  - [Timeout](#-timeout)
  - [Base URL](#-base-url)
  - [HTTP version](#-http-version)
  - [TLS version](#-tls-version)
  - [TLS Server Name Indication (SNI)](#-tls-server-name-indication-sni)
  - [Certificate Pinning](#-certificate-pinning)
  - [Root certificate source](#-root-certificate-source)
  - [Client Authentication](#-client-authentication--mutual-tls)
  - [Disable certificate verification](#-disable-certificate-verification)
  - [Proxy](#-proxy)
  - [Redirects](#-redirects)
  - [DNS resolution](#-dns-resolution)
  - [Cookies](#-cookies)
  - [Default Headers](#-default-headers)
  - [User-Agent](#-user-agent)
  - [Compression](#-compression)
  - [Logging](#-logging)
- [Intercept](#intercept)
  - [Interceptors](#-interceptors)
  - [RetryInterceptor](#-retryinterceptor)
- [Error Handling](#error-handling)
  - [Exceptions](#-exceptions)
  - [Throw on Status Code](#-throw-on-status-code)
- [Compatibility Layer](#compatibility-layer)
  - [WebSocketChannel](#-websocketchannel)
- [Limitations of reqwest](#limitations-of-reqwest)

## Getting Started

### ➤ Supported Flutter versions

The **current** and the **previous minor** stable Flutter release are guaranteed to be supported,
and both are tested in CI.
Currently, these are **Flutter 3.50** and **Flutter 3.47**, so the minimum version is Flutter 3.47.0.

Older Flutter versions are not supported. When a new minor Flutter version is released,
support for the oldest one may be dropped in the next release of this package.

### ➤ Installation

1. Install Rust via [rustup](https://rustup.rs/), unless you use [prebuilt binaries](#-prebuilt-binaries).
   - The fitting Rust version will be downloaded by the [native_toolchain_rust](https://pub.dev/packages/native_toolchain_rust) build tool
2. For Android: Install [Command-line tools](https://stackoverflow.com/questions/68236007/i-am-getting-error-cmdline-tools-component-is-missing-after-installing-flutter)
   - Make sure to have the latest NDK installed. [rhttp#44](https://github.com/Tienisto/rhttp/issues/44)
3. For iOS and macOS: Use [Swift Package Manager](https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-app-developers), which Flutter enables by default. CocoaPods is not supported.
   - If you disabled it, run `flutter config --enable-swift-package-manager`
4. Add `oxhttp_flutter` to `pubspec.yaml`:

```yaml
dependencies:
  oxhttp_flutter: <version>
```

### ➤ Initialization

```dart
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

void main() async {
  await OxHttp.init(); // add this
  runApp(MyApp());
}
```

### ➤ Usage

```dart
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

void main() async {
  await OxHttp.init();
  
  // Make a GET request
  HttpTextResponse response = await OxHttp.get('https://example.com');
  
  // Read the response
  int statusCode = response.statusCode;
  String body = response.body;
}
```

Alternatively, you can use the `OxHttpCompatibleClient` that implements the `Client` of the [http](https://pub.dev/packages/http) package.

For more information, see [Compatibility Layer](#compatibility-layer).

```dart
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:http/http.dart' as http;

void main() async {
  await OxHttp.init();
  
  http.Client client = await OxHttpCompatibleClient.create();
  http.Response response = await client.get(Uri.parse('https://example.com'));

  print(response.statusCode);
  print(response.body);
}
```

## Build Environment

### ➤ Prebuilt binaries

By default, the native library is built from source, which requires Rust.
Alternatively, the build can download a prebuilt library from the [releases on GitHub](https://github.com/FrankenApps/oxhttp/releases):

1. Open the release of the `oxhttp` version in your `pubspec.lock`, e.g. `v1.2.3` for version 1.2.3.
2. Copy the checksums of the targets you build for from its `checksums.txt` into the `pubspec.yaml` of your app
   (or the root `pubspec.yaml` if you use a [pub workspace](https://dart.dev/tools/pub/workspaces)).
   A line `<checksum>  oxhttp-<target>.bin` becomes `<target>: <checksum>`:

```yaml
hooks:
  user_defines:
    oxhttp:
      prebuilt_binaries:
        enabled: true
        sha256:
          aarch64-linux-android: <checksum>
          aarch64-apple-ios: <checksum>
          x86_64-unknown-linux-gnu: <checksum>
```

These are the available targets, unless the release says otherwise:

| Platform | Targets |
|---|---|
| Android | `aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android` (emulator) |
| iOS | `aarch64-apple-ios`, `aarch64-apple-ios-sim`, `x86_64-apple-ios` (simulators) |
| Linux (glibc 2.28 or newer) | `aarch64-unknown-linux-gnu`, `x86_64-unknown-linux-gnu` |
| macOS | `aarch64-apple-darwin`, `x86_64-apple-darwin` |
| Windows | `aarch64-pc-windows-msvc`, `x86_64-pc-windows-msvc` |

The build fails if the download fails, a checksum does not match, or the checksum of a target is missing.
It never falls back to building from source; remove the settings or set `enabled: false` for that.
Update the checksums whenever you update `oxhttp`.
Without `sha256`, the library is **not verified**.

Prebuilt libraries are release builds with HTTP/3: the settings `debug` and `http3` below have no effect on them.

The download is handled by [prebuilt_binaries_hook](https://pub.dev/packages/prebuilt_binaries_hook), which describes all settings,
e.g. `url` to host the libraries yourself.

If you distribute your app, include the licenses of the third-party software in the native library, also if you build it from source.
Each release contains them as `THIRD-PARTY-LICENSES.txt` and `THIRD-PARTY-LICENSES-RUST.html`, e.g. to show them with
[`LicenseRegistry.addLicense`](https://api.flutter.dev/flutter/foundation/LicenseRegistry/addLicense.html) on the license page of your app.

### ➤ Debug build of the native library

The Rust part of this package is compiled by a [build hook](https://dart.dev/tools/hooks).
Build hooks do not know whether your app is built in debug or release mode,
so the native library is always compiled in release mode (`cargo build --release`),
also for Flutter debug builds.

To compile it in debug mode instead (`cargo build`, using the crate's `[profile.dev]`),
add the following to your app's `pubspec.yaml`
(or to the root `pubspec.yaml` if you use a [pub workspace](https://dart.dev/tools/pub/workspaces)):

```yaml
hooks:
  user_defines:
    oxhttp:
      debug: true
```

The key is always placed under `oxhttp`, because that package owns the build hook (also when you depend on `oxhttp_flutter`).
Changing the value re-runs the build hook automatically.

Note: `--dart-define` values and environment variables are **not** passed to build hooks,
so `hooks.user_defines` is the only way to change this setting.

### ➤ Disable HTTP/3

If you do not need HTTP/3, you can leave it out of the native library, which makes it about 0.7 MB smaller on Android arm64
(0.4 MB compressed):

```yaml
hooks:
  user_defines:
    oxhttp:
      http3: false
```

Creating a client with `HttpVersionPref.http3` then throws an `OxHttpClientCreationException`,
and a one-off request (e.g. `OxHttp.get`) with it an `OxHttpUnknownException`.
All other HTTP versions, including the default `HttpVersionPref.all`, are not affected.

## Request Basics

### ➤ HTTP methods

You can make requests using different HTTP methods:

```dart
// Pass the method as an argument
await OxHttp.requestText(method: HttpMethod.post, url: 'https://example.com');

// Use the helper methods
await OxHttp.post('https://example.com');
```

### ➤ Request query parameters

You can add query parameters to the URL:

```dart
await OxHttp.get('https://example.com', query: {'key': 'value'});
```

### ➤ Request Headers

You can add headers to the request:

```dart
await OxHttp.post(
  'https://example.com',
  headers: const HttpHeaders.map({
    HttpHeaderName.contentType: 'application/json',
  }),
);
```

### ➤ Request Body

You can add a body to the request. There are different types of bodies you can use:

**Text**

Pass a string to the `HttpBody.text` constructor.

```dart
// Raw body
await OxHttp.post(
  'https://example.com',
  body: HttpBody.text('raw body'),
);
```

**JSON**

Pass a JSON data structure to the `HttpBody.json` constructor.

The Content-Type header will be set to `application/json` if not provided.

```dart
await OxHttp.post(
  'https://example.com',
  body: HttpBody.json({'key': 'value'}),
);
```

**Binary**

Pass a `Uint8List` to the `HttpBody.bytes` constructor.

```dart
await OxHttp.post(
  'https://example.com',
  body: HttpBody.bytes(Uint8List.fromList([0, 1, 2])),
);
```

**Stream**

Pass a `Stream<List<int>>` to the `HttpBody.stream` constructor.

It is recommended to also provide a `length` to automatically set the `Content-Length` header.

```dart
await OxHttp.post(
  'https://example.com',
  body: HttpBody.stream(
    Stream.fromIterable([[1, 2, 3]]),
    length: 3,
  ),
);
```

**File**

Pass the path of a file to the `HttpBody.file` constructor, or use
[`uploadFile`](#-upload-and-download-files).

The file is read while it is sent. The `Content-Length` header is set to its size.

```dart
await OxHttp.post(
  'https://example.com',
  body: const HttpBody.file('/path/to/video.mp4'),
);
```

**Form**

Pass a flat map to the `HttpBody.form` constructor.

The Content-Type header will be set to `application/x-www-form-urlencoded` if not provided.

```dart
await OxHttp.post(
  'https://example.com',
  body: HttpBody.form({'key': 'value'}),
);
```

**Multipart**

Pass a map of `MultipartItem` to the `HttpBody.multipart` constructor.

The Content-Type header will be overridden to `multipart/form-data` with a random boundary.

```dart
await OxHttp.post(
  'https://example.com',
  body: HttpBody.multipart({
    'name': const MultipartItem.text(
      text: 'Tom',
    ),
    'profile_image': MultipartItem.bytes(
      bytes: Uint8List.fromList(bytes),
      fileName: 'image.jpeg',
    ),
    'video': const MultipartItem.file(
      file: '/path/to/video.mp4',
      fileName: 'video.mp4',
      contentType: 'video/mp4',
    ),
  }),
)
```

`MultipartItem.file` reads the file while it is sent instead of loading it into memory.

### ➤ Response Body

To let Rust do most of the work, you must specify the expected response body type before making the request.

```dart
HttpTextResponse response = await OxHttp.getText('https://example.com');
String body = response.body;

HttpBytesResponse response = await OxHttp.getBytes('https://example.com');
Uint8List body = response.body;

HttpStreamResponse response = await OxHttp.getStream('https://example.com');
Stream<Uint8List> body = response.body;
```

A streamed body is only downloaded as fast as you read it: once about 4 MiB are unread, e.g. because the
subscription is paused, the download waits. This time counts towards the `timeout` of the request, but not towards its
`readTimeout` (see [Timeout](#-timeout)).
Cancel the subscription to stop the download and close its connection.

`downloadFile` returns an `HttpFileResponse` with the `path` of the saved file
(see [Upload and Download Files](#-upload-and-download-files)).

They all extend the `HttpResponse` class, which contains the following properties:

| Property                                  | Description                                                     |
|-------------------------------------------|-----------------------------------------------------------------|
| `String? remoteIp`                        | The IP address of the server or proxy. Null over HTTP/3.        |
| `int? remotePort`                         | The port that belongs to `remoteIp`.                            |
| `int? localPort`                          | The port of the connection on the device. Null over HTTP/3.     |
| `String url`                              | The URL that sent this response, after following redirects.     |
| `List<RedirectInfo> redirects`            | The redirects that were followed, in order.                     |
| `HttpRequest request`                     | The HTTP request that this response is associated with.         |
| `HttpVersion version`                     | The HTTP version of this response.                              |
| `int statusCode`                          | The HTTP status code of this response.                          |
| `String? reasonPhrase`                    | The text sent with the status code. Null over HTTP/2 and 3.     |
| `X509Certificate? certificate`            | The server's certificate. Null without TLS and over HTTP/3.     |
| `List<(String, String)> headers`          | The HTTP headers of this response.                              |
| `Map<String, String> headerMap`           | Response headers converted as a map.                            |
| `Map<String, List<String>> headerMapList` | Response headers converted as a map respecting multiple values. |

### ➤ Upload and Download Files

Transfer files of any size without loading them into memory. Rust reads and writes the file itself, only the progress
passes through Dart.

```dart
await client.uploadFile(
  'https://example.com/video.mp4',
  '/path/to/video.mp4',
  headers: const HttpHeaders.rawMap({'Content-Type': 'video/mp4'}),
  onSendProgress: (sent, total) => print('$sent of $total'),
);

await client.downloadFile(
  'https://example.com/video.mp4',
  '/path/to/video.mp4',
  onReceiveProgress: (received, total) => print('$received of $total'),
);
```

`uploadFile` sends the file as the body of a `PUT` request, or of another `method`. To send it as a form field, use
`MultipartItem.file` instead. Redirects that repeat the body (307 and 308) are not followed.

`downloadFile` writes to a temporary file (`.oxhttp-*.part`) in the same directory and renames it once the download is
complete. If the download fails or is cancelled, the temporary file is deleted and an existing file stays as it was.
Only if the app is killed meanwhile, the temporary file is left behind.

- An existing file is replaced. Set `overwrite: false` to throw an `OxHttpFileExistsException` instead.
- The directory must exist.
- Every status code but 2xx throws an `OxHttpStatusCodeException`, even if `throwOnStatusCode` is `false`, so that an
  error page is never saved.
- Interrupted downloads start from the beginning. Transfers also stop while the operating system suspends the app.

## Request Lifecycle

### ➤ Cancel Requests

You can cancel a request by passing an `abortTrigger`, the same way as `Abortable` requests of the
`http` package: when the future completes, the request is canceled and throws an `OxHttpCancelException`.

If the same trigger is used for multiple requests, all of them are canceled.
If a request receives a trigger that has already completed, it is canceled immediately.

```dart
final abort = Completer<void>();
final request = OxHttp.get(
   'https://example.com',
   abortTrigger: abort.future,
);

// Cancel the request
abort.complete();

// Will throw a `OxHttpCancelException`
await request;
```

`OxHttpCompatibleClient` honors the `abortTrigger` of `AbortableRequest`, `AbortableStreamedRequest` and
`AbortableMultipartRequest` and throws a `RequestAbortedException`. `IoCompatibleClient` cancels on
`HttpClientRequest.abort()`.

### ➤ Progress

You can observe the progress of the request, by providing `onSendProgress` and `onReceiveProgress` callbacks.

Please note that request and response bodies must be either `Stream`, `Uint8List` or a file.

The parameter `total` can be `-1` if the total size is unknown.

Unless the transfer fails, the final value is always emitted, with `sent` / `received` and `total` being equal.

```dart
final request = OxHttp.post(
  'https://example.com',
  body: HttpBody.bytes(bytes),
  onSendProgress: (sent, total) {
    print('Sent: $sent, Total: $total');
  },
  onReceiveProgress: (received, total) {
    print('Received: $received, Total: $total');
  },
);
```

## WebSockets

After `await OxHttp.init()`, create one connection per WebSocket session:

```dart
final connection = await OxWebSocketConnection.connect(
  'wss://example.com/socket',
  headers: const HttpHeaders.rawMap({'Authorization': 'Bearer token'}),
  // Omit protocols unless the server supports subprotocol negotiation.
  protocols: ['chat'],
);

connection.stream.listen(
  (message) {
    switch (message) {
      case OxWebSocketText(:final text):
        print(text);
      case OxWebSocketBinary(:final bytes):
        print('Received ${bytes.length} bytes');
    }
  },
  onError: (Object error) => print(error),
);

await connection.sendText('Hello');
await connection.sendBytes(Uint8List.fromList([0, 128, 255]));
await connection.close(code: 1000, reason: 'Finished');
```

Import `dart:typed_data` for `Uint8List`. Binary messages retain arbitrary bytes
and snapshot the input buffer. Canceling the subscription aborts the transport.
Pings of the server are answered automatically.

A connection can break without either side noticing, e.g. if the device changes networks or a router drops an idle
connection. Set `pingInterval` to detect this and to keep idle connections open:

```dart
final connection = await OxWebSocketConnection.connect(
  'wss://example.com/socket',
  pingInterval: const Duration(seconds: 20),
);
```

A ping is then sent every 20 seconds. If the server neither answers it nor sends anything else until the next one is
due, the stream reports an `OxWebSocketException` of the kind `timeout` and ends, so that you can reconnect. Broken
connections are therefore noticed after 20 to 40 seconds. A short interval costs battery on mobile devices and can
fail on slow networks. By default, no pings are sent.

The single-subscription stream buffers up to 64 MiB of messages that arrive early
or while it is paused. Then nothing more is read, which makes the server wait, until
messages are consumed or `close` is called. Meanwhile, pings are neither sent nor answered and a
close by the server is not noticed, so the server may drop the connection. Always
listen to the stream, even if you only send.

`send`, `sendText`, and `sendBytes` complete after flushing to the transport, in
call order; await them to apply backpressure. They do not acknowledge peer receipt.
`close` waits for pending sends and the peer's close reply, with a five-second
`closeTimeout` by default. Repeated closes share the same future. `abort()` stops
immediately. `done` completes after transport cleanup even without a stream
listener. Inspect `closeCode`, `closeReason`, and `error` afterward. Transport,
protocol, timeout, and handshake failures use `OxWebSocketException`; failed
upgrades retain the HTTP `statusCode`. Stream failures are followed by completion.
A failed graceful close also throws from `close()`; `done` itself never throws.
A received close frame without a status code is reported as 1005. Abnormal
termination uses 1006. Outgoing codes may be 1000–1003, 1007–1013, or 3000–4999;
reasons are limited to 123 UTF-8 bytes. Pass `code: null` to send a close frame
without a code and reason.

Secure WebSockets support **both CA sources**, using the same `TlsSettings` as HTTP:

```dart
final connection = await OxWebSocketConnection.connect(
  'wss://example.com/socket',
  settings: const ClientSettings(
    tlsSettings: TlsSettings(
      rootCertSource: RootCertSource.platform, // Operating system trust store
      // rootCertSource: RootCertSource.webpki, // Bundled Mozilla roots (default)
    ),
  ),
);
```

`trustedRootCertificates` adds custom PEM roots to either source;
`RootCertSource.none` trusts only those custom roots. Client certificates (mutual
TLS), TLS version limits, certificate verification, proxies, custom DNS, base URL,
and user agent settings also apply. Platform trust on Android requires the Flutter
`oxhttp_flutter` package's platform initialization, just as it does for HTTP.

WebSockets always use HTTP/1.1 upgrades, regardless of `httpVersionPref`.
Redirect responses are rejected. To use the cookies and interceptors of a client, see
[WebSockets of a Client](#-websockets-of-a-client).
`protocols` must contain unique HTTP tokens; when supplied,
the server must select one. Handshake headers are managed by the connection.
Use `ClientSettings.timeoutSettings` to limit the opening handshake, `sendTimeout`
(default 30 seconds) for writes, and `maxMessageSize` (default 16 MiB) to bound
incoming frames and assembled messages. URLs must use `ws` or `wss` without URL
credentials or fragments. Authentication belongs in headers.

If your code or a package expects a `WebSocketChannel`, see [WebSocketChannel](#-websocketchannel).

### ➤ WebSockets of a Client

`OxHttpClient.connectWebSocket` opens a WebSocket with the settings, the cookies and the interceptors of a client:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    baseUrl: 'https://example.com',
    cookieSettings: CookieSettings(),
  ),
  interceptors: [authInterceptor],
);

await client.post('/login', body: const HttpBody.json({'user': 'me'}));
final connection = await client.connectWebSocket('/socket'); // wss://example.com/socket
```

- **URL**: an `https://` or `http://` base URL stands for `wss://` or `ws://`. Without a base URL, pass a `wss://` or
  `ws://` URL.
- **Cookies**: the stored cookies are sent, and cookies of the response are stored, if the client stores cookies.
- **Interceptors**: all of them run for the handshake, unless you pass `skipInterceptors: true`. They see a `GET` request
  whose `expectBody` is `HttpExpectBody.webSocket`, and then either an `HttpWebSocketResponse` in `afterResponse` or the
  failure as an `OxHttpException` in `onError`. If the server answers with any status but 101, this is an
  `OxHttpStatusCodeException` without a body, even if `throwOnStatusCode` is `false`.
- **Retries**: a [RetryInterceptor](#-retryinterceptor) repeats a failed handshake, e.g. with a refreshed token. It does
  not reconnect if an open WebSocket fails later.
- **Exceptions**: a failed handshake throws an `OxWebSocketException`, as with `OxWebSocketConnection.connect`. An
  exception that an interceptor throws itself is passed on.
- **Dispose**: `client.dispose()` leaves WebSockets open, `client.dispose(cancelRunningRequests: true)` ends them without
  a close handshake.

Each WebSocket has its own connection; the connection pool of the client is not used.

## Client Settings

### ➤ Connection Reuse

To improve performance, it is recommended to create a client and reuse it for multiple requests.

This allows you to reuse connections (with same servers).
Furthermore, it avoids the overhead of creating a new client for each request.

```dart
final client = await OxHttpClient.create();

await client.get('https://example.com');
```

You can dispose the client when you are done with it:

```dart
client.dispose();
```

The static methods like `OxHttp.get` share one client with the default settings and so reuse connections as well.
With `settings`, however, each of these calls creates a new client.

To create a client synchronously, use `OxHttpClient.createSync`.
This should only be called during app start to avoid blocking the UI thread.

```dart
final client = OxHttpClient.createSync();
```

### ➤ Keep-Alive

A client keeps a connection open after a request and reuses it for later requests to the same server, with every HTTP
version. It is closed once it was idle for 90 seconds (30 seconds with HTTP/3), or when the server closes it.
`PoolSettings` changes this:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    poolSettings: PoolSettings(
      idleTimeout: Duration(seconds: 30),
      maxIdlePerHost: 4,
    ),
  ),
);
```

- `idleTimeout`: how long an idle connection is kept. Choose it shorter than the timeout of your server to avoid sending
  a request on a connection that the server is about to close. `null` removes the limit.
- `maxIdlePerHost`: how many idle connections are kept per host, by default all of them. It matters for HTTP/1.1, which
  needs a connection for each simultaneous request; HTTP/2 uses a single one.

If either is zero, every request opens its own connection. Neither limits the number of simultaneous requests, and
neither applies to HTTP/3.

Set `keepAliveTimeout` to detect idle connections that broke unnoticed, e.g. because the device changed networks:

- HTTP/2: the client sends a ping every `keepAlivePing` even while the connection is idle, and closes the connection if
  a ping is not answered within `keepAliveTimeout`.
- HTTP/1.1 and HTTP/2: the operating system checks a connection with TCP keep-alive probes after it was idle for
  `keepAliveTimeout`, by default 15 seconds.

It does not change how long an idle connection stays open, and has no effect on HTTP/3.

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    timeoutSettings: TimeoutSettings(
      keepAliveTimeout: Duration(seconds: 60),
      keepAlivePing: Duration(seconds: 30),
    ),
  ),
);
```

### ➤ Timeout

`TimeoutSettings` limits how long the requests of a client can take:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    timeoutSettings: TimeoutSettings(
      timeout: Duration(seconds: 30),
      connectTimeout: Duration(seconds: 5),
      readTimeout: Duration(seconds: 10),
    ),
  ),
);
```

| Setting          | Limits                                                                                              |
|------------------|-----------------------------------------------------------------------------------------------------|
| `timeout`        | The whole request, from connecting until the response body is read.                                 |
| `connectTimeout` | Establishing a connection. Not applied to HTTP/3.                                                   |
| `readTimeout`    | The time without receiving anything: until the response begins, and then for each part of its body. |

Use `readTimeout` for large downloads or server-sent events: they can take as long as they need, but fail once the
server stops sending. The time in which the subscription of a streamed response is paused does not count. Until the
response begins, `readTimeout` does not apply to requests with a body that is streamed, multipart or larger than
64 KiB, because sending it can take long. Set `timeout` as well to limit those.

HTTP/3 ignores `connectTimeout`: connecting to a server that does not answer fails after 30 seconds unless
`readTimeout` or `timeout` is shorter.

Over HTTP/3, a request also fails if the server is silent for 30 seconds, whatever its timeouts
(see [Limitations of reqwest](#limitations-of-reqwest)).

Every request can replace `timeout` and `readTimeout`, or lift them with `TimeoutSettings.noTimeout`:

```dart
final response = await client.getStream(
  'https://example.com/events',
  timeout: TimeoutSettings.noTimeout,
  readTimeout: const Duration(minutes: 1),
);
```

If a timeout expires, an `OxHttpTimeoutException` is thrown.

### ➤ Base URL

Add a base URL to the client to avoid repeating the same URL or to change the base URL easily.

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    baseUrl: 'https://example.com',
  ),
);
```

### ➤ HTTP version

You can specify the HTTP version to use for the request.
HTTP/1, HTTP/1.1, HTTP/2, and HTTP/3 are currently supported.
HTTP/3 can be [left out of the native library](#-disable-http3) to reduce its size.

```dart
await OxHttp.get(
  'https://example.com',
  settings: const ClientSettings(
    httpVersionPref: HttpVersionPref.http3,
  ),
);
```

### ➤ TLS version

You can specify the TLS version to use for the request.
Only TLS 1.2 and 1.3 are currently supported.

```dart
await OxHttp.get(
  'https://example.com',
  settings: const ClientSettings(
    tlsSettings: TlsSettings(
      minTlsVersion: TlsVersion.tls12,
      maxTlsVersion: TlsVersion.tls13,
    ),
  ),
);
```

### ➤ TLS Server Name Indication (SNI)

Controls the use of TLS server name indication.

This option is enabled by default.

```dart
await OxHttp.get(
  'https://example.com',
  settings: const ClientSettings(
    tlsSettings: TlsSettings(
      sni: false,
    ),
  ),
);
```

### ➤ Certificate Pinning

Pin the certificate of your server to reject all others, even if they were issued by a trusted certificate authority:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    tlsSettings: TlsSettings(
      certificatePins: [
        CertificatePin.publicKey('sha256/...'), // current key
        CertificatePin.publicKey('sha256/...'), // backup key
      ],
    ),
  ),
);
```

One of the pins must match, otherwise the request throws an `OxHttpInvalidCertificateException` that contains the
hashes of the rejected certificate. There are two kinds of pins, both SHA-256 hashes in base64 or hexadecimal:

| Pin                          | Description                                                                                                       |
|------------------------------|-------------------------------------------------------------------------------------------------------------------|
| `CertificatePin.publicKey`   | The public key (SPKI). Stays valid if the certificate is renewed with the same key.                               |
| `CertificatePin.certificate` | The whole certificate (fingerprint). Changes with every renewal.                                                  |

Get them from your server with OpenSSL:

```shell
openssl s_client -connect example.com:443 -servername example.com </dev/null | openssl x509 -out server.pem
# Public key
openssl x509 -in server.pem -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | openssl base64
# Fingerprint
openssl x509 -in server.pem -noout -fingerprint -sha256
```

**An app with outdated pins cannot connect anymore until it is updated.** Always pin the key of a backup certificate
too, and check whether your server keeps its key on renewal: Certbot, for example, creates a new one unless it runs with
`--reuse-key`.

What a pin is combined with depends on the trusted root certificates:

| `TlsSettings`                                                     | Accepted certificates                                                                                             |
|-------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------|
| `certificatePins`                                                 | Pinned, and valid according to the [root certificates](#-root-certificate-source).                                |
| `certificatePins` with `RootCertSource.none`                      | Pinned, e.g. self-signed. The host name and validity period are not checked, because the pin identifies the server. |
| `trustedRootCertificates` with `RootCertSource.none`, but no pins | Issued by your certificate authority. This pins the authority, so certificates can be renewed with any key.       |

Only the certificate of the server itself is compared with the pins, not those of its issuers.
The pins apply to every server the client connects to, including redirect targets and `https` proxies.
They cannot be combined with `verifyCertificates: false`.

`trustedRootCertificates` alone is not pinning: it adds certificates to those of the `rootCertSource`.

### ➤ Root certificate source

By default, the root certificates provided by Mozilla (webpki) are used.
As of now, this is the most reliable option which requires no additional setup.

You can configure which root certificates are trusted by setting `TlsSettings.rootCertSource`.

| Mode       | Description                                             | Notes                                                                                                   |
|------------|---------------------------------------------------------|---------------------------------------------------------------------------------------------------------|
| `platform` | Use root certificates provided by the operating system. | Flexible, but may be inconsistent across platforms.                                                     |
| `webpki`   | Use root certificates provided by Mozilla. (default)    | Consistent across platforms, but requires manual app updates. Root certs are valid for around 15 years. |
| `none`     | Don't trust any root certificates.                      | For `trustedRootCertificates` or [pins](#-certificate-pinning) only; otherwise every server is rejected. |

```dart
await OxHttp.get(
  'https://example.com',
  settings: const ClientSettings(
    tlsSettings: TlsSettings(
      rootCertSource: RootCertSource.platform,
    ),
  ),
);
```

On Android, `platform` follows the rules of all other connections of your app:

- Certificates that the user installed are only trusted if the
  [network security config](https://developer.android.com/privacy-and-security/security-config) of your app allows it.
  Its other trust anchors and pins apply too.
- Android does not look up online whether a certificate was revoked. It rejects those on a blocklist that is part of the
  system and, depending on its version and the network security config, those that lack
  [certificate transparency](https://developer.android.com/privacy-and-security/security-config#CertificateTransparencySummary).
- On Android 16 and later, the revocation status that some servers send along (OCSP stapling) is checked. Android rejects
  the certificate if it is revoked, or if the status is unusable, e.g. because it has expired. On earlier versions, the
  status is ignored.

### ➤ Client Authentication / mutual TLS

You can specify the client certificate and key to enable mutual TLS (mTLS).

```dart
await OxHttp.get(
  'https://example.com',
  settings: const ClientSettings(
    tlsSettings: TlsSettings(
      clientCertificate: ClientCertificate(
         certificate: clientCert,
         privateKey: clientKey,
      ),
    ),
  ),
);
```

### ➤ Disable certificate verification

This is very insecure and should only be used for testing purposes.

```dart
await OxHttp.get(
  'https://example.com',
  settings: const ClientSettings(
    tlsSettings: TlsSettings(
      verifyCertificates: false,
    ),
  ),
);
```

### ➤ Proxy

By default, the proxies in the environment variables `HTTP_PROXY`, `HTTPS_PROXY` and `ALL_PROXY` are used,
except for the hosts in `NO_PROXY`. With `HttpVersionPref.http3`, all requests are sent directly, whatever the settings.

Use the proxy configured in the settings of the operating system, e.g. of the current Wi-Fi network:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    proxySettings: ProxySettings.system(),
  ),
);
```

| Platform | Proxy |
|---|---|
| Android | all proxies, including automatic configuration (PAC) |
| iOS, macOS | manually configured proxies; with automatic configuration (PAC), requests are sent directly |
| Windows, Linux | the environment variables, as by default |

Changed settings apply to new connections. Proxies that require a login are not supported.

Disable the proxies of the environment variables:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    proxySettings: ProxySettings.noProxy(),
  ),
);
```

Use a custom proxy:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    proxySettings: ProxySettings.proxy('http://localhost:8080'),
  ),
);
```

Bypass the proxy for some hosts, e.g. local or LAN hosts that a remote proxy cannot reach.
Entries have the format of `NO_PROXY` entries: IP addresses, networks in CIDR notation,
and domains (which also match their subdomains):

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    proxySettings: ProxySettings.proxy(
      'http://proxy.example.com:8080',
      noProxy: ['localhost', '127.0.0.1', '192.168.0.0/16', 'internal.example.com'],
    ),
  ),
);
```

Only proxy unencrypted HTTP traffic:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    proxySettings: ProxySettings.static(
      url: 'http://localhost:8080',
      condition: ProxyCondition.onlyHttp,
    ),
  ),
);
```

Chain multiple proxies:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    proxySettings: ProxySettings.list([
      StaticProxy(
        url: 'http://localhost:8080',
        condition: ProxyCondition.onlyHttp,
      ),
      StaticProxy(
        url: 'http://localhost:8081',
        condition: ProxyCondition.onlyHttps,
      ),
    ]),
  ),
);
```

### ➤ Redirects

By default, up to 10 redirects (e.g. HTTP 302) are followed.

Exceeding the maximum number of redirects will throw a `OxHttpRedirectException`.

The followed redirects are available as `redirects` of the response and of this exception, each with its status code,
method and URL.

You can change the maximum number of redirects and whether to follow redirects:

```dart
final client = await OxHttpClient.create(
  settings: ClientSettings(
    redirectSettings: RedirectSettings.limited(5), // or .none() or .unlimited()
  ),
);
```

The generic methods of `OxHttpClient`, such as `requestText`, accept `redirectSettings` for a single request:

```dart
final response = await client.requestText(
  method: HttpMethod.get,
  url: 'https://example.com',
  redirectSettings: const RedirectSettings.none(),
);
```

`HttpResponse.url` is the URL that sent the response, i.e. the last one if redirects were followed.

With `RedirectSettings.unlimited()`, a redirect loop only ends with the timeout or by cancelling the request.

### ➤ DNS resolution

By default, the system DNS resolver is used.

You can override the mapping of hostnames to IP addresses:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    dnsSettings: DnsSettings.static(
      overrides: {
        'example.com': ['127.0.0.1'],
      },
    ),
  )
);
```

For a more complex DNS resolution, you can construct a `DnsSettings.dynamic` object:

```dart
final client = await OxHttpClient.create(
  settings: ClientSettings(
    dnsSettings: DnsSettings.dynamic(
      resolver: (String host) async {
        if (counter % 2 == 0) {
          return ['127.0.0.1'];
        } else {
          return ['1.2.3.4'];
        }
      }
    ),
  )
);
```

By default, the conventional port is used. You can override this behaviour by specifying the port:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    dnsSettings: DnsSettings.static(
      overrides: {
        'example.com': ['127.0.0.1:8080'],
      },
    ),
  )
);
```

### ➤ Cookies

It is possible to optionally activate automatic Cookie handling. The client then stores the cookies
sent by the server with a [`Set-Cookie`](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Set-Cookie)
header and sends them with later requests, following [RFC 6265](https://datatracker.ietf.org/doc/html/rfc6265).

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    cookieSettings: CookieSettings(storeCookies: true),
  ),
);
```

The cookies are kept in memory for the lifetime of the client. Read them with `getCookies()`:

```dart
final List<OxHttpCookie> cookies = client.getCookies();
```

Supply cookies when creating a client, e.g. cookies of a previous client or a token you obtained elsewhere:

```dart
final client = await OxHttpClient.create(
  settings: ClientSettings(
    cookieSettings: CookieSettings(
      cookies: [
        // Only sent to example.com itself.
        const OxHttpCookie(name: 'theme', value: 'dark', domain: 'example.com'),
        // Also sent to subdomains such as api.example.com.
        OxHttpCookie(
          name: 'session',
          value: 'abc',
          domain: 'example.com',
          hostOnly: false,
          path: '/',
          secure: true,
          httpOnly: true,
          sameSite: CookieSameSite.lax,
          expires: DateTime.now().add(const Duration(days: 30)),
        ),
      ],
    ),
  ),
);
```

A cookie is host-only by default: it is only sent to its exact `domain`. With `hostOnly: false`, it is also
sent to subdomains, like a cookie set with a `Domain` attribute. The `path` defaults to `/`, and cookies
without `expires` are session cookies. Expired cookies are ignored, and invalid ones (e.g. a domain with
a leading dot) make creating the client throw an `ArgumentError`.

Like browsers, the client ignores cookies a server sets for a whole [public suffix](https://publicsuffix.org),
e.g. `Domain=co.uk` or `Domain=github.io`, which would be sent to unrelated sites. This includes every
top-level domain, even internal ones such as `Domain=internal`. If the server itself is at such a domain,
e.g. `localhost`, the cookie is host-only, and so are cookies you supply for one. The list of suffixes is part
of the library and only changes with a new version.

Change the cookies of an existing client at any time, e.g. on a login or logout:

```dart
// Replaces the cookie with the same name, domain and path.
client.addCookie(const OxHttpCookie(name: 'theme', value: 'light', domain: 'example.com'));

// Removes the cookie with the same name, domain and path.
client.removeCookie(const OxHttpCookie(name: 'theme', value: '', domain: 'example.com'));

// Remove cookies by any criterion.
client.getCookies().where((cookie) => cookie.name == 'session').forEach(client.removeCookie);

client.removeAllCookies();
```

Requests that are still running were sent with the previous cookies, and their responses can set cookies again. On a
logout, wait for them or cancel them first.

Persisting cookies is up to you. `OxHttpCookie` converts to and from JSON:

```dart
// Save, e.g. when the app is paused.
final saved = jsonEncode(client.getCookies());

// Restore, e.g. on the next app start.
final cookies = [
  for (final json in jsonDecode(saved) as List)
    OxHttpCookie.fromJson(json as Map<String, Object?>),
];
final client = await OxHttpClient.create(
  settings: ClientSettings(cookieSettings: CookieSettings(cookies: cookies)),
);
```

Cookies often contain credentials such as session tokens, so keep them in secure storage
([`flutter_secure_storage`](https://pub.dev/packages/flutter_secure_storage) is a recommendation).
Restoring session cookies keeps them alive beyond the session; skip cookies with `isSessionCookie`
if you do not want that.

For the [compatible clients](#compatibility-layer), use the underlying client, e.g. `compatibleClient.client.getCookies()`.

Checkout this [example](example/lib/cookies.dart) for a complete example.

### ➤ Default Headers

Send headers with every request of a client:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    defaultHeaders: HttpHeaders.rawMap({
      'Accept-Language': 'de',
      'X-Api-Key': '1234',
    }),
  ),
);
```

A header of the request replaces the default with the same name. The content type of a JSON, form or multipart body and
`userAgent` do so as well.

The headers are sent to every server the client is used for, including the targets of redirects. Only credentials such as
`Authorization` and `Cookie` are removed if a redirect leads to another host. Interceptors do not see default headers; use
an [interceptor](#-interceptors) for values that change, such as an access token.

### ➤ User-Agent

A convenient way to set the `User-Agent` header.

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    userAgent: 'MyApp/1.0',
  ),
);
```

### ➤ Compression

By default, a client accepts responses compressed with gzip, brotli, zstd or deflate and decompresses them. Turn it off to
get the body as the server sends it, e.g. to save or pass on compressed data:

```dart
final client = await OxHttpClient.create(
  settings: const ClientSettings(
    decompress: false,
  ),
);
```

No `Accept-Encoding` header is sent then, so most servers do not compress their responses. Add the header to a request, or
to the `defaultHeaders`, to ask for a compressed one. Its `Content-Encoding` header tells how to decompress it.

### ➤ Logging

Pass a `Logger` of the [logging](https://pub.dev/packages/logging) package to receive the log records of a client.
Without a logger, nothing is logged.

```dart
import 'package:logging/logging.dart';

final logger = Logger('http');

final client = await OxHttpClient.create(
  settings: ClientSettings(
    logger: logger,
  ),
);
```

The logger receives the records of the Dart side and of the Rust side (oxhttp, reqwest, hyper, h2, rustls, ...),
which are passed over the bridge:

| Level | Records |
|---|---|
| `FINE` | Requests and responses, e.g. `--> GET https://example.com/` and `<-- 200 GET https://example.com/ (http2, 85 ms)` |
| `INFO` | Failed requests, retries of the `RetryInterceptor`, failing interceptors |
| `WARNING` | Unsupported progress callbacks |
| `SEVERE` to `FINEST` | Rust records, mapped from `error`, `warn`, `info`, `debug` and `trace` |

Rust records carry their Rust module in brackets, e.g. `[reqwest::connect] starting new connection`.
They are only forwarded up to the effective level of the logger, so `FINE` costs nothing unless enabled.
Rust `trace` records (`FINEST`, e.g. TLS handshakes or HTTP/2 frames) are not compiled into the native library by default, which makes it smaller.
To get them, [build it in debug mode](#-debug-build-of-the-native-library).

Log records can contain URLs including their query parameters. Keep this in mind before you send them elsewhere.

## Intercept

### ➤ Interceptors

You can add interceptors to the client to modify requests / responses, handle errors, observe requests, etc.
They also run for the handshake of its WebSockets, see [WebSockets of a Client](#-websockets-of-a-client).

Any exception thrown by an interceptor that is not a subclass of `OxHttpException`
will be caught and wrapped in a `OxHttpInterceptorException`.

```dart
class TestInterceptor extends Interceptor {
  @override
  Future<InterceptorResult<HttpRequest>> beforeRequest(
    HttpRequest request,
  ) async {
    return Interceptor.next(request.addHeader(
      name: HttpHeaderName.accept,
      value: 'application/json',
    ));
  }

  @override
  Future<InterceptorResult<HttpResponse>> afterResponse(
    HttpResponse response,
  ) async {
    return Interceptor.next();
  }

  @override
  Future<InterceptorResult<OxHttpException>> onError(
    OxHttpException exception,
  ) async {
    return Interceptor.next();
  }
}
```

There are 4 termination methods:

- `Interceptor.next()`: Continue with the next interceptor.
- `Interceptor.stop()`: Stop the interceptor chain.
- `Interceptor.resolve()`: Resolve the request with the given response.
- `throw OxHttpException`: Throw an exception. The stack trace will be preserved.

Instead of implementing the `Interceptor` class, you can use the `SimpleInterceptor` class:

```dart
final client = await OxHttpClient.create(
  interceptors: [
    SimpleInterceptor(
      onError: (exception) async {
        if (exception is OxHttpStatusCodeException && exception.statusCode == 401) {
          // Log out
        }
        return Interceptor.next();
      },
    ),
  ],
);
```

### ➤ RetryInterceptor

There is a built-in `RetryInterceptor` that retries the request if it fails.

During the retry, all interceptors except `RetryInterceptor` are called again. If the retries fail as well, the request
ends with the exception or response of the last one.

By default, it retries once and on **every** failure except a cancellation, whatever the method and status code. This
includes errors that a retry usually cannot fix, such as `400 Bad Request`, and methods such as `POST`, which the server
may then process twice. If that is a problem, set `shouldRetry`:

```dart
RetryInterceptor(
  maxRetries: 2,
  shouldRetry: (response, exception) {
    if (exception is OxHttpStatusCodeException) {
      return exception.statusCode >= 500;
    }
    return exception is OxHttpConnectionException || exception is OxHttpTimeoutException;
  },
)
```

With `throwOnStatusCode: false`, a 4xx status is not an exception, so only a 5xx status is retried by default.

By default, a retry starts immediately. `delay` sets a wait, and `maxRetryAfter` lets the server choose one with a
`Retry-After` header, which often comes with `429 Too Many Requests` or `503 Service Unavailable`:

```dart
RetryInterceptor(
  maxRetries: 4,
  delay: RetryInterceptor.exponentialDelay(),
  maxRetryAfter: const Duration(minutes: 1),
)
```

- `exponentialDelay` waits up to 500 ms, then 1 s, 2 s and so on up to 30 s. Both limits can be changed. The actual wait
  is a random value between half of that and all of it, so that many clients do not retry at the same moment.
- With `maxRetryAfter`, the retry waits for the longer of `delay` and `Retry-After`. If the server asks for more than
  `maxRetryAfter`, the request is not retried. Without it, `Retry-After` is ignored.

Extend the class for more control, e.g. to refresh an access token:

```dart
class RefreshTokenInterceptor extends RetryInterceptor {
  final Ref ref;

  RefreshTokenInterceptor(this.ref);

  @override
  int get maxRetries => 1;

  @override
  bool shouldRetry(HttpResponse? response, OxHttpException? exception) {
    return exception is OxHttpStatusCodeException &&
        (exception.statusCode == 401 || exception.statusCode == 403);
  }

  @override
  Future<HttpRequest?> beforeRetry(
    int attempt,
    HttpRequest request,
    HttpResponse? response,
    OxHttpException? exception,
  ) async {
    ref.read(authProvider.notifier).state = await refresh();
    return null;
  }
}
```

Checkout this [example](https://github.com/FrankenApps/oxhttp/blob/main/oxhttp_flutter/example/lib/interceptor_riverpod.dart)
to see how access tokens can be refreshed using Riverpod.

## Error Handling

### ➤ Exceptions

All exceptions thrown by requests are subclasses of `OxHttpException`.

The following exceptions can be thrown:

| Exception                           | Description                                                            |
|-------------------------------------|------------------------------------------------------------------------|
| `OxHttpCancelException`             | Request was canceled.                                                  |
| `OxHttpTimeoutException`            | Request timed out.                                                     |
| `OxHttpRedirectException`           | Too many redirects.                                                    |
| `OxHttpStatusCodeException`         | Response has 4xx or 5xx status code. `downloadFile`: any but 2xx.      |
| `OxHttpInvalidCertificateException` | Server certificate is invalid.                                         |
| `OxHttpConnectionException`         | Connection error. (no internet, server not reachable, connection lost) |
| `OxHttpFileException`               | File could not be read or written.                                     |
| `OxHttpFileExistsException`         | File of `downloadFile` with `overwrite: false` already exists.         |
| `OxHttpClientDisposedException`     | Client is already disposed.                                            |
| `OxHttpInterceptorException`        | Interceptor threw an exception.                                        |
| `OxHttpUnknownException`            | Unknown error occurred.                                                |

If the connection is lost after it was established, `wasConnected` of the `OxHttpConnectionException` is true. The server
may then already have processed the request.

Creating a client with `OxHttpClient.create` or `createSync` (and the compatible clients) throws an
`OxHttpClientCreationException` with the cause if the settings cannot be applied, e.g. an invalid
proxy URL, certificate or DNS override. It is not an `OxHttpException` because there is no request yet.

All exceptions of the library, including `OxWebSocketException`, share the base class `OxException`,
so `on OxException` catches any of them.
Invalid cookies in `CookieSettings.cookies` throw an `ArgumentError` instead.

### ➤ Throw on Status Code

By default, an exception is thrown if the response has a 4xx or 5xx status code.
You can disable this behavior by setting `throwOnStatusCode` to `false`.

```dart
await OxHttp.get(
  'https://example.com',
  settings: const ClientSettings(
    throwOnStatusCode: false,
  ),
);
```

## Compatibility Layer

You can use the `OxHttpCompatibleClient` that implements the `Client` of the [http](https://pub.dev/packages/http) package,
thereby exposing the same API as the default HTTP client in the Dart ecosystem.

This comes with some downsides, such as:

- inferior type safety due to the flaw that `body` is of type `Object?` instead of an explicit type
- body of type `Map` is implicitly interpreted as `x-www-form-urlencoded` that cannot be changed

```dart
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:http/http.dart' as http;

void main() async {
  await OxHttp.init();
  
  http.Client client = await OxHttpCompatibleClient.create();
  http.Response response = await client.get(Uri.parse('https://example.com'));

  print(response.statusCode);
  print(response.body);
}
```

Because this client is compatible with [http](https://pub.dev/packages/http),
you can use [dio_compatibility_layer](https://pub.dev/packages/dio_compatibility_layer)
to use oxhttp_flutter with the [dio](https://pub.dev/packages/dio) package.

```dart
Future<Dio> createDioClient() async {
  final dio = Dio();
  final compatibleClient = await OxHttpCompatibleClient.create(); // or createSync()
  dio.httpClientAdapter = ConversionLayerAdapter(compatibleClient);
  return dio;
}
```

If you are looking for a replacement for `HttpClient` of `dart:io`, you can use the `IoCompatibleClient`:

```dart
import 'dart:io';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

void main() async {
  await OxHttp.init();
  
  final client = await IoCompatibleClient.create();
  final request = await client.getUrl(Uri.parse('https://example.com'));
  final response = await request.close();

  print(response.statusCode);
  print(await response.transform(utf8.decoder).join());
}
```

Like `HttpClient`, it returns 4xx and 5xx responses instead of throwing.

It also throws the exceptions that your code already handles. Each of them is the `OxHttpException` with the details as
well, so you can catch either type:

| Exception            | Thrown if                                                             |
|----------------------|-----------------------------------------------------------------------|
| `SocketException`    | There is no connection, or a timeout of `ClientSettings` expires.     |
| `HandshakeException` | The certificate of the server is rejected.                            |
| `RedirectException`  | There are too many redirects.                                         |
| `HttpException`      | The connection is lost, or the request is aborted or fails otherwise. |

Exceptions thrown by interceptors are not changed. `osError`, `address` and `port` of a `SocketException` are null.

`HttpClientRequest.cookies` are sent instead of the cookies that the client stores
(see `CookieSettings`), not in addition to them. `certificate` and `connectionInfo` of the
response are null over HTTP/3.

TLS and proxies are configured with `ClientSettings` when creating the client. Setting `badCertificateCallback`,
`findProxy`, or `connectionFactory` throws an `UnimplementedError`.

Both clients respect `followRedirects` and `maxRedirects` of a request, whose default is 5 redirects. If you set
`redirectSettings` in the `ClientSettings`, they replace this default, and `RedirectSettings.none()` applies to every
request.

### ➤ WebSocketChannel

`OxCompatibleWebSocketChannel` implements the `WebSocketChannel` of the
[web_socket_channel](https://pub.dev/packages/web_socket_channel) package. Replace `WebSocketChannel.connect`
and keep the rest of your code:

```dart
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() async {
  await OxHttp.init();

  final WebSocketChannel channel = OxCompatibleWebSocketChannel.connect(
    Uri.parse('wss://example.com/socket'),
    // Optional, the same as for OxWebSocketConnection.connect
    headers: const HttpHeaders.rawMap({'Authorization': 'Bearer token'}),
    settings: const ClientSettings(
      tlsSettings: TlsSettings(rootCertSource: RootCertSource.platform),
    ),
  );

  try {
    await channel.ready;
  } on WebSocketChannelException catch (e) {
    print(e); // e.inner is an OxWrappedWebSocketException
    return;
  }

  channel.stream.listen((message) {
    print(message); // String or Uint8List
    channel.sink.close();
  });
  channel.sink.add('Hello');
}
```

Use `ClientSettings.timeoutSettings` to limit the opening handshake. If it times out, the exception is both a
`WebSocketChannelException` and a `TimeoutException`.

To use the cookies and interceptors of an `OxHttpClient`, wrap its connection. There is no need to await it first:

```dart
final channel = OxCompatibleWebSocketChannel.of(client.connectWebSocket('wss://example.com/socket'));
await channel.ready;
```

Libraries that expect a `WebSocket` of the [web_socket](https://pub.dev/packages/web_socket) package can use
`OxCompatibleWebSocket.connect`. To adapt an existing `OxWebSocketConnection`, use the `.of` constructor of either class.

Compared to [`OxWebSocketConnection`](#websockets), these APIs have some downsides:

- messages are untyped (`WebSocketChannel` only)
- sending neither reports failures nor applies backpressure
- a lost connection is not an error: the stream just ends, with the close code 1006
- canceling the stream subscription does not close the connection; close the `sink` instead

Compared to the default `WebSocketChannel`, there are a few differences:

- the server must select one of the requested `protocols`
- received binary messages are unmodifiable
- nothing more is read while 64 MiB of messages are unread, so always listen to the stream (see [WebSockets](#websockets))

## Limitations of reqwest

Requests are sent by the Rust crate [reqwest](https://crates.io/crates/reqwest), whose HTTP/3 support is still
experimental. The following limitations have their cause there.

With `HttpVersionPref.http3`:

- **A request fails if the server is silent for 30 seconds.** The connection is closed if nothing is transferred on it
  for that long, or for less if the server asks for it. A request that is waiting for the response or for more of its
  body then fails with an `OxHttpConnectionException`, whatever its timeouts, e.g. with long polling or server-sent
  events. Use HTTP/2 for such requests, or let the server send something at least every 15 seconds.
- **A cancelled request can fail others.** Requests to the same server that start while its connection is being opened
  wait for the first of them. If that one is cancelled or times out before the connection is open, the waiting ones fail
  with an `OxHttpConnectionException`. They were not sent yet, so they can be retried.
- **Some settings have no effect:** `connectTimeout` (see [Timeout](#-timeout)), `keepAliveTimeout` and `PoolSettings`
  (see [Keep-Alive](#-keep-alive)), and `proxySettings` (see [Proxy](#-proxy)).
- **Details of the connection are missing:** `remoteIp`, `remotePort`, `localPort` and `certificate` of the response are
  null.

With every HTTP version:

- **A custom `Host` header is also sent after a redirect to another host**, which may then answer with an error or the
  wrong site. Disable [redirects](#-redirects) for requests with such a header, and follow them yourself.

## License

MIT License

Copyright (c) 2024-2026 Tien Do Nam  
Copyright (c) 2026 FrankenApps

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
