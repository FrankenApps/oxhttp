import 'dart:convert';
import 'dart:typed_data';

import 'package:matcher/expect.dart';
import 'package:oxhttp/oxhttp.dart';

import 'package:oxhttp_e2e/src/context.dart';

/// Tests every multiplexed transport needs: concurrency on one connection,
/// connection reuse, large bodies in both directions and streamed responses.
void defineMultiplexingTests(E2eContext e2e, Transport transport) {
  e2e.test(
    'Should multiplex concurrent requests over one connection',
    () async {
      final client = await e2e.client(transport);
      // Connect first: with ALPN, the pool cannot know before the handshake
      // that the connection will be shared, and may open one per request.
      final first = Echo.of(await client.get(e2e.url(transport, '/echo')));
      final responses = await Future.wait([
        for (var i = 0; i < 8; i++)
          client.get(
            e2e.url(transport, '/delay'),
            query: {'ms': '300', 'i': '$i'},
          ),
      ]);
      final echos = responses.map(Echo.of).toList();
      expect(echos.map((e) => e.version).toSet(), {transport.serverVersion});
      expect(echos.map((e) => e.connection).toSet(), {first.connection});
    },
  );

  e2e.test('Should reuse the connection for sequential requests', () async {
    final client = await e2e.client(transport);
    final first = Echo.of(await client.get(e2e.url(transport, '/echo')));
    final second = Echo.of(await client.get(e2e.url(transport, '/echo')));
    expect(second.connection, first.connection);
  });

  e2e.test('Should send a large request body', () async {
    final client = await e2e.client(transport);
    final bytes = Uint8List.fromList([
      for (var i = 0; i < 1024 * 1024; i++) 0x61 + i % 26,
    ]);
    final echo = Echo.of(
      await client.post(
        e2e.url(transport, '/echo'),
        body: HttpBody.bytes(bytes),
      ),
    );
    expect(echo.bodyLength, bytes.length);
    expect(echo.body, ascii.decode(bytes));
  });

  e2e.test('Should send a streamed request body', () async {
    final client = await e2e.client(transport);
    final chunks = [for (var i = 0; i < 20; i++) utf8.encode('part $i;')];
    final echo = Echo.of(
      await client.post(
        e2e.url(transport, '/echo'),
        body: HttpBody.stream(Stream.fromIterable(chunks)),
      ),
    );
    expect(echo.body, [for (var i = 0; i < 20; i++) 'part $i;'].join());
  });

  e2e.test('Should abort a request whose body stream fails', () async {
    final client = await e2e.client(transport);

    /// Emits more than the batch size, so a part is sent before the failure.
    Stream<List<int>> failingBody() async* {
      yield Uint8List(2 * 1024 * 1024);
      throw StateError('disk read failed');
    }

    await expectLater(
      client.post(
        e2e.url(transport, '/echo'),
        body: HttpBody.stream(failingBody()),
      ),
      throwsA(
        isA<OxHttpUnknownException>().having(
          (e) => e.message,
          'message',
          'The request body stream failed: Bad state: disk read failed',
        ),
      ),
    );
  });

  e2e.test('Should stream a response body chunk by chunk', () async {
    final client = await e2e.client(transport);
    final response = await client.getStream(
      e2e.url(transport, '/stream'),
      query: {'id': uniqueId(transport), 'chunks': '50', 'interval_ms': '2'},
    );
    expect(response.version, transport.version);
    final text = await utf8.decodeStream(response.body);
    expect(text, [for (var i = 0; i < 50; i++) 'chunk $i\n'].join());
  });

  e2e.test('Should receive a large response body as bytes', () async {
    final client = await e2e.client(transport);
    // The echo of a 2 MiB body is a JSON document of the same size.
    final body = 'x' * (2 * 1024 * 1024);
    final response = await client.requestBytes(
      method: HttpMethod.post,
      url: e2e.url(transport, '/echo'),
      body: HttpBody.text(body),
    );
    final json = jsonDecode(utf8.decode(response.body)) as Map;
    expect(json['bodyLength'], body.length);
  });
}

/// Returns an id for `/stream` that is unique within this process.
String uniqueId(Transport transport) =>
    '${transport.name}-${DateTime.now().microsecondsSinceEpoch}-${_counter++}';

/// The number of ids [uniqueId] returned so far.
var _counter = 0;
