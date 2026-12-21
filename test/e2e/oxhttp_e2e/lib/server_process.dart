/// Builds and starts the test server as a child process, for runners on
/// desktop platforms.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:oxhttp_e2e/src/server.dart';

/// A test server running as a child process of the tests.
class ServerProcess {
  final Process _process;

  /// The address and ports of the server.
  final E2eServer server;

  ServerProcess._(this._process, this.server);

  /// Returns the server binary: the path in the environment variable
  /// `OXHTTP_E2E_SERVER` if set, else builds `test/e2e/server` with cargo.
  ///
  /// Blocks until cargo is done, so that the build, which takes a while the
  /// first time, does not count against a test timeout.
  static String binary() {
    final configured = Platform.environment['OXHTTP_E2E_SERVER'];
    if (configured != null && configured.isNotEmpty) {
      return configured;
    }
    final library = Isolate.resolvePackageUriSync(
      Uri.parse('package:oxhttp_e2e/server_process.dart'),
    )!;
    final manifest = library.resolve('../../server/Cargo.toml').toFilePath();
    final result = Process.runSync('cargo', [
      'build',
      '--manifest-path',
      manifest,
      '--message-format=json-render-diagnostics',
    ], runInShell: Platform.isWindows);
    if (result.exitCode != 0) {
      throw StateError('Building the test server failed:\n${result.stderr}');
    }
    final executable = const LineSplitter()
        .convert(result.stdout as String)
        .map((line) => jsonDecode(line) as Map<String, Object?>)
        .lastWhere(
          (message) =>
              message['reason'] == 'compiler-artifact' &&
              message['executable'] != null,
        )['executable'];
    return executable as String;
  }

  /// Starts the server [binary] on the loopback interface and waits until it
  /// reports its ports. The server exits when this process does.
  static Future<ServerProcess> start(String binary) async {
    final process = await Process.start(binary, ['--exit-on-stdin-close']);
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => stderr.writeln('[server] $line'));
    try {
      final info = await process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 30));
      return ServerProcess._(
        process,
        E2eServer.fromInfo(
          '127.0.0.1',
          jsonDecode(info) as Map<String, Object?>,
        ),
      );
    } catch (_) {
      process.kill();
      rethrow;
    }
  }

  /// Stops the server and waits for it to exit.
  Future<void> stop() async {
    // Closing stdin stops it even where kill() only reaches a wrapper process.
    await _process.stdin.close();
    _process.kill();
    await _process.exitCode;
  }
}
