import 'dart:async';
import 'dart:io' hide HttpHeaders;
import 'dart:isolate';

import 'package:logging/logging.dart';
import 'package:oxhttp/oxhttp.dart' hide HttpRequest;
import 'package:test/test.dart';

/// Initializes oxhttp and creates a client that logs everything.
Future<void> _createLoggingClient() async {
  await OxHttp.init();
  final client = await OxHttpClient.create(
    settings: ClientSettings(
      proxySettings: const ProxySettings.noProxy(),
      logger: Logger.detached('isolate')..level = Level.ALL,
    ),
  );
  client.dispose();
}

void main() {
  setUpAll(OxHttp.init);

  /// Responds with an empty 200 to every request.
  late HttpServer server;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => request.response.close());
    addTearDown(() => server.close(force: true));
  });

  /// Returns a detached logger at [level] and the messages it logs.
  (Logger, List<LogRecord>) createLogger(String name, Level level) {
    final logger = Logger.detached(name)..level = level;
    final records = <LogRecord>[];
    logger.onRecord.listen(records.add);
    return (logger, records);
  }

  /// Creates a client logging to [logger].
  Future<OxHttpClient> createClient(Logger logger) => OxHttpClient.create(
    settings: ClientSettings(
      proxySettings: const ProxySettings.noProxy(),
      logger: logger,
    ),
  );

  /// Waits until [records] has a message containing [text], failing after 5 s.
  Future<LogRecord> waitFor(List<LogRecord> records, String text) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      for (final record in records) {
        if (record.message.contains(text)) {
          return record;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('No record contains "$text": ${records.map((r) => r.message)}');
  }

  test('Should log the Dart and Rust records of a request', () async {
    final (logger, records) = createLogger('all', Level.ALL);
    final client = await createClient(logger);
    addTearDown(client.dispose);
    final url = 'http://127.0.0.1:${server.port}/';

    await client.get(url);

    expect((await waitFor(records, '--> GET $url')).level, Level.FINE);
    expect((await waitFor(records, '<-- 200 GET $url')).level, Level.FINE);
    final created = await waitFor(records, 'Created a client');
    expect(created.message, startsWith('[oxhttp::api::client] '));
    expect(created.loggerName, 'all');
    await waitFor(records, '[reqwest::');
  });

  test(
    'Should forward Rust records only up to the level of the logger',
    () async {
      final (logger, records) = createLogger('warning', Level.WARNING);
      final client = await createClient(logger);
      addTearDown(client.dispose);

      await client.get('http://127.0.0.1:${server.port}/');
      await Future<void>.delayed(const Duration(milliseconds: 200));

      // Warnings of connections in other suites reach every logger.
      expect(records.where((r) => r.level < Level.WARNING), isEmpty);
    },
  );

  test('Should follow level changes of the logger', () async {
    final (logger, records) = createLogger('changing', Level.OFF);
    final client = await createClient(logger);
    addTearDown(client.dispose);
    final url = 'http://127.0.0.1:${server.port}/';

    logger.level = Level.ALL;
    await client.get(url);

    await waitFor(records, '[reqwest::');
  });

  test('Should follow level changes of a parent logger', () async {
    hierarchicalLoggingEnabled = true;
    addTearDown(() => hierarchicalLoggingEnabled = false);
    final parent = Logger('parent')..level = Level.OFF;
    final logger = Logger('parent.child');
    final records = <LogRecord>[];
    logger.onRecord.listen(records.add);
    final client = await createClient(logger);
    addTearDown(client.dispose);

    parent.level = Level.ALL;
    await client.get('http://127.0.0.1:${server.port}/');

    await waitFor(records, '[reqwest::');
  });

  test('Should send the records of a client only to its logger', () async {
    final (loggerA, recordsA) = createLogger('a', Level.ALL);
    final (loggerB, recordsB) = createLogger('b', Level.ALL);
    final clientA = await createClient(loggerA);
    final clientB = await createClient(loggerB);
    addTearDown(clientA.dispose);
    addTearDown(clientB.dispose);

    // Nothing listens on the port of a closed server.
    final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${closed.port}/';
    await closed.close(force: true);
    await expectLater(
      clientA.get(url),
      throwsA(isA<OxHttpConnectionException>()),
    );

    final failure = await waitFor(recordsA, '<-- failed GET $url');
    expect(failure.level, Level.INFO);
    await waitFor(recordsA, '[oxhttp::api::http] Request failed');
    await waitFor(recordsB, 'Created a client');
    expect(
      recordsB.where((r) => r.message.contains('Request failed')),
      isEmpty,
    );
  });

  // Removing the logger of an exited isolate deadlocked the next thread to log.
  test('Should keep working after an isolate with a logger exits', () async {
    for (var i = 0; i < 3; i++) {
      await Isolate.run(_createLoggingClient);
    }
  });
}
