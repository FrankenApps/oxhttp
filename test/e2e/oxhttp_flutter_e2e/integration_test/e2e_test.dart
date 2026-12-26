import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:oxhttp_e2e/oxhttp_e2e.dart';
// Initializes oxhttp through the Flutter plugin, as apps do (on Android its
// platform verifier needs the plugin's JNI setup).
// ignore: unused_import
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp_flutter_e2e/test_progress.dart';

/// The test server's IP address as seen from the device; defaults to the host
/// of an Android emulator or an iOS simulator.
const _host = String.fromEnvironment('OXHTTP_E2E_HOST');

/// The plain HTTP port of the test server.
const _port = int.fromEnvironment('OXHTTP_E2E_HTTP_PORT', defaultValue: 8080);

/// Whether the server is the proxy in the settings of the device.
const _isSystemProxy = bool.fromEnvironment('OXHTTP_E2E_SYSTEM_PROXY');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final progress = TestProgress();
  progress.addListener(() => _drawFrame(binding));
  runApp(TestProgressApp(progress: progress));
  tearDownAll(progress.finish);

  final host = _host.isNotEmpty
      ? _host
      : Platform.isAndroid
      ? '10.0.2.2'
      : '127.0.0.1';

  defineE2eTests(
    TestHarness(
      group: (description, body) =>
          progress.trackGroup(description, body, group),
      test: (description, body) =>
          _test(description, progress.track(description, body)),
      setUpAll: setUpAll,
      tearDownAll: tearDownAll,
      addTearDown: addTearDown,
    ),
    () => E2eServer.fetch(host, _port),
    isSystemProxy: _isSystemProxy,
  );
}

/// Declares a test with twice the default timeout, like `dart_test.yaml` of
/// the desktop runner: emulators, especially in CI, are slow.
void _test(String description, dynamic Function() body) =>
    test(description, body, timeout: const Timeout.factor(2));

/// Draws the next frame, although no widget test is running.
///
/// Only a single one, because the test binding redraws the screen on every frame otherwise,
/// which is too much for an emulator without a GPU.
void _drawFrame(LiveTestWidgetsFlutterBinding binding) {
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  binding.addPostFrameCallback(
    (_) => binding.framePolicy =
        LiveTestWidgetsFlutterBindingFramePolicy.fadePointers,
  );
}
