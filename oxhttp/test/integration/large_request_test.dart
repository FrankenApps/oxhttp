import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:oxhttp/oxhttp.dart'
    show
        HttpBody,
        MultipartItem,
        OxHttp,
        OxHttpClient,
        OxWebSocketBinary,
        OxWebSocketConnection,
        OxWebSocketText;
import 'package:oxhttp/src/util/native_buffer.dart' show largeSize;
import 'package:test/test.dart';

/// Returns [length] bytes that do not repeat at any regular buffer size.
Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (i) => (i * i + i ~/ 251) & 0xff));

/// Starts a server that answers with the received body, and echoes the messages of
/// WebSockets. Returns its authority.
Future<String> _startEchoServer() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen(socket.add);
      return;
    }
    await request.response.addStream(request);
    await request.response.close();
  });
  return '127.0.0.1:${server.port}';
}

void main() {
  late OxHttpClient client;

  setUpAll(() async {
    await OxHttp.init();
    client = await OxHttpClient.create();
  });
  tearDownAll(() => client.dispose());

  for (final length in [0, largeSize, largeSize + 1, 3 * 1024 * 1024 + 7]) {
    group('With $length bytes', () {
      final bytes = _bytes(length);
      // More bytes than code units, so that the lengths must not be mixed up.
      final text = 'ü🌍'.padRight(length, 'a');

      test('Should send bytes', () async {
        final url = 'http://${await _startEchoServer()}';
        // A view must not send the rest of its buffer.
        final view = Uint8List.sublistView(
          Uint8List.fromList([1, ...bytes, 2]),
          1,
          length + 1,
        );
        for (final body in [
          HttpBody.bytes(view),
          HttpBody.stream(Stream.value(view)),
        ]) {
          final response = await client.requestBytes(
            method: .post,
            url: url,
            body: body,
          );
          expect(response.body, bytes);
        }
      });

      test('Should send text', () async {
        final url = 'http://${await _startEchoServer()}';
        final response = await client.post(url, body: HttpBody.text(text));
        expect(response.body, text);
        final json = await client.post(url, body: HttpBody.json({'a': text}));
        expect(jsonDecode(json.body), {'a': text});
      });

      test('Should send multipart items', () async {
        final url = 'http://${await _startEchoServer()}';
        final response = await client.requestBytes(
          method: .post,
          url: url,
          body: HttpBody.multipart({
            'text': MultipartItem.text(text: text),
            'bytes': MultipartItem.bytes(bytes: bytes),
          }),
        );
        final body = latin1.decode(response.body);
        final boundary = body.substring(0, body.indexOf('\r\n'));
        const name = 'Content-Disposition: form-data; name=';
        expect(
          body,
          '$boundary\r\n$name"text"\r\n\r\n'
          '${latin1.decode(utf8.encode(text))}\r\n'
          '$boundary\r\n$name"bytes"\r\n\r\n'
          '${latin1.decode(bytes)}\r\n'
          '$boundary--\r\n',
        );
      });

      test('Should send WebSocket messages', () async {
        final socket = await OxWebSocketConnection.connect(
          'ws://${await _startEchoServer()}',
        );
        addTearDown(socket.abort);
        // Without waiting: large and small messages must stay in order.
        socket
          ..sendBytes(bytes).ignore()
          ..sendText('small').ignore()
          ..sendText(text).ignore();
        final messages = await socket.stream.take(3).toList();
        expect((messages[0] as OxWebSocketBinary).bytes, bytes);
        expect((messages[1] as OxWebSocketText).text, 'small');
        expect((messages[2] as OxWebSocketText).text, text);
      });
    });
  }
}
