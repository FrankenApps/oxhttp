import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';
import 'package:oxhttp_e2e/src/harness.dart';
import 'package:oxhttp_e2e/src/server.dart';
import 'package:oxhttp_e2e/src/tests/cancellation.dart';
import 'package:oxhttp_e2e/src/tests/connection_loss.dart';
import 'package:oxhttp_e2e/src/tests/connection_reuse.dart';
import 'package:oxhttp_e2e/src/tests/cookies.dart';
import 'package:oxhttp_e2e/src/tests/custom_ca.dart';
import 'package:oxhttp_e2e/src/tests/file_transfers.dart';
import 'package:oxhttp_e2e/src/tests/headers.dart';
import 'package:oxhttp_e2e/src/tests/http2.dart';
import 'package:oxhttp_e2e/src/tests/http3.dart';
import 'package:oxhttp_e2e/src/tests/multipart.dart';
import 'package:oxhttp_e2e/src/tests/progress.dart';
import 'package:oxhttp_e2e/src/tests/proxy.dart';
import 'package:oxhttp_e2e/src/tests/query.dart';
import 'package:oxhttp_e2e/src/tests/redirects.dart';
import 'package:oxhttp_e2e/src/tests/response_details.dart';
import 'package:oxhttp_e2e/src/tests/timeouts.dart';
import 'package:oxhttp_e2e/src/tests/websocket.dart';

/// Declares all end-to-end tests with [harness].
///
/// Initializes oxhttp and calls [locateServer] once before the tests; it must
/// return a running server reachable from this process. [isSystemProxy] tells that the
/// plain HTTP port of the server is set as the proxy of the operating system.
void defineE2eTests(
  TestHarness harness,
  Future<E2eServer> Function() locateServer, {
  bool isSystemProxy = false,
}) {
  final e2e = E2eContext(harness, locateServer, isSystemProxy: isSystemProxy);
  harness.setUpAll(() async {
    await OxHttp.init();
    await e2e.locateServer();
  });

  defineHeaderTests(e2e);
  defineQueryTests(e2e);
  defineRedirectTests(e2e);
  defineProxyTests(e2e);
  defineMultipartTests(e2e);
  defineFileTransferTests(e2e);
  defineProgressTests(e2e);
  defineTimeoutTests(e2e);
  defineConnectionReuseTests(e2e);
  defineConnectionLossTests(e2e);
  defineCookieTests(e2e);
  defineCustomCaTests(e2e);
  defineResponseDetailTests(e2e);
  defineHttp2Tests(e2e);
  defineHttp3Tests(e2e);
  defineCancellationTests(e2e);
  defineWebSocketTests(e2e);
}
