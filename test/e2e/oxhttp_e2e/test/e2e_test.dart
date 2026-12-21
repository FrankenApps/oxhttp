import 'dart:io';

import 'package:oxhttp_e2e/oxhttp_e2e.dart';
import 'package:oxhttp_e2e/server_process.dart';
import 'package:test/test.dart';

/// Runs the suite against a server started for the tests, or against a running
/// one at `OXHTTP_E2E_HOST` and `OXHTTP_E2E_HTTP_PORT` (default 8080).
void main() {
  final host = Platform.environment['OXHTTP_E2E_HOST'];
  final port = int.parse(
    Platform.environment['OXHTTP_E2E_HTTP_PORT'] ?? '8080',
  );

  ServerProcess? process;
  if (host == null) {
    final binary = ServerProcess.binary();
    setUpAll(() async => process = await ServerProcess.start(binary));
    tearDownAll(() => process?.stop());
  }

  defineE2eTests(
    const TestHarness(
      group: group,
      test: test,
      setUpAll: setUpAll,
      tearDownAll: tearDownAll,
      addTearDown: addTearDown,
    ),
    () async => host == null ? process!.server : E2eServer.fetch(host, port),
  );
}
