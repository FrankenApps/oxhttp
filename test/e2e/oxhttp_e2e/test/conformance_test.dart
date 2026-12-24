import 'package:http_client_conformance_tests/http_client_conformance_tests.dart';
import 'package:oxhttp/oxhttp.dart';
import 'package:test/test.dart';

/// Creates a client that bypasses any system proxy for the local test servers.
OxHttpCompatibleClient createClient() => OxHttpCompatibleClient.createSync(
  settings: const ClientSettings(proxySettings: ProxySettings.noProxy()),
);

/// Runs the tests of the Dart team for the clients of `package:http`, which start their
/// own servers.
void main() {
  setUpAll(OxHttp.init);

  testAll(
    createClient,
    // Methods are sent in uppercase, like by the default client.
    preservesMethodCase: false,
    // The test does not call `OxHttp.init` in its isolate.
    canWorkInIsolates: false,
    canSendCookieHeaders: true,
    canReceiveSetCookieHeaders: true,
    correctCrossHostRedirect: true,
    supportsAbort: true,
  );
  testLeaks(createClient, supportsAbort: true);
}
